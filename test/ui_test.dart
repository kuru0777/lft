import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lft/app_controller.dart';
import 'package:lft/core/identity.dart';
import 'package:lft/core/language.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';
import 'package:lft/core/save_place.dart';
import 'package:lft/main.dart';
import 'package:lft/pasted_files.dart';
import 'package:lft/ui/format.dart';
import 'package:lft/ui/home_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const phone = Peer(
    id: 'p',
    name: 'Telefon',
    platform: 'android',
    address: '192.168.1.5',
    port: 53421,
  );

  final identity = Identity.create();

  Transfer offerFrom(Peer peer) => Transfer(
    id: 'istek',
    direction: TransferDirection.receive,
    peer: peer,
    files: const [FileMeta(id: '0', name: 'a.txt', size: 1)],
  );

  Future<AppController> pump(
    WidgetTester tester,
    Size size, {
    Map<String, Object> stored = const {},
    String platform = 'windows',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'introSeen': true, ...stored});
    final app = AppController(
      await SharedPreferences.getInstance(),
      LftNode(
        identity: identity,
        name: 'PC',
        platform: platform,
        saveDirectory: '.',
      ),
    );
    // Sürekli dönen süslemeler pumpAndSettle'ı bekletmesin.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    app.opened();
    await tester.pumpWidget(LftApp(app: app));
    return app;
  }

  testWidgets('gelen metinler sırayla gösterilir ve kapatılır', (tester) async {
    final app = await pump(tester, const Size(960, 680));
    app.node.onText!(phone, 'birinci');
    app.node.onText!(phone, 'ikinci');
    await tester.pump();
    expect(find.text('birinci'), findsOneWidget);

    await tester.tap(find.text('Kapat'));
    await tester.pump();
    expect(find.text('birinci'), findsNothing);
    expect(find.text('ikinci'), findsOneWidget);

    await tester.tap(find.text('Kapat'));
    await tester.pump();
    expect(find.text('Kapat'), findsNothing);
  });

  testWidgets('güvenlik duvarı uyarısı yalnızca engel varken görünür', (
    tester,
  ) async {
    var allowed = false;
    var asked = 0;
    const channel = MethodChannel('lft/native');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'allowThroughFirewall') {
        asked++;
        return allowed = true;
      }
      return call.method == 'firewallAllows' ? allowed : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final app = await pump(tester, const Size(960, 680));
    expect(find.text('İzin ver'), findsNothing);
    await app.checkFirewall();
    await tester.pump();
    await tester.tap(find.text('İzin ver'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(asked, 1);
    expect(find.text('İzin ver'), findsNothing);
  });

  testWidgets('gönderilemeyen metin kaybolmaz', (tester) async {
    final app = await pump(tester, const Size(400, 800));
    app.draft.files.add(const LocalFile(path: 'yok', name: 'a.txt', size: 1));
    app.draft.text = 'uzun uzun yazdığım not';
    await tester.pump();
    expect(find.textContaining('Metin ve 1 dosya'), findsOneWidget);
    app.draft.remove(app.draft.files.single);
    await tester.pump();

    // Testte ağ yok; gönderme başarısız olur.
    await app.sendDraftTo(phone);
    await tester.pump();
    expect(app.draft.text, 'uzun uzun yazdığım not');
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  /// Panoda [files], görsel ya da metin varmış gibi davranır.
  void mockClipboard(
    WidgetTester tester, {
    List<String>? files,
    List<int>? image,
    String? text,
  }) {
    final messenger = tester.binding.defaultBinaryMessenger;
    void mock(MethodChannel channel, Object? Function(MethodCall call) answer) {
      messenger.setMockMethodCallHandler(channel, (call) async => answer(call));
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    mock(const MethodChannel('lft/native'), (call) {
      switch (call.method) {
        case 'readClip':
          return {'files': ?files, 'image': image != null};
        case 'saveClipImage':
          File(call.arguments as String).writeAsBytesSync(image!);
          return true;
      }
      return null;
    });
    mock(
      SystemChannels.platform,
      (call) => call.method == 'Clipboard.getData' && text != null
          ? {'text': text}
          : null,
    );
    final temp = Directory.systemTemp.createTempSync('lft_pano');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // Önizlemesi çözülürken test bitti; Windows açık dosyayı silmez.
      }
    });
    mock(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) => temp.path,
    );
  }

  /// Yapıştırılan görsel gerçekten diske yazılır; testin saati onu beklemez.
  Future<void> letSave(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> pressPaste(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
    await letSave(tester);
  }

  // 1x1 saydam PNG
  final pixel = base64.decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
    '60e6kgAAAABJRU5ErkJggg==',
  );

  testWidgets('ana sayfada Ctrl+V panodakini ekler', (tester) async {
    final app = await pump(tester, const Size(960, 680));
    await tester.pumpAndSettle();
    await pressPaste(tester);
    expect(find.text('Panoda gönderilecek bir şey yok.'), findsOneWidget);

    mockClipboard(tester, text: 'birinci');
    await pressPaste(tester);
    await pressPaste(tester);
    expect(app.draft.text, 'birinci\nbirinci', reason: 'yazılan silinmez');

    mockClipboard(tester, image: pixel);
    await pressPaste(tester);
    final image = app.draft.files.single;
    expect(image.name, startsWith('Görsel '));
    expect(image.name, endsWith('.png'));
    expect(File(image.path).readAsBytesSync(), pixel);
    expect(app.draft.text, 'birinci\nbirinci');

    // Ayarlar açıkken arkadaki sayfaya yapışmasın.
    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    await pressPaste(tester);
    expect(app.draft.files, hasLength(1));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Metni çıkar'));
    await tester.pumpAndSettle();
    expect(app.draft.text, isNull);
    expect(app.draft.files, hasLength(1));
  });

  test('tarayıcının sayıdan ibaret adı okunur bir ada çevrilir', () {
    String named(String name) =>
        PastedFiles.named(LocalFile(path: 'x', name: name, size: 1)).name;
    expect(
      named('17987077503856871363666046056782.png'),
      startsWith('Görsel '),
    );
    expect(named('17987077503856871363666046056782.jpg'), endsWith('.jpg'));
    expect(named('20261231.png'), '20261231.png');
    expect(named('IMG_202612311430.jpg'), 'IMG_202612311430.jpg');
  });

  testWidgets('metin penceresine görsel de yapıştırılır', (tester) async {
    mockClipboard(tester, image: pixel);
    final app = await pump(tester, const Size(400, 800));
    await tester.tap(find.text('Metin'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'şuna bak');
    await pressPaste(tester);
    await tester.tap(find.text('Panodan yapıştır'));
    await letSave(tester);
    expect(find.byTooltip('Listeden çıkar'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Listeden çıkar').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();
    expect(app.draft.text, 'şuna bak');
    expect(app.draft.files, hasLength(1));
    expect(find.textContaining('Metin ve 1 dosya'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dosyayla gelen metin okunur ve kopyalanır', (tester) async {
    Transfer offer(String id) => Transfer(
      id: id,
      direction: TransferDirection.receive,
      peer: phone,
      files: const [FileMeta(id: '0', name: 'a.png', size: 5)],
      note: 'yanındaki not',
    );
    final app = await pump(tester, const Size(400, 800));
    app.node.debugOffer(offer('1'));
    await tester.pump();
    expect(find.text('yanındaki not'), findsOneWidget);
    expect(find.textContaining('Metin ve bir dosya'), findsOneWidget);
    await tester.tap(find.text('Kabul et'));
    await tester.pump();
    expect(app.texts, isEmpty, reason: 'istekte okundu');
    app.node.debugFinish();
    await tester.pumpAndSettle();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.ensureVisible(find.byTooltip('Metni kopyala'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Metni kopyala'));
    await tester.pump();
    expect(copied, 'yanındaki not');

    // Bildirimden ya da sorulmadan kabul edilince metin ayrıca gösterilir.
    app.node.debugOffer(offer('2'));
    app.node.accept(app.node.pendingOffer!);
    await tester.pump();
    expect(app.texts.single.text, 'yanındaki not');
    app.node.debugFinish();
    await tester.pumpAndSettle();
    expect(app.texts, hasLength(1));
  });

  testWidgets('ana sayfadaki düğmeler çalışır', (tester) async {
    final app = await pump(tester, const Size(960, 680));
    app.node.discovery.onPeer(phone);
    await tester.pump();

    // Bir şey seçmeden cihaza dokununca ne gönderileceği sorulur.
    await tester.tap(find.text('Telefon'));
    await tester.pumpAndSettle();
    expect(find.text('Telefon cihazına ne gönderelim?'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Salon PC');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Salon PC'), findsOneWidget, reason: 'çıkınca kaydedilir');

    // Okunamayan dosya seçilenlerde kalır.
    app.draft.files.add(const LocalFile(path: 'yok', name: 'a.txt', size: 1));
    await tester.runAsync(() => app.sendDraftTo(phone));
    await tester.pumpAndSettle();
    expect(app.node.transfers, isEmpty);
    expect(app.draft.files.single.name, 'a.txt');
    expect(find.text('Dosya okunamadı: yok'), findsOneWidget);
    app.draft.clear();

    app.draft.files.add(
      LocalFile(path: 'x', name: 'a.txt', size: 1, reader: Stream.empty),
    );
    await tester.tap(find.text('Telefon'));
    await tester.pump();
    expect(app.draft.files, isEmpty);
    expect(app.node.transfers.single.files.single.name, 'a.txt');
    // Testte ağ yok; gönderme hatayla biter ve kullanıcıya söylenir.
    await tester.pump(const Duration(seconds: 1));
    expect(app.node.transfers.single.status, TransferStatus.failed);
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('otomatik kabul cihaz cihaz ve herkes için ayarlanır', (
    tester,
  ) async {
    const other = Peer(
      id: 'q',
      name: 'Tablet',
      platform: 'android',
      address: '192.168.1.6',
      port: 53421,
    );
    final app = await pump(tester, const Size(400, 1400));
    app.node.discovery
      ..onPeer(phone)
      ..onPeer(other);
    await tester.pump();
    bool accepts(Peer peer) => app.node.inbox.autoAccept!(peer);
    expect(accepts(phone), isFalse);

    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Telefon').first);
    await tester.pumpAndSettle();
    expect(accepts(phone), isTrue);
    expect(accepts(other), isFalse);

    await tester.tap(find.text('Herkesten'));
    await tester.pumpAndSettle();
    expect(accepts(other), isTrue);
    await tester.tap(find.text('Herkesten'));
    await tester.pumpAndSettle();
    expect(accepts(other), isFalse);
    expect(accepts(phone), isTrue, reason: 'cihaz seçimi korunmalı');

    // Uygulama yeniden açılınca seçim durur.
    final prefs = await SharedPreferences.getInstance();
    final again = AppController(prefs, app.node);
    expect(again.autoAccepts('p'), isTrue);
    expect(again.autoAccepts('q'), isFalse);
    expect(app.node.discovery.knownAddresses, contains('192.168.1.5'));
  });

  testWidgets('istek penceresinden hep kabul et seçilebilir', (tester) async {
    final app = await pump(tester, const Size(360, 640));
    // Ayarlar açıkken gelen istek de görünmeli.
    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    app.node.debugOffer(offerFrom(phone));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bir dosya göndermek istiyor'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Bu cihazdan hep sormadan kabul et'));
    await tester.pump();
    await tester.tap(find.text('Kabul et'));
    await tester.pump();
    expect(app.autoAccepts('p'), isTrue);
    expect(app.node.transfers.single.status, TransferStatus.active);
    app.node.debugFinish();
    await tester.pumpAndSettle();
  });

  testWidgets('linkten gelen istek hep kabul edilemez', (tester) async {
    final app = await pump(tester, const Size(360, 640));
    await tester.scrollUntilVisible(
      find.text('Link ya da karekodla al'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    app.draft.text = 'metin';
    await tester.pumpAndSettle();
    expect(find.text('Link ya da karekodla al'), findsNothing);
    app.draft.clear();

    app.node.debugOffer(
      Transfer(
        id: 'istek',
        direction: TransferDirection.receive,
        viaLink: true,
        peer: phone,
        files: const [FileMeta(id: '0', name: 'a.txt', size: 1)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kabul et'), findsOneWidget);
    expect(find.textContaining('linkten'), findsOneWidget);
    expect(find.text('Bu cihazdan hep sormadan kabul et'), findsNothing);
    app.node.debugFinish();
    await tester.pumpAndSettle();
  });

  testWidgets('arka plandayken olanlar bildirimle duyurulur', (tester) async {
    final notices = <String>[];
    const channel = MethodChannel('lft/native');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'notify') {
        notices.add((call.arguments as Map)['title'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final app = await pump(tester, const Size(400, 800));
    app.foreground = false;
    app.node.debugOffer(offerFrom(phone));
    app.node.accept(app.node.pendingOffer!);
    app.node.debugFinish();
    expect(notices, [
      'Telefon dosya göndermek istiyor',
      'Telefon cihazından alındı',
    ]);
    await tester.pumpAndSettle();
  });

  test('aktarımın başlığı klasörü ya da dosyayı söyler', () {
    String title(List<String> names) => describeFiles([
      for (final name in names) FileMeta(id: name, name: name, size: 1),
    ]);
    expect(title(['tatil/plaj/a.jpg']), 'a.jpg');
    expect(title(['a.jpg', 'b.jpg']), '2 dosya: a.jpg');
    expect(
      title(['tatil/plaj/a.jpg', 'tatil/b.jpg']),
      '2 dosya: tatil klasörü',
    );
    expect(title(['tatil/a.jpg', 'b.jpg']), '2 dosya: a.jpg');
  });

  testWidgets('sistemin dili değişince arayüz de değişir', (tester) async {
    addTearDown(() => isTurkish = true);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pump(tester, const Size(400, 800));
    await tester.pumpAndSettle();
    expect(find.text('Ne gönderelim?'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
    await tester.pumpAndSettle();
    expect(find.text('What to send?'), findsOneWidget);
    expect(find.text('Nearby devices'), findsOneWidget);
    expect(find.text('Yakındaki cihazlar'), findsNothing);

    tester.platformDispatcher.localesTestValue = const [Locale('tr')];
    await tester.pumpAndSettle();
    expect(find.text('Ne gönderelim?'), findsOneWidget);
  });

  testWidgets('yanıtlanmadan çıkılan istek bildirimle hatırlatılır', (
    tester,
  ) async {
    final notices = <String>[];
    const channel = MethodChannel('lft/native');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'notify') {
        notices.add((call.arguments as Map)['title'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final app = await pump(tester, const Size(400, 800), platform: 'android');
    app.foreground = true;
    app.node.debugOffer(offerFrom(phone));
    notices.clear();

    app.foreground = false;
    expect(notices, ['Telefon dosya göndermek istiyor']);

    // Klasör seçen pencere de uygulamanın önüne geçer.
    app
      ..foreground = true
      ..askFolder = true;
    final chosen = Completer<SavePlace?>();
    app.choosePlace = () => chosen.future;
    final accepting = app.acceptOffer(app.node.pendingOffer!);
    app.foreground = false;
    expect(notices, hasLength(1));
    chosen.complete(null);
    await accepting;
    app.node.decline(app.node.pendingOffer!);
    await tester.pumpAndSettle();
  });

  testWidgets('ortak pano sorulur, açılınca ayarlarda görünür', (tester) async {
    const pc = Peer(
      id: 'pc',
      name: 'Masaüstü',
      platform: 'windows',
      address: '192.168.1.7',
      port: 53421,
    );
    final app = await pump(tester, const Size(360, 1600), platform: 'android');
    app.node.discovery.onPeer(pc);
    await tester.pump();
    expect(find.text('Panoyu gönder'), findsNothing);

    app.node.onClipRequest!(pc);
    app.node.onClipRequest!(pc);
    await tester.pumpAndSettle();
    expect(find.text('Ortak pano açmak istiyor'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Şimdi değil'));
    await tester.pumpAndSettle();
    expect(app.node.sharesClipboard!(pc), isFalse);
    app.node.onClipRequest!(pc);
    await tester.pumpAndSettle();
    expect(
      find.text('Ortak pano açmak istiyor'),
      findsNothing,
      reason: 'ısrar edilmemeli',
    );

    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    // İlki sormadan kabul, ikincisi ortak pano.
    await tester.tap(find.text('Masaüstü').last);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(app.node.sharesClipboard!(pc), isTrue);
    expect(app.autoAccepts('pc'), isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Panoyu gönder'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(AppController(prefs, app.node).clipboardDevices.single.id, 'pc');
  });

  testWidgets('bulunamayan hızlı hedefin dosyaları ana sayfada kalır', (
    tester,
  ) async {
    final app = await pump(tester, const Size(400, 800));
    app.node.discovery.onPeer(phone);
    app.node.discovery.onBye(phone.id);
    final done = app.sendDirect(
      phone.id,
      files: const [LocalFile(path: 'yok', name: 'a.txt', size: 1)],
    );
    await tester.pump();
    expect(find.text('Telefon aranıyor'), findsOneWidget);
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await done;
    await tester.pump();
    expect(app.draft.files.single.name, 'a.txt');
    expect(app.node.transfers, isEmpty);
    expect(find.text('Telefon bulunamadı. Orada LFT açık mı?'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('simgeden seçilen cihaza ne gönderileceği sorulur', (
    tester,
  ) async {
    final app = await pump(tester, const Size(400, 800));
    app.node.discovery.onPeer(phone);
    await tester.tap(find.byTooltip('Ayarlar'));
    await tester.pumpAndSettle();
    await app.pickFor(phone.id);
    await tester.pumpAndSettle();
    expect(find.text('Telefon cihazına ne gönderelim?'), findsOneWidget);
    expect(find.text('Ayarlar'), findsNothing);
  });

  testWidgets('klasör her zaman sorulunca seçilen yere kaydedilir', (
    tester,
  ) async {
    final app = await pump(tester, const Size(400, 800));
    await app.setAskFolder(true);
    var asked = 0;
    final places = <Completer<SavePlace?>>[];
    app.choosePlace = () {
      asked++;
      places.add(Completer());
      return places.last.future;
    };

    app.node.debugOffer(offerFrom(phone));
    await tester.pumpAndSettle();
    expect(find.text('Kabul et'), findsNothing);
    await tester.tap(find.text('Klasör seç'));
    await tester.tap(find.text('Klasör seç'));
    expect(asked, 1, reason: 'iki pencere açılmasın');

    // Vazgeçince istek bekler.
    places.last.complete(null);
    await tester.pump();
    expect(app.node.pendingOffer, isNotNull);

    await tester.tap(find.text('Klasör seç'));
    final place = _Place();
    places.last.complete(place);
    await tester.pump();
    expect(app.node.transfers.single.status, TransferStatus.active);
    app.node.debugFinish();
    expect(place.closed, isTrue);
    await tester.pumpAndSettle();

    // Klasör seçilirken gönderen vazgeçerse seçilen yer bırakılır.
    app.node.debugOffer(offerFrom(phone));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Klasör seç'));
    app.node.decline(app.node.pendingOffer!);
    final late = _Place();
    places.last.complete(late);
    await tester.pumpAndSettle();
    expect(late.closed, isTrue);
    expect(find.text('Telefon bu arada vazgeçti'), findsOneWidget);
  });

  testWidgets('istek açıkken klavye arkadaki sayfaya geçmez, Esc reddeder', (
    tester,
  ) async {
    final app = await pump(tester, const Size(960, 680));
    app.node.debugOffer(offerFrom(phone));
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(focused.findAncestorWidgetOfExactType<HomePage>(), isNull);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(app.node.transfers.single.status, TransferStatus.declined);
    expect(find.text('Reddet'), findsNothing);
  });

  testWidgets('tanıtım bir kez çıkar, yardımdan yeniden açılır', (
    tester,
  ) async {
    final app = await pump(
      tester,
      const Size(400, 800),
      stored: {'introSeen': false},
    );
    await tester.pumpAndSettle();
    expect(find.text('Cihazlar birbirini bulur'), findsOneWidget);
    await tester.tap(find.text('Devam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Başla'));
    await tester.pumpAndSettle();
    expect(find.text('Ne gönderelim?'), findsOneWidget);
    expect(app.introSeen, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(AppController(prefs, app.node).introSeen, isTrue);

    await tester.tap(find.byTooltip('Yardım'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diğer cihaz görünmüyor'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Misafir ağları'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Tanıtımı yeniden göster'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Tanıtımı yeniden göster'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Atla'));
    await tester.pumpAndSettle();
    expect(find.text('Yardım'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bir şey göndermek için açılınca tanıtım araya girmez', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = AppController(
      await SharedPreferences.getInstance(),
      LftNode(
        identity: identity,
        name: 'PC',
        platform: 'windows',
        saveDirectory: '.',
      ),
    );
    await tester.pumpWidget(LftApp(app: app));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.text('Ne gönderelim?'),
      findsNothing,
      reason: 'daha belli değil',
    );
    expect(find.text('Atla'), findsNothing);
    app.draft.text = 'paylaşılan';
    app.opened();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Metin hazır'), findsOneWidget);
    expect(find.text('Atla'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('yazılar $scale kat büyükken hiçbir sayfa taşmaz', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pump(tester, const Size(360, 640), platform: 'android');
      app.node.discovery.onPeer(phone);
      await tester.pumpAndSettle();
      for (final page in ['Ayarlar', 'Yardım']) {
        await tester.tap(find.byTooltip(page));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }
      app.node.debugOffer(offerFrom(phone));
      await tester.pumpAndSettle();
      expect(find.text('Kabul et').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      app.node.debugFinish();
      await tester.pumpAndSettle();
    });
  }

  test('bozuk kayıtlı cihaz listesi uygulamayı açılmaz yapmaz', () async {
    for (final broken in ['', '{', '{}', '[1, {"id": 3}]', jsonEncode('x')]) {
      SharedPreferences.setMockInitialValues({'devices': broken});
      final app = AppController(
        await SharedPreferences.getInstance(),
        LftNode(
          identity: identity,
          name: 'PC',
          platform: 'windows',
          saveDirectory: '.',
        ),
      );
      expect(app.listedDevices, isEmpty, reason: broken);
    }
  });

  for (final size in const [Size(360, 640), Size(960, 680)]) {
    testWidgets('$size ekranda uzun adlar taşmaz', (tester) async {
      final app = await pump(tester, size);
      final long = '${'çok uzun bir dosya adı ' * 8}.pdf';
      app.draft.files.add(LocalFile(path: 'x', name: long, size: 123456789));
      app.node.transfers.addAll([
        for (final status in TransferStatus.values)
          Transfer(
            id: status.name,
            direction: TransferDirection.receive,
            peer: phone,
            files: [FileMeta(id: '0', name: long, size: 5000000)],
          )..status = status,
      ]);
      app.draft.clear();
      app.draft.files.add(LocalFile(path: 'x', name: long, size: 123456789));
      app.node.onChanged!();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Kabul etmedin'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

class _Place implements SavePlace {
  bool closed = false;

  @override
  void close() => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
