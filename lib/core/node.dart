import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import 'language.dart';
import 'discovery.dart';
import 'identity.dart';
import 'inbox.dart';
import 'link_share.dart';
import 'models.dart';
import 'outbox.dart';
import 'save_place.dart';
import 'seal.dart';
import 'transfer_log.dart';
import 'wire.dart';

/// Bir cihazın tamamı: keşif, gelenler için sunucu, gidenler.
///
/// Aktarım iki adımdır: gönderen `/offer` ile dosya listesini yollar, alıcı kabul
/// ederse tek kullanımlık bir anahtarla bağlanacağı yeri söyler ve dosyalar
/// oradan akar (bkz. PipeSender). Bunu bilmeyen eski sürümler ve tarayıcılar
/// dosyaları `/upload` adresine tek tek yollar. İki taraf da `/cancel` ile
/// vazgeçebilir.
///
/// İstekler TLS'tir. Bağlanan, karşı sertifikanın aradığı cihaza ait olduğuna
/// bakar; istek yollayan da isteği kendi anahtarıyla imzalar. Böylece iki taraf
/// da kiminle konuştuğunu bilir (bkz. [Identity]).
class LftNode {
  LftNode({
    required this.identity,
    required this.name,
    required this.platform,
    required this.saveDirectory,
    this.onChanged,
    this.onProgress,
    this.onText,
    this.basePort = 53421,
    int discoveryPort = 53420,
    Duration offerTimeout = const Duration(minutes: 2),
    this.stallTimeout = const Duration(seconds: 45),
    this.findTimeout = const Duration(seconds: 8),
    SealFactory? newSeal,
  }) {
    final self = (identity: identity, info: info);
    _outbox = Outbox(
      self: self,
      log: _log,
      newSeal: newSeal,
      offerTimeout: offerTimeout,
    );
    inbox = Inbox(
      self: self,
      log: _log,
      newSeal: newSeal,
      offerTimeout: offerTimeout,
      stallTimeout: stallTimeout,
      defaultPlace: () => FolderPlace(saveDirectory),
    );
    discovery = Discovery(
      port: discoveryPort,
      selfInfo: info,
      onPeer: _seen,
      onBye: (id) {
        if (_peers.remove(id) != null) onChanged?.call();
      },
    );
  }

  final Identity identity;
  String get id => identity.id;
  String name;
  final String platform;
  String saveDirectory;
  final int basePort;
  final Duration stallTimeout;

  /// [find] bir cihazı en çok bu kadar arar.
  final Duration findTimeout;

  /// Cihazlar, istekler ya da aktarımların durumu değişti.
  void Function()? onChanged;

  /// Süren aktarımlarda bayt ilerledi; [onChanged]'den ayrı gelir.
  void Function()? onProgress;

  /// Gelen metin. Alınamayacaksa false döner.
  bool Function(Peer from, String text)? onText;

  /// Bu cihazla ortak pano açık mı?
  bool Function(Peer peer)? sharesClipboard;

  /// Ortak panosu açık bir cihazda [age] kadar önce kopyalanan metin.
  void Function(Peer from, String text, Duration age)? onClip;

  /// Karşı taraf bu cihazla ortak panoyu açtı.
  void Function(Peer from)? onClipRequest;

  late final Discovery discovery;
  late final Inbox inbox;
  late final Outbox _outbox;
  late final TransferLog _log = TransferLog(
    onChanged: () => onChanged?.call(),
    onProgress: () => onProgress?.call(),
  );

  static const _peerLifetime = Duration(seconds: 12);

  final Map<String, (Peer, DateTime)> _peers = {};
  HttpServer? _server;
  Timer? _timer;

  /// Tarayıcılar için açık olan link; yoksa null.
  LinkShare? link;

  bool get started => _server != null;

  int get port => _server?.port ?? basePort;

  List<Peer> get peers =>
      [for (final (peer, _) in _peers.values) peer]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// En yeni en başta.
  List<Transfer> get transfers => _log.all;

