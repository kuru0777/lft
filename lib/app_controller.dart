import 'dart:async';
import 'dart:io';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/language.dart';
import 'android_place.dart';
import 'core/models.dart';
import 'core/names.dart';
import 'core/node.dart';
import 'core/save_place.dart';
import 'core/wire.dart' show checkTextSize;
import 'draft.dart';
import 'known_devices.dart';
import 'native.dart';
import 'pasted_files.dart';
import 'send_report.dart';
import 'shared_clipboard.dart';
import 'store.dart';

class ReceivedText {
  const ReceivedText(this.from, this.text);
  final Peer from;
  final String text;
}

/// Dinleyenlere haber vermekten başka işi olmayan.
class Ticker extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// Arayüz ile [LftNode] arasındaki durum.
class AppController extends ChangeNotifier {
  @visibleForTesting
  AppController(this._settings, this.node) : devices = KnownDevices(_settings) {
    acceptAll = _settings.getBool(_kAcceptAll) ?? false;
    askFolder = _settings.getBool(_kAskFolder) ?? false;
    background = _settings.getBool(_kBackground) ?? false;
    introSeen = _settings.getBool(_kIntroSeen) ?? false;
    node.discovery.knownAddresses = devices.addresses;
    node.inbox
      ..autoAccept = ((peer) => acceptAll || autoAccepts(peer.id))
      ..onFileSaved = Native.scanFile;
    node
      ..encryptFiles = _settings.getBool(_kEncrypt) ?? true
      ..sharesClipboard = ((peer) => devices[peer.id]?.sharesClipboard ?? false)
      ..onClip = _onClip
      ..onClipRequest = _onClipRequest
      ..onChanged = _onNodeChanged
      ..onProgress = _onProgress
      ..onText = _onText;
  }

  static const _kName = 'name', _kFolder = 'folder';
  static const _kManual = 'manualAddresses', _kIntroSeen = 'introSeen';
  static const _kAcceptAll = 'acceptAll', _kEncrypt = 'encrypt';
  static const _kAskFolder = 'askFolder';
  // Android tarafı da bu ayarı aynı adla okur (Lft.kt).
  static const _kBackground = 'background';

  /// Ayarları okur. Ağ [start] ile açılır; pencere onu beklemeden görünür.
  static Future<AppController> create() async {
    final settings = await Store.openSettings();
    final node = LftNode(
      identity: await Store.openIdentity(settings),
      name: settings.getString(_kName) ?? await Native.deviceName(),
      platform: Platform.operatingSystem,
      saveDirectory: settings.getString(_kFolder) ?? await _defaultFolder(),
      newSeal: Native.newSeal,
    );
    node.discovery.manualAddresses.addAll(
      settings.getStringList(_kManual) ?? const [],
    );
    return AppController(settings, node);
  }

  /// [arguments] Windows'ta komut satırıdır: sağ tıkla seçilen dosyalar ya da
  /// bilgisayar açılışında [hiddenFlag].
  Future<void> start([List<String> arguments = const []]) async {
    try {
      await node.start();
    } on Object catch (error) {
      debugPrint('Ağ açılamadı: $error');
      onMessage?.call(
        tr(
          'Ağ açılamadı. LFT\'yi kapatıp yeniden aç.',
          'Could not open the network. Close LFT and open it again.',
        ),
      );
    }
    notifyListeners();
    Native.listen(
      onShared: _takeShared,
      onPaths: openArguments,
      onAnswer: _answer,
      onChoose: _chooseFor,
      onShown: (shown) => this.shown = shown,
      onCopied: clipboard.copied,
      onSendClip: _sendClip,
    );
    unawaited(checkFirewall());
    _applyClipboard();
    unawaited(_publishTargets());
    if (background) {
      unawaited(Native.setBackground(true));
    } else if (arguments.contains(hiddenFlag)) {
      // Simgesi olmayan gizli bir pencereye kullanıcı ulaşamazdı.
      unawaited(Native.showWindow());
    }
    openArguments(arguments);
    unawaited(_takeShared(opening: true));
    unawaited(FolderPlace.removeLeftovers(node.saveDirectory));
    unawaited(PastedFiles.removeLeftovers());
    if (Platform.isAndroid) {
      // Seçilen dosyaların önceki açılıştan kalan geçici kopyaları.
      unawaited(FilePicker.clearTemporaryFiles().catchError((_) {}));
    }
  }

