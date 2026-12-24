import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'language.dart';
import 'inbox.dart';
import 'link_page.dart';
import 'models.dart';
import 'transfer_log.dart';
import 'wire.dart';

/// LFT kurulu olmayan cihazlar için tarayıcıda açılan küçük sayfa. Seçilenler
/// oradan indirilir, oradan bu cihaza dosya da yüklenir.
///
/// Sayfa şifresizdir (HTTP): kendi imzaladığımız sertifikayı tarayıcılar
/// korkutucu bir uyarıyla karşılar. Koruma, linkteki tahmin edilemez koddur.
class LinkShare {
  LinkShare._(
    this._server, {
    required this.files,
    required this.text,
    required this.deviceName,
    required this.log,
    required this.inbox,
    required this.onClosed,
  }) {
    _server.listen(_handle, onError: (_) {});
  }

  static Future<LinkShare> open({
    required List<LocalFile> files,
    required String? text,
    required String deviceName,
    required int port,
    required TransferLog log,
    required Inbox inbox,
    void Function()? onClosed,
  }) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    return LinkShare._(
      server,
      files: List.of(files),
      text: text,
      deviceName: deviceName,
      log: log,
      inbox: inbox,
      onClosed: onClosed,
    );
  }

  final HttpServer _server;
  final List<LocalFile> files;
  final String? text;
  final String deviceName;
  final TransferLog log;
  final Inbox inbox;

  /// Dosyalara artık gerek kalmadı.
  final void Function()? onClosed;

  /// Verilecek bir şey yok, yalnızca dosya almak için açıldı.
  bool get receivesOnly => files.isEmpty && text == null;

  /// Elle de yazılabilsin diye kısa; birbirine benzeyen harfler yok.
  final String code = () {
    const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    return List.generate(8, (_) => letters[random.nextInt(31)]).join();
  }();

  String urlFor(String address) => 'http://$address:${_server.port}/$code';

  Future<void> close() async {
    for (final transfer in log.all.toList()) {
      if (transfer.viaLink) log.finish(transfer, TransferStatus.cancelled);
    }
    await _server.close(force: true);
    onClosed?.call();
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      await _route(request);
    } on Object catch (error) {
      try {
        request.response.statusCode = error is FormatException
            ? HttpStatus.badRequest
            : HttpStatus.internalServerError;
        await request.response.close();
      } on Object {
        // Yanıt çoktan başlamış ya da tarayıcı bağlantıyı kapatmış.
      }
    }
  }

  Future<void> _route(HttpRequest request) async {
    final response = request.response;
    final segments = request.uri.pathSegments;
    final reads = request.method == 'GET' || request.method == 'HEAD';
    final page = reads && '${request.headers['accept']}'.contains('text/html');
    if (segments.isEmpty || segments.first != code) {
      if (page) return writeNotFoundPage(request);
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    switch ((request.method, segments.sublist(1))) {
      case ('GET' || 'HEAD', []):
        writeSharePage(
          request,
          code: code,
          deviceName: deviceName,
          files: files,
          text: text,
        );
      case ('GET' || 'HEAD', [final index]) when _fileAt(index) != null:
        final file = _fileAt(index)!;
        if (request.method == 'GET') return _download(request, file);
        _describe(response, await file.refreshed());
      case ('POST', ['offer']):
        return _offer(request);
      case ('PUT', ['upload']):
        return inbox.upload(request);
      case ('POST', ['cancel']):
        return _cancel(request);
      case _:
        if (page) return writeNotFoundPage(request);
        response.statusCode = reads
            ? HttpStatus.notFound
            : HttpStatus.methodNotAllowed;
    }
    await response.close();
  }

  LocalFile? _fileAt(String segment) {
    final index = int.tryParse(segment);
    return index == null || index < 0 || index >= files.length
        ? null
        : files[index];
  }

  /// İndirilecek dosyanın başlıkları.
  static void _describe(HttpResponse response, LocalFile file) {
    final name = file.name.split('/').last;
    final plain = name.replaceAll(RegExp(r'[^\x20-\x7e]|["\\]'), '_');
    response
      ..contentLength = file.size
      ..headers.contentType = ContentType.binary
      ..headers.set('x-content-type-options', 'nosniff')
      ..headers.set('cache-control', 'no-store')
      ..headers.set(
        'content-disposition',
        'attachment; filename="$plain"; '
            "filename*=UTF-8''${Uri.encodeComponent(name)}",
      );
  }

  Future<void> _download(HttpRequest request, LocalFile listed) async {
    final response = request.response;
    LocalFile file;
    try {
      file = await listed.refreshed();
    } on FileSystemException {
      file = listed; // Nedeni aşağıda, okunurken ortaya çıkar.
    }
    final transfer = Transfer(
      id: randomId(),
      direction: TransferDirection.send,
      viaLink: true,
      peer: _visitor(request),
      files: [FileMeta(id: '0', name: file.name, size: file.size)],
    );
    // Tarayıcılar indirmeyi çoğu zaman yarıda bırakıp baştan ister.
    log.all.removeWhere(
      (other) =>
          other.viaLink &&
          other.direction == TransferDirection.send &&
          other.status == TransferStatus.failed &&
          other.peer.id == transfer.peer.id &&
          other.files.single.name == file.name,
    );

    var replying = false;
    log
      ..add(
        transfer,
        release: (status) {
          // Karşı taraf okumayı bıraktıysa yazma sonsuza dek bekler; süreyi
          // doldurmak bağlantıyı kapatır.
          if (replying && status != TransferStatus.done) {
            response.deadline = Duration.zero;
          }
        },
      )
      ..begin(transfer);

    final chunks = StreamIterator(file.read());
    try {
      // Yanıta, dosyanın okunabildiği görülünce başlanır. Yoksa tarayıcı
      // yalnızca kopan bir bağlantı görür.
      final some = await chunks.moveNext();
      if (!some && listed.size > 0) {
        throw FileSystemException('Dosya boşalmış', file.name);
      }
      if (transfer.isFinished) return;
      replying = true;
      _describe(response, file);
      Stream<List<int>> body() async* {
        for (var more = some; more; more = await chunks.moveNext()) {
          if (transfer.isFinished) {
            throw LftException(tr('İptal edildi', 'Cancelled'));
          }
          log.progress(transfer, chunks.current.length);
          yield chunks.current;
        }
      }

      await response.addStream(body());
      await response.close();
      transfer.doneBytes == file.size
          ? log.finish(transfer, TransferStatus.done)
          : _fail(transfer);
    } on FileSystemException catch (error) {
      if (!replying) {
        await writeUnreadablePage(request, file).catchError((_) {});
      }
      log.finish(transfer, TransferStatus.failed, LocalFile.describe(error));
    } on Object {
      _fail(transfer);
    } finally {
      await chunks.cancel();
    }
  }

  void _fail(Transfer transfer) => log.finish(
    transfer,
    TransferStatus.failed,
    tr('İndirme yarıda kesildi', 'The download was interrupted'),
  );

  Future<void> _offer(HttpRequest request) async {
    if (await readJson(request) case {
      'id': final String id,
      'files': final Object files,
    } when id.length == 32) {
      return inbox.receive(
        request,
        Transfer(
          id: id,
          direction: TransferDirection.receive,
          viaLink: true,
          peer: _visitor(request),
          files: Inbox.parseFiles(files),
        ),
      );
    }
    throw const FormatException();
  }

  Future<void> _cancel(HttpRequest request) async {
    final transfer = inbox.current;
    if (await readJson(request) case {
      'id': final String id,
    } when transfer != null && transfer.viaLink && transfer.id == id) {
      log.finish(
        transfer,
        TransferStatus.cancelled,
        tr('Karşı taraf iptal etti', 'Cancelled by the other side'),
      );
    }
    await request.reply(200);
  }

  /// Linki açan tarayıcı. Kimliği doğrulanamaz; adı yalnızca bir tahmindir.
  static Peer _visitor(HttpRequest request) {
    final agent = request.headers.value(HttpHeaders.userAgentHeader) ?? '';
    final (name, platform) = switch (agent) {
      _ when agent.contains('iPhone') => ('iPhone', 'ios'),
      _ when agent.contains('iPad') => ('iPad', 'ios'),
      _ when agent.contains('Android') => (
        tr('Android telefon', 'Android phone'),
        'android',
      ),
      _ when agent.contains('Windows') => (
        tr('Windows bilgisayar', 'Windows computer'),
        'windows',
      ),
      _ when agent.contains('Macintosh') => ('Mac', 'macos'),
      _ => (tr('Tarayıcı', 'Browser'), 'web'),
    };
    final address = request.remoteAddress;
    return Peer(
      id: 'link-$address',
      name: name,
      platform: platform,
      address: address,
      port: 1,
    );
  }
}