  Transfer? get pendingOffer => inbox.pendingOffer;

  /// Kapalıyken dosya içerikleri, karşı tarafta da kapalıysa şifresiz gider.
  /// İstekler ve metinler her durumda şifrelidir.
  bool get encryptFiles => _outbox.encryptFiles;
  set encryptFiles(bool on) {
    _outbox.encryptFiles = on;
    inbox.allowPlain = !on;
  }

  Map<String, Object> info() => {
    'v': Peer.currentProtocol,
    'id': id,
    'name': name,
    'platform': platform,
    'port': port,
  };

  Future<void> start() async {
    _server = await _bind()
      ..listen(_handle, onError: (_) {});
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _housekeeping());
    await discovery.start();
  }

  Future<HttpServer> _bind() async {
    for (var offset = 0; offset < 10; offset++) {
      try {
        return await HttpServer.bindSecure(
          InternetAddress.anyIPv4,
          basePort + offset,
          identity.securityContext,
        );
      } on SocketException {
        continue;
      }
    }
    return HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      0,
      identity.securityContext,
    );
  }

  Future<void> stop() async {
    _timer?.cancel();
    await Future.wait([
      for (final transfer in transfers)
        if (!transfer.isFinished) cancel(transfer),
    ]);
    await closeLink();
    await discovery.stop();
    await _server?.close(force: true);
    _server = null;
  }

  void _housekeeping() {
    final now = DateTime.now();
    final before = _peers.length;
    _peers.removeWhere((_, entry) => now.difference(entry.$2) > _peerLifetime);
    if (_peers.length != before) onChanged?.call();
    _log.failStalled(stallTimeout);
  }

  // ---------------------------------------------------------------- cihazlar

  void _seen(Peer peer) {
    final now = DateTime.now();
    final known = _peers[peer.id];
    final old = known?.$1;
    if (known != null && old!.address != peer.address) {
      // Cihaz birden çok ağdan duyuluyorsa (Wi-Fi, VPN...) çalışan ve en uygun
      // adreste kal; daha kötüsüne ancak eskisi susunca geç.
      final better =
          Discovery.addressRank(peer.address) <
          Discovery.addressRank(old.address);
      final silent = now.difference(known.$2) > Discovery.interval * 2;
      if (!better && !silent) return;
    }
    _peers[peer.id] = (peer, now);
    if (old == null ||
        old.name != peer.name ||
        old.address != peer.address ||
        old.port != peer.port) {
      onChanged?.call();
    }
  }

  /// Verilen IP'de LFT çalışıyor mu bakar; varsa cihazı listeye ekler.
  Future<Peer> addByAddress(String address) async {
    var foundSelf = false;
    // Orada ilk port doluysa LFT bir sonrakini açmıştır.
    final answers = Stream.fromFutures([
      for (var offset = 0; offset < 4; offset++)
        _peerAt(address, basePort + offset),
    ]);
    await for (final peer in answers) {
      if (peer == null) continue;
      if (peer.id == id) {
        foundSelf = true;
        continue;
      }
      discovery.manualAddresses.add(address);
      _seen(peer);
      return peer;
    }
    throw LftException(
      foundSelf
          ? tr('Bu, bu cihazın adresi', 'That is the address of this device')
          : tr(
              'Cihaza ulaşılamadı. LFT orada açık mı, aynı ağda mısınız?',
              'Could not reach the device. Is LFT open there, and are you on the same network?',
            ),
    );
  }

  static Future<Peer?> _peerAt(String address, int port) async {
    String? presented;
    final client = newHttpClient((id) {
      presented = id;
      return true;
    });
    try {
      final uri = Uri.https('$address:$port', '/info');
      final request = await client.openUrl('GET', uri)
        ..headers.set('x-lft', '1');
      final response = await request.close();
      final peer = Peer.fromJson(await readJson(response), address);
      return peer?.id == presented ? peer : null;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Cihaz görünene dek seslenip bekler; süre dolarsa null. Arka plandaki
  /// cihazlar kendiliğinden seslenmediği için listede olmayabilirler.
  Future<Peer?> find(String id, {Duration? timeout}) async {
    final limit = timeout ?? findTimeout;
    const step = Duration(milliseconds: 200);
    for (var turn = 0; ; turn++) {
      if (_peers[id] case (final peer, _)) return peer;
      if (step * turn >= limit) return null;
      // Kaybolan tek bir paket aramayı saniyelerce uzatmasın.
      if (turn == 2 || turn == 5 || turn % 10 == 0) {
        unawaited(discovery.announce());
      }
      await Future<void>.delayed(step);
    }
  }

  // -------------------------------------------------------------- aktarımlar

  /// Aktarımı başlatıp hemen döner; ilerleme [Transfer] üzerinden izlenir.
  /// Bitince, nasıl biterse bitsin, [onClosed] çağrılır. [note], dosyaların
  /// yanında gidecek metindir.
  Transfer sendFiles(
    Peer peer,
    List<LocalFile> files, {
    String? note,
    void Function()? onClosed,
  }) => _outbox.send(peer, files, note: note, onClosed: onClosed);

  Future<void> sendText(Peer peer, String text) => _outbox.sendText(peer, text);

  /// Metni karşıdaki panoya koyar. [text] null ise yalnızca ortak panonun orada
  /// da açılmasını ister. Karşı taraf açmadıysa false döner.
  Future<bool> sendClip(
    Peer peer,
    String? text, {
    Duration age = Duration.zero,
  }) => _outbox.sendClip(peer, text, age);

  /// Dosyalar [place] verilmezse [saveDirectory] klasörüne yazılır.
  void accept(Transfer transfer, {SavePlace? place}) =>
      inbox.accept(transfer, place: place);

  void decline(Transfer transfer) {
    if (transfer.status == TransferStatus.waiting) {
      _log.finish(transfer, TransferStatus.declined);
    }
  }

  Future<void> cancel(Transfer transfer) async {
    if (transfer.isFinished) return;
    if (transfer.direction == TransferDirection.send && !transfer.viaLink) {
      return _outbox.cancel(transfer);
    }
    if (transfer.status == TransferStatus.waiting) return decline(transfer);
    // Karşı taraf kopmayı fark etmeden önce haber yola çıksın.
    final told = transfer.viaLink
        ? null
        : tellEnd((identity: identity, info: info), transfer);
    _log.finish(transfer, TransferStatus.cancelled);
    await told;
  }

  void removeFinished() => _log.removeFinished();

  /// Hiçbir şey verilmezse link yalnızca dosya almak için açılır. [onClosed],
  /// dosyalara artık gerek kalmayınca çağrılır.
  Future<void> openLink({
    List<LocalFile> files = const [],
    String? text,
    void Function()? onClosed,
  }) async {
    await closeLink();
    link = await LinkShare.open(
      files: files,
      text: text,
      deviceName: name,
      port: basePort + 10,
      log: _log,
      inbox: inbox,
      onClosed: onClosed,
    );
    onChanged?.call();
  }

  Future<void> closeLink() async {
    final open = link;
    if (open == null) return;
    link = null;
    await open.close();
    onChanged?.call();
  }

  // ------------------------------------------------------------------ sunucu

  Future<void> _handle(HttpRequest request) async {
    try {
      // Tarayıcılar bu başlığı izinsiz gönderemez; böylece açık bir web sayfası
      // arka planda bu cihaza istek atamaz.
      if (request.headers.value('x-lft') != '1') {
        return await request.reply(403);
      }
      switch ((request.method, request.uri.path)) {
        case ('GET', '/info'):
          await request.reply(200, info());
        case ('POST', '/offer'):
          await _onOffer(request);
        case ('POST', '/clip'):
          await _onClip(request);
        case ('PUT', '/upload'):
          await inbox.upload(request);
        case ('POST', '/cancel'):
          await _onCancel(request);
        default:
          await request.reply(404);
      }
    } on FormatException {
      await request.tryReply(400);
    } on Object {
      await request.tryReply(500);
    }
  }

  /// İmzası doğrulanmış isteğin göndereni ve içeriği. İmza tutmuyorsa yanıtı
  /// verip null döner.
  Future<(Peer, Map<Object?, Object?>)?> _authenticate(
    HttpRequest request,
  ) async {
    final bytes = await readAll(request);
    final body = parseJson(bytes);
    if (body is! Map<Object?, Object?>) throw const FormatException();
    final peer = Peer.fromJson(body['from'], request.remoteAddress);
    if (peer == null) throw const FormatException();
    final certificate = base64.decode(
      request.headers.value('x-lft-certificate') ?? '',
    );
    if (Identity.fingerprint(certificate) != peer.id ||
        !Identity.verify(
          bytes,
          recipient: id,
          certificate: certificate,
          signature: request.headers.value('x-lft-signature') ?? '',
        )) {
      await request.reply(401);
      return null;
    }
    _seen(peer);
    return (peer, body);
  }

  Future<void> _onOffer(HttpRequest request) async {
    final (peer, body) = await _authenticate(request) ?? (null, null);
    if (peer == null) return;
    if (body case {'text': final String text}) {
      final taken =
          text.length <= maxTextBytes && (onText?.call(peer, text) ?? false);
      return request.reply(taken ? 200 : 409);
    }
    if (body case {
      'id': final String id,
      'files': final Object files,
    } when id.length == 32) {
      final note = body['note'];
      if (note != null && (note is! String || note.length > maxTextBytes)) {
        throw const FormatException();
      }
      return inbox.receive(
        request,
        Transfer(
          id: id,
          direction: TransferDirection.receive,
          peer: peer,
          files: Inbox.parseFiles(files),
          note: note is String && note.trim().isNotEmpty ? note : null,
        ),
        byPipe: body['pipe'] == 1,
        plain: body['plain'] == true,
      );
    }
    throw const FormatException();
  }

  Future<void> _onClip(HttpRequest request) async {
    final (peer, body) = await _authenticate(request) ?? (null, null);
    if (peer == null) return;
    final shares = sharesClipboard?.call(peer) ?? false;
    final text = body!['text'], age = body['age'];
    if (text == null) {
      onClipRequest?.call(peer);
    } else if (text is! String || age is! int || age < 0) {
      throw const FormatException();
    } else if (shares) {
      onClip?.call(peer, text, Duration(milliseconds: age));
    }
    await request.reply(shares ? 200 : 403);
  }

  /// Karşı taraf vazgeçti ya da sürdüremiyor. Aktarımın numarasını iki taraftan
  /// başkası bilmez.
  Future<void> _onCancel(HttpRequest request) async {
    final body = await readJson(request);
    if (body case {'id': final String id}) {
      final going = _outbox[id];
      final transfer =
          going ?? (inbox.current?.id == id ? inbox.current : null);
      final error = body['error'];
      if (transfer == null) {
        // Bu arada bitmiş.
      } else if (error is String && error.length <= 300) {
        _log.finish(
          transfer,
          TransferStatus.failed,
          '${transfer.peer.name}: $error',
        );
      } else if (going != null) {
        _outbox.cancelled(going, _theyCancelled);
      } else {
        _log.finish(transfer, TransferStatus.cancelled, _theyCancelled);
      }
    }
    await request.reply(200);
  }

  static String get _theyCancelled =>
      tr('Karşı taraf iptal etti', 'Cancelled by the other side');

  // ------------------------------------------------------------------- testler

  /// Ağ olmadan gelen istek.
  @visibleForTesting
  void debugOffer(Transfer transfer) => inbox.open(transfer);

  @visibleForTesting
  void debugFinish() => _log.finish(inbox.current!, TransferStatus.done);

  @visibleForTesting
  ({int port, bool sealed})? get debugPipe => inbox.debugPipe;
}