  /// LFT neyle açıldıysa (paylaşılan içerik, sağ tıkla seçilen dosya) belli.
  /// Tanıtım bunu bekler.
  bool isOpened = false;

  @visibleForTesting
  void opened() {
    isOpened = true;
    notifyListeners();
  }

  /// Gönderilecek bir şey seçili ya da yolda.
  bool get hasErrand =>
      draft.isNotEmpty ||
      draft.isReading ||
      seeking != null ||
      picked != null ||
      _directPaths.isNotEmpty;

  /// Ekrana her dönüşte: ağ, izin ve klasör bu arada değişmiş olabilir.
  Future<void> resumed() async {
    unawaited(node.discovery.announce());
    unawaited(checkFirewall());
    // Eski Android'de depolama izni sonradan verilmiş olabilir.
    if (!Platform.isAndroid || _settings.containsKey(_kFolder)) return;
    final folder = await _defaultFolder();
    if (folder == node.saveDirectory) return;
    node.saveDirectory = folder;
    notifyListeners();
  }

  static const hiddenFlag = '--background';

  /// Ardından gelen dosya, numarası verilen cihaza doğrudan gönderilir. Sağ tık
  /// menüsündeki komutta da böyle yazar (shell.cpp).
  static const targetFlag = '--to=';

  /// Gönderimin sonucu bu dosyaya yazılır (bkz. [SendReport]).
  static const reportFlag = '--report=';

  /// Windows'un Paylaş penceresinden gelenler (windows/share/main.cpp): seçili
  /// olanların yerine geçer. İkincisi, kodlanmış metni taşır.
  static const sharedFlag = '--shared', textFlag = '--text=';

  static Future<String> _defaultFolder() async {
    if (Platform.isAndroid) {
      const folder = '/storage/emulated/0/Download/LFT';
      try {
        await Directory(folder).create(recursive: true);
        return folder;
      } on FileSystemException {
        // Eski Android'de izin verilmediyse uygulamanın kendi klasörü.
        final own = await getExternalStorageDirectory();
        return '${(own ?? await getApplicationDocumentsDirectory()).path}/LFT';
      }
    }
    final downloads =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    return '${downloads.path}${Platform.pathSeparator}LFT';
  }

  final SharedPreferences _settings;
  final LftNode node;
  final KnownDevices devices;

  late final draft = Draft(
    onChanged: notifyListeners,
    onProblem: (message) => onMessage?.call(message),
  );

  /// Süren aktarımlar ilerledikçe haber verir. Bütün sayfa değil, yalnızca
  /// ilerlemeyi gösteren satırlar dinler.
  final progress = Ticker();

  /// Gelen ve henüz kapatılmamış metinler.
  final List<ReceivedText> texts = [];

  /// Seçme penceresi uygulama penceresinin arkasında kaybolmasın.
  static const _modal = WindowsOptions(lockParentWindow: true);

  /// Kısa hata mesajlarını gösterecek yer; sayfa açılınca bağlanır.
  void Function(String message)? onMessage;

  /// Güvenlik duvarı diğer cihazların bu bilgisayara ulaşmasını engelliyor.
  bool firewallBlocked = false;

  bool _awake = false;
  Transfer? _lastOffer;
  final Set<Transfer> _unfinished = {};
  (String, int)? _lastWork;
  DateTime _workSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _shown = true, _foreground = false;

  /// Uygulama ekranda mı? Arka plandayken ağda sessiz kalınır ve olanlar
  /// bildirimle duyurulur.
  bool get visible => _shown && _foreground;

  set foreground(bool value) {
    final left = _foreground && !value;
    _foreground = value;
    node.discovery.quiet = !visible;
    // Yanıtlanmadan çıkılan istek unutulmasın. Klasör seçilirken de sistemin
    // ekranı öne geçer; o çıkmak sayılmaz.
    if (left && node.platform == 'android' && !_choosing) _announceOffer();
  }

  /// Windows: pencere, saatin yanındaki simgeye küçültülmüş değil.
  set shown(bool value) {
    _shown = value;
    node.discovery.quiet = !visible;
  }

  void _announce(String title, String text, {String? offerId}) {
    // Windows, pencere öndeyse kendisi susar; arkadaysa görev çubuğunda yanıp
    // söner. Android'de ekranda olan uygulama ayrıca bildirim göstermez.
    if (visible && !Platform.isWindows) return;
    unawaited(Native.notify(title, text, offerId: offerId, choose: askFolder));
  }

  void _announceOffer() {
    final offer = _lastOffer;
    if (offer == null) return;
    _announce(
      tr(
        '${offer.peer.name} dosya göndermek istiyor',
        '${offer.peer.name} wants to send you files',
      ),
      _describe(offer),
      offerId: offer.id,
    );
  }

  bool _onText(Peer from, String text) {
    if (texts.length >= 20) return false;
    texts.add(ReceivedText(from, text));
    _announce(
      tr('${from.name} metin gönderdi', '${from.name} sent you text'),
      text.length > 500 ? text.substring(0, 500) : text,
    );
    notifyListeners();
    return true;
  }

  /// Yanındaki metni kullanıcının okuduğu aktarımlar.
  final Set<Transfer> _readNotes = {};

  /// Sorulmadan ya da bildirimden kabul edilenin metni okunmadı; ayrıca
  /// gösterilir.
  void _showNote(Transfer transfer) {
    if (transfer.note case final note?
        when transfer.direction == TransferDirection.receive &&
            transfer.status == TransferStatus.active &&
            _readNotes.add(transfer)) {
      _onText(transfer.peer, note);
    }
  }

  void _onNodeChanged() {
    _rememberPeers();
    clipboard.peersChanged();
    _reportWork();

    final offer = node.pendingOffer;
    if (offer != _lastOffer) {
      if (_lastOffer != null) unawaited(Native.clearOfferNotice());
      _lastOffer = offer;
      _announceOffer();
    }

    for (final transfer in node.transfers) {
      if (!transfer.isFinished) {
        _unfinished.add(transfer);
        _showNote(transfer);
      } else if (_unfinished.remove(transfer)) {
        _readNotes.remove(transfer);
        _announceEnd(transfer);
      }
    }
    _updateReports();
    notifyListeners();
  }

  void _onProgress() {
    _reportWork();
    _updateReports();
    progress.tick();
  }

  static String _describe(Transfer transfer) => transfer.files.length == 1
      ? shortName(transfer.files.single.name)
      : countFiles(transfer.files.length);

  void _announceEnd(Transfer transfer) {
    final received = transfer.direction == TransferDirection.receive;
    // Linkten indirenler art arda çok sayıda istek yapabilir.
    if (transfer.viaLink && !received) return;
    final what = _describe(transfer);
    switch (transfer.status) {
      case TransferStatus.done:
        _announce(
          received
              ? tr(
                  '${transfer.peer.name} cihazından alındı',
                  'Received from ${transfer.peer.name}',
                )
              : tr(
                  '${transfer.peer.name} cihazına gönderildi',
                  'Sent to ${transfer.peer.name}',
                ),
          what,
        );
      case TransferStatus.failed:
        _announce(
          tr('Aktarım tamamlanamadı', 'Transfer failed'),
          transfer.error ?? what,
        );
      case TransferStatus.declined when !received:
        _announce(
          tr(
            '${transfer.peer.name} kabul etmedi',
            '${transfer.peer.name} declined',
          ),
          what,
        );
      case _:
    }
  }

  /// Süren işi en çok saniyede bir bildirir.
  void _reportWork() {
    final active = [
      for (final transfer in node.transfers)
        if (transfer.status == TransferStatus.active) transfer,
    ];
    if (active.isNotEmpty != _awake) {
      _awake = active.isNotEmpty;
      unawaited(Native.keepAwake(_awake));
    }

    final waiting = node.transfers.any((t) => !t.isFinished);
    final (String, int)? work = active.isNotEmpty
        ? (
            active.first.direction == TransferDirection.send
                ? tr(
                    '${active.first.peer.name} cihazına gönderiliyor',
                    'Sending to ${active.first.peer.name}',
                  )
                : tr(
                    '${active.first.peer.name} cihazından alınıyor',
                    'Receiving from ${active.first.peer.name}',
                  ),
            (active.first.progress * 100).floor(),
          )
        : waiting
        ? (tr('Onay bekleniyor', 'Waiting for approval'), -1)
        : node.link != null
        ? (tr('Link paylaşımı açık', 'Link sharing is on'), -1)
        : null;
    if (work == _lastWork) return;
    final now = DateTime.now();
    final onlyProgress = work?.$1 == _lastWork?.$1;
    if (onlyProgress && now.difference(_workSentAt).inMilliseconds < 1000) {
      return;
    }
    _lastWork = work;
    _workSentAt = now;
    unawaited(Native.setWork(work));
  }

  // ------------------------------------------------------------ gelen istekler

  /// Kabul edilen dosyaların yazılacağı yeri kullanıcıya seçtirir; vazgeçerse
  /// null.
  @visibleForTesting
  Future<SavePlace?> Function() choosePlace = _choosePlace;
  bool _choosing = false;

  static Future<SavePlace?> _choosePlace() async {
    final folder = await FilePicker.pickDirectory(
      dialogTitle: tr(
        'Dosyalar nereye kaydedilsin?',
        'Where should the files be saved?',
      ),
      windowsOptions: _modal,
      androidOptions: const FilePickerAndroidOptions(
        safOptions: AndroidSAFOptions(
          accessMode: AndroidSAFAccessMode.readWrite,
          grant: AndroidSAFGrant.lifetime,
        ),
      ),
    );
    if (folder == null) return null;
    return folder.isScheme('file')
        ? FolderPlace(folder.toFilePath())
        : AndroidPlace(folder);
  }

  /// [always], bu cihazdan gelenler bundan sonra sorulmasın demektir. Klasör her
  /// zaman soruluyorsa önce o seçilir; seçilmezse istek yanıt beklemeyi sürdürür.
  /// [read], isteğin ve yanındaki metnin ekranda okunduğudur.
  Future<void> acceptOffer(
    Transfer offer, {
    bool always = false,
    bool read = true,
  }) async {
    SavePlace? place;
    if (askFolder) {
      if (_choosing) return;
      _choosing = true;
      try {
        place = await choosePlace();
      } on PlatformException catch (error) {
        debugPrint('Klasör seçilemedi: $error');
        onMessage?.call(
          tr(
            'Klasör seçilemedi. Başka bir klasör dene.',
            'Could not use that folder. Try another one.',
          ),
        );
      } finally {
        _choosing = false;
      }
      if (place == null) return;
      if (node.pendingOffer != offer) {
        place.close();
        onMessage?.call(
          offer.status == TransferStatus.failed
              ? tr(
                  'Süre doldu, istek kapandı. Yeniden göndermesini iste.',
                  'The request timed out. Ask them to send it again.',
                )
              : tr(
                  '${offer.peer.name} bu arada vazgeçti',
                  '${offer.peer.name} cancelled in the meantime',
                ),
        );
        return;
      }
    }
    if (always) unawaited(setAutoAccept(devices.remember(offer.peer), true));
    if (read) _readNotes.add(offer);
    node.accept(offer, place: place);
  }

  void _answer(String offerId, bool accepted) {
    final offer = node.pendingOffer;
    if (offer == null || offer.id != offerId) return;
    accepted ? node.accept(offer) : node.decline(offer);
  }

  /// Android: bildirimdeki "Klasör seç".
  void _chooseFor(String offerId) {
    final offer = node.pendingOffer;
    if (offer?.id == offerId) unawaited(acceptOffer(offer!, read: false));
  }

  Future<void> copyNote(String note) async {
    await Clipboard.setData(ClipboardData(text: note));
    onMessage?.call(tr('Metin kopyalandı', 'Text copied'));
  }

  void dismissText(ReceivedText text) {
    texts.remove(text);
    notifyListeners();
  }

  // ---------------------------------------------------------- tanıdık cihazlar

  void _rememberPeers() {
    if (!devices.meet(node.peers)) return;
    node.discovery.knownAddresses = devices.addresses;
    unawaited(devices.save());
    unawaited(_publishTargets());
  }

  bool autoAccepts(String id) => devices[id]?.autoAccept ?? false;

  /// Ayarlarda listelenenler.
  List<KnownDevice> get listedDevices => devices.listed(node.peers);

  Future<void> setAutoAccept(KnownDevice device, bool on) async {
    device.autoAccept = on;
    notifyListeners();
    await devices.save();
  }

  // -------------------------------------------------------------- ortak pano

  late final clipboard = SharedClipboard(
    node: node,
    devices: () => devices.sharingClipboard.map((device) => device.id),
    onChanged: notifyListeners,
  );

  /// Ortak panosu açık cihazlar.
  List<KnownDevice> get clipboardDevices => devices.sharingClipboard;

  void _applyClipboard() =>
      unawaited(Native.setClipboardShared(clipboardDevices.isNotEmpty));

  Future<void> setSharesClipboard(KnownDevice device, bool on) async {
    device.sharesClipboard = on;
    clipboard.refused.remove(device.id);
    _applyClipboard();
    notifyListeners();
    await devices.save();
    if (!on) return;
    final peer = await node.find(device.id);
    if (peer != null && device.sharesClipboard) await clipboard.ask(peer);
  }

  void answerClipRequest(Peer peer, {required bool accept}) {
    clipboard.dismiss(peer);
    if (accept) {
      unawaited(setSharesClipboard(devices.remember(peer), true));
    } else {
      notifyListeners();
    }
  }

  void _onClipRequest(Peer from) {
    if (!clipboard.asked(from)) return;
    _announce(
      tr(
        '${from.name} ortak pano açmak istiyor',
        '${from.name} wants to share the clipboard',
      ),
      tr('Yanıtlamak için LFT\'yi aç', 'Open LFT to answer'),
    );
    notifyListeners();
  }

  Future<void> _onClip(Peer from, String text, Duration age) async {
    if (await clipboard.received(text, age) && visible) {
      onMessage?.call(
        tr(
          '${from.name} panosu buraya kopyalandı',
          'Copied from the clipboard of ${from.name}',
        ),
      );
    }
  }

  /// Android: ana sayfadaki "Panoyu gönder".
  Future<void> sendClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    onMessage?.call(await clipboard.sendNow(data?.text ?? ''));
  }

  /// Android: bildirimdeki "Panoyu gönder". Uygulama ekranda değildir.
  Future<void> _sendClip(String text) async =>
      Native.toast(await clipboard.sendNow(text));

  // ------------------------------------------------------------- hızlı hedef

  List<QuickTarget> get quickTargets => devices.quickTargets;

  List<QuickTarget>? _published;

  /// Sistem menülerini, sıralama ya da adlar değiştiyse yeniler.
  Future<void> _publishTargets() async {
    final targets = quickTargets;
    if (listEquals(targets, _published)) return;
    _published = targets;
    await Native.setShareTargets(targets);
    if (Platform.isWindows && (await Native.shellOptions()).menu) {
      await Native.setShellMenu(true, quick: targets.firstOrNull);
    }
  }

  /// Sistemin dili değişti: ekrandakiler ve Windows menüleri yeniden yazılsın.
  void languageChanged() {
    _published = null;
    unawaited(_publishTargets());
    _reportWork();
    notifyListeners();
  }

  final List<String> _sought = [];

  /// Şu an aranan hızlı hedefin adı.
  String? get seeking => _sought.lastOrNull;

  Future<Peer?> _seek(String id) async {
    final name = devices[id]?.name ?? tr('Cihaz', 'that device');
    _sought.add(name);
    notifyListeners();
    final peer = await node.find(id);
    _sought.remove(name);
    if (peer == null) {
      onMessage?.call(
        tr(
          '$name bulunamadı. Orada LFT açık mı?',
          '$name was not found. Is LFT open there?',
        ),
      );
    }
    notifyListeners();
    return peer;
  }

  /// Telefonda LFT simgesinden seçilen, ne gönderileceği sorulacak cihaz. Ana
  /// sayfa bunu görünce sorar.
  Peer? picked;

  Future<void> pickFor(String id) async {
    picked = await _seek(id);
    if (picked != null) notifyListeners();
  }

  final Map<String, List<String>> _directPaths = {};
  Timer? _directTimer;

  /// Komut satırıyla gelenler. Windows seçilen her dosya için ayrı bir komut
  /// çalıştırır; aynı cihaza gidenler birikince tek aktarımda yollanır.
  void openArguments(List<String> arguments) {
    final plain = <String>[];
    final direct = <String, List<String>>{};
    String? target;
    SendReport? report;
    for (final argument in arguments) {
      if (argument == sharedFlag) {
        draft.clear();
      } else if (argument.startsWith(textFlag)) {
        draft.text = _decode(argument.substring(textFlag.length));
      } else if (argument.startsWith(targetFlag)) {
        target = argument.substring(targetFlag.length);
      } else if (argument.startsWith(reportFlag)) {
        report = SendReport.create(argument.substring(reportFlag.length));
      } else if (argument.startsWith('--')) {
        continue;
      } else if (target != null) {
        (direct[target] ??= []).add(argument);
        target = null;
      } else {
        plain.add(argument);
      }
    }
    if (plain.isNotEmpty) unawaited(addPaths(plain));
    if (report != null) {
      // Hepsi tek komutla geldi, başkası beklenmez.
      if (direct.entries.toList() case [final only]) {
        unawaited(_sendPathsTo(only.key, only.value, report));
      } else {
        report.fail(
          tr(
            'Tek bir cihaz ve en az bir dosya yazılmalı',
            'Give exactly one device and at least one file',
          ),
        );
      }
      return;
    }
    if (direct.isEmpty) return;
    direct.forEach((id, paths) => (_directPaths[id] ??= []).addAll(paths));
    _directTimer?.cancel();
    _directTimer = Timer(const Duration(seconds: 1), () {
      final batches = Map.of(_directPaths);
      _directPaths.clear();
      batches.forEach((id, paths) => unawaited(_sendPathsTo(id, paths)));
    });
  }

  static String _decode(String text) {
    try {
      return Uri.decodeComponent(text);
    } on Object {
      // Elle yazılmış, kodlanmamış metin.
      return text;
    }
  }

  Future<void> _sendPathsTo(
    String id,
    List<String> paths, [
    SendReport? report,
  ]) async {
    try {
      final missing = [
        for (final path in paths)
          if (!await FileSystemEntity.isDirectory(path) &&
              !await File(path).exists())
            path,
      ];
      // Sonucu isteyen program, eksik giden dosyayı gitti sanmasın.
      if (report != null && missing.isNotEmpty) {
        return report.fail(
          tr(
            'Bulunamadı: ${missing.join(', ')}',
            'Not found: ${missing.join(', ')}',
          ),
        );
      }
      final files = await LocalFile.expand(paths);
      if (files.isNotEmpty) {
        return await sendDirect(id, files: files, report: report);
      }
      report?.fail(tr('Klasörde dosya yok', 'The folder has no files'));
      if (report == null) {
        _announce(
          tr('Gönderilecek dosya bulunamadı', 'No files to send'),
          paths.join(', '),
        );
      }
    } on FileSystemException catch (error) {
      debugPrint('Dosya okunamadı: $error');
      report?.fail(LocalFile.describe(error));
      _announce(
        tr('Dosyalar gönderilemedi', 'Could not send the files'),
        tr('Erişim iznini kontrol et.', 'Check that you have access to them.'),
      );
    }
  }

  /// Cihazı bulup sormadan gönderir. Bulunamazsa seçilenler ana sayfada kalır;
  /// [report] varsa isteyen program sonucu ondan öğrenir, pencere açılmaz.
  Future<void> sendDirect(
    String id, {
    List<LocalFile> files = const [],
    String? text,
    SendReport? report,
  }) async {
    final what = (files: files, text: text);
    final peer = await _seek(id);
    if (peer != null) {
      _announce(
        tr('${peer.name} cihazına gönderiliyor', 'Sending to ${peer.name}'),
        text ??
            (files.length == 1
                ? shortName(files.single.name)
                : countFiles(files.length)),
      );
      return _send(peer, what, report);
    }
    if (report != null) {
      return report.notFound(devices[id]?.name ?? tr('Cihaz', 'that device'));
    }
    if (text != null) draft.text = text;
    if (files.isNotEmpty) await draft.add(() => files);
    unawaited(Native.showWindow());
  }

  // ---------------------------------------------------------------- gönderme

  Future<void> pickFiles() => _pick(FileType.any);

  Future<void> pickMedia() => _pick(FileType.media);

  Future<void> _pick(FileType type) async {
    final picked = await FilePicker.pickFiles(
      type: type,
      windowsOptions: _modal,
      // Büyük videolar gönderilmeden önce bir de kopyalanmasın.
      androidOptions: const FilePickerAndroidOptions(
        safOptions: AndroidSAFOptions(copyToCache: false, persistGrant: false),
      ),
    );
    if (picked.isEmpty) return;
    final uris = [
      for (final file in picked)
        // Uri, sunucu adını küçük harfe çevirir; OneDrive gibi adında büyük
        // harf olanlar sonra bulunamazdı.
        if (file.uri.isScheme('content')) file.xFile.path,
    ];
    await draft.add(
      () async => [
        if (uris.isNotEmpty) ...await Native.describe(uris),
        ...await LocalFile.expand([
          for (final file in picked)
            if (file.path case final String path) path,
        ]),
      ],
    );
  }

  Future<void> pickFolder() async {
    final folder = await FilePicker.pickDirectory(windowsOptions: _modal);
    if (folder == null || !folder.isScheme('file')) return;
    await addPaths([folder.toFilePath()]);
  }

  Future<void> addPaths(List<String> paths) =>
      draft.add(() => LocalFile.expand(paths));

  /// Panodakini seçilenlere katar.
  Future<void> paste() async {
    final (:text, :files) = await Native.readClip();
    if (files != null) return draft.add(files);
    if (text == null || text.trim().isEmpty) {
      onMessage?.call(
        tr(
          'Panoda gönderilecek bir şey yok.',
          'Nothing on the clipboard to send.',
        ),
      );
      return;
    }
    draft.text = [?draft.text, text].join('\n');
  }

  Future<void> _takeShared({bool opening = false}) async {
    try {
      final shared = await Native.takeShared();
      if (shared != null) unawaited(_useShared(shared));
    } on PlatformException catch (error) {
      debugPrint('Paylaşılan alınamadı: $error');
      onMessage?.call(
        tr('Paylaşılan içerik okunamadı.', 'Could not read what was shared.'),
      );
    }
    if (opening) opened();
  }

  Future<void> _useShared(SharedContent shared) async {
    final (:files, :text, :target, :pick) = shared;
    final hasText = text != null && text.trim().isNotEmpty;
    if (pick) {
      if (target != null) await pickFor(target);
    } else if (target != null && (files.isNotEmpty || hasText)) {
      await sendDirect(target, files: files, text: files.isEmpty ? text : null);
    } else if (files.isNotEmpty) {
      draft.clear();
      await draft.add(() => files);
    } else if (hasText) {
      draft
        ..clear()
        ..text = text;
    } else {
      onMessage?.call(
        tr('Paylaşılan içerik okunamadı.', 'Could not read what was shared.'),
      );
    }
  }

  Future<void> sendDraftTo(Peer peer) async {
    // Hazırlanmakta olan da gönderilmek isteniyor.
    if (draft.isReading) await draft.settled;
    if (draft.isNotEmpty) await _send(peer, draft.take());
  }

  final Map<Transfer, SendReport> _reports = {};

  void _updateReports() {
    if (_reports.isEmpty) return;
    _reports
      ..forEach((_, report) => report.update())
      ..removeWhere((transfer, _) => transfer.isFinished);
  }

  Future<void> _send(
    Peer peer,
    ({List<LocalFile> files, String? text}) what, [
    SendReport? report,
  ]) async {
    devices.countSend(peer);
    unawaited(devices.save());
    unawaited(_publishTargets());
    final note = what.text;
    try {
      if (note != null) checkTextSize(note);
      if (what.files.isEmpty && note != null) {
        await node.sendText(peer, note);
        onMessage?.call(
          tr(
            'Metin ${peer.name} cihazına gönderildi',
            'Text sent to ${peer.name}',
          ),
        );
        return;
      }
      final (:files, :release) = await _hold(what.files);
      late final Transfer transfer;
      transfer = node.sendFiles(
        peer,
        files,
        note: note,
        onClosed: () {
          release();
          // Gitmeyen görsel kaybolmasın; metni aktarımın satırından alınır.
          if (transfer.status == TransferStatus.done) {
            unawaited(PastedFiles.discard(files));
          }
        },
      );
      if (report != null) {
        _reports[transfer] = report;
        report.follow(transfer);
      }
    } on LftException catch (error) {
      onMessage?.call(error.message);
      report?.fail(error.message);
      // Yazılan ya da seçilen kaybolmasın.
      if (report == null) draft.restore(what);
    }
  }

  /// Seçildikten sonra değişmiş olabilen dosyaların son hali, iş bitene dek
  /// okunabilir kalacak biçimde.
  static Future<({List<LocalFile> files, void Function() release})> _hold(
    List<LocalFile> files,
  ) async {
    try {
      return await Native.hold(
        await Future.wait([for (final file in files) file.refreshed()]),
      );
    } on FileSystemException catch (error) {
      throw LftException(LocalFile.describe(error));
    }
  }

  /// Seçilenleri LFT'si olmayan cihazlar için tarayıcı linkine çevirir.
  Future<void> shareDraftAsLink() async {
    if (draft.isEmpty) return;
    final taken = draft.take();
    try {
      final (:files, :release) = await _hold(taken.files);
      await node.openLink(
        files: files,
        text: taken.text,
        onClosed: () {
          release();
          unawaited(PastedFiles.discard(files));
        },
      );
    } on LftException catch (error) {
      onMessage?.call(error.message);
      draft.restore(taken);
    }
  }

  /// LFT'si olmayan bir cihazdan dosya almak için link açar.
  Future<void> openReceiveLink() => node.openLink();

  /// Linkin tam adresi; ağ yoksa null.
  String? get linkUrl => switch (node.discovery.localAddresses.firstOrNull) {
    final address? => node.link?.urlFor(address),
    null => null,
  };

  // ------------------------------------------------------------------ ayarlar

  bool acceptAll = false;
  bool askFolder = false;
  bool background = false;

  /// İlk açılıştaki tanıtım görüldü.
  bool introSeen = false;

  /// Windows: bilgisayarla açılma ve sağ tık menüsü. Gerçek hali kayıt
  /// defterinde durur.
  ({bool autostart, bool menu}) shell = (autostart: false, menu: false);

  Future<void> finishIntro() async {
    introSeen = true;
    notifyListeners();
    await _settings.setBool(_kIntroSeen, true);
  }

  Future<void> setAcceptAll(bool on) async {
    acceptAll = on;
    notifyListeners();
    await _settings.setBool(_kAcceptAll, on);
  }

  Future<void> setAskFolder(bool on) async {
    askFolder = on;
    notifyListeners();
    await _settings.setBool(_kAskFolder, on);
  }

  Future<void> setEncryptFiles(bool on) async {
    node.encryptFiles = on;
    notifyListeners();
    await _settings.setBool(_kEncrypt, on);
  }

  Future<void> setBackground(bool on) async {
    background = on;
    notifyListeners();
    await _settings.setBool(_kBackground, on);
    await Native.setBackground(on, ask: on);
    // Gizli açılan ama simgesi olmayan bir pencereye ulaşılamaz.
    if (!on && shell.autostart) await setAutostart(false);
  }

  Future<void> refreshShell() async {
    shell = await Native.shellOptions();
    notifyListeners();
  }

  Future<void> setAutostart(bool on) async {
    await Native.setAutostart(on);
    await refreshShell();
  }

  Future<void> setShellMenu(bool on) async {
    await Native.setShellMenu(on, quick: quickTargets.firstOrNull);
    await refreshShell();
  }

  Future<void> checkFirewall() async {
    final blocked = !await Native.firewallAllows();
    if (blocked == firewallBlocked) return;
    firewallBlocked = blocked;
    notifyListeners();
  }

  Future<void> allowThroughFirewall() async {
    if (!await Native.allowThroughFirewall()) return;
    for (var i = 0; i < 20 && firewallBlocked; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await checkFirewall();
    }
    if (firewallBlocked) {
      onMessage?.call(tr('İzin eklenemedi.', 'Could not add the permission.'));
    } else {
      unawaited(node.discovery.announce());
    }
  }

  Future<void> rename(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == node.name) return;
    node.name = trimmed;
    notifyListeners();
    unawaited(node.discovery.announce());
    await _settings.setString(_kName, trimmed);
  }

  Future<void> chooseFolder() async {
    final folder = await FilePicker.pickDirectory(windowsOptions: _modal);
    if (folder == null || !folder.isScheme('file')) return;
    node.saveDirectory = folder.toFilePath();
    notifyListeners();
    await _settings.setString(_kFolder, node.saveDirectory);
  }

  Future<void> openFolder() async {
    try {
      await Directory(node.saveDirectory).create(recursive: true);
      await Native.reveal(node.saveDirectory);
    } on FileSystemException {
      onMessage?.call(
        tr(
          'Klasör açılamadı. Diski takılı mı?',
          'Could not open the folder. Is its drive connected?',
        ),
      );
    }
  }

  Future<void> addByAddress(String address) async {
    await node.addByAddress(address);
    await _settings.setStringList(
      _kManual,
      node.discovery.manualAddresses.toList(),
    );
  }
}
