import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lft/app_controller.dart';
import 'package:lft/core/identity.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';
import 'package:lft/known_devices.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ortak pano ve hızlı hedef, gerçek ağ üzerinde iki tam uygulamayla.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Test ortamı ağı kapatır; burada gerçek soketler gerekiyor.
  HttpOverrides.global = null;

  const channel = MethodChannel('lft/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temp;
  late AppController pc, phone;

  /// Panoya yazılanlar.
  final written = <String>[];
  void Function(String text)? onWrite;

  Future<AppController> app(String name, String platform) async {
    final node = LftNode(
      identity: Identity.create(),
      name: name,
      platform: platform,
      saveDirectory: (await Directory('${temp.path}/$name').create()).path,
      basePort: 55421,
      discoveryPort: 55420,
      findTimeout: const Duration(seconds: 2),
    );
    await node.start();
    return AppController(await SharedPreferences.getInstance(), node);
  }

  Future<void> until(bool Function() condition, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) fail('zaman aşımı: $what');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 600));

  KnownDevice deviceOf(AppController app, AppController other) =>
      app.listedDevices.singleWhere((d) => d.id == other.node.id);

  Future<void> pair() async {
    await pc.setSharesClipboard(deviceOf(pc, phone), true);
    phone.answerClipRequest(phone.clipboard.requests.single, accept: true);
    await until(() => pc.clipboard.refused.isEmpty, 'karşı taraf açtı');
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lft_clip');
    written.clear();
    onWrite = null;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'writeClip') return null;
      final text = (call.arguments as Map)['text'] as String;
      written.add(text);
      onWrite?.call(text);
      return true;
    });
    pc = await app('pc', 'windows');
    phone = await app('telefon', 'android');
    await until(
      () => pc.node.peers.length == 1 && phone.node.peers.length == 1,
      'keşif',
    );
  });

  tearDown(() async {
    await Future.wait([pc.node.stop(), phone.node.stop()]);
    await temp.delete(recursive: true);
  });

  test(
    'karşı taraf izin vermeden pano geçmez, verince bekleyen gider',
    () async {
      await pc.setSharesClipboard(deviceOf(pc, phone), true);
      expect(phone.clipboard.requests.single.name, 'pc');
      pc.clipboard.copied('adres');
      await settle();
      expect(written, isEmpty);
      expect(pc.clipboard.refused, {phone.node.id});

      phone.answerClipRequest(phone.clipboard.requests.single, accept: true);
      await until(() => written.isNotEmpty, 'pano ulaştı');
      expect(written, ['adres']);
      expect(pc.clipboard.refused, isEmpty);
      expect(phone.clipboard.requests, isEmpty);

      // Kapatınca bir daha geçmez.
      await phone.setSharesClipboard(deviceOf(phone, pc), false);
      pc.clipboard.copied('ikinci');
      await settle();
      expect(written, ['adres']);
    },
  );

  test('ikisi de arka plandayken pano yine ulaşır', () async {
    await pair();
    pc.foreground = false;
    phone.foreground = false;
    // Sessiz cihazlar bir süre sonra birbirinin listesinden düşer.
    pc.node.discovery.onBye(phone.node.id);
    phone.node.discovery.onBye(pc.node.id);
    pc.clipboard.copied('sessiz');
    await until(() => written.isNotEmpty, 'pano ulaştı');
    expect(written, ['sessiz']);

    phone.node.discovery.onBye(pc.node.id);
    expect(await phone.clipboard.sendNow('geri'), 'Pano gönderildi: pc');
    expect(written, ['sessiz', 'geri']);
  });

  test('aynı metin bir cihaza bir kez gider', () async {
    await pair();
    pc.clipboard.copied('bir');
    await until(() => written.length == 1, 'pano ulaştı');
    // Telefon listeden düşüp geri gelince, orada bu arada kopyalananı ezmesin.
    pc.node.discovery.onBye(phone.node.id);
    await pc.node.find(phone.node.id);
    await settle();
    expect(written, ['bir']);
  });

  test('art arda kopyalamada sonuncusu kalır', () async {
    await pair();
    for (var i = 0; i < 20; i++) {
      pc.clipboard.copied('metin $i');
    }
    await until(() => written.lastOrNull == 'metin 19', 'sonuncu ulaştı');
    await settle();
    expect(written.last, 'metin 19');
  });

  test('geleni geri yazan pano yöneticisi sonsuz döngü kurmaz', () async {
    await pair();
    onWrite = (text) {
      pc.clipboard.copied(text);
      phone.clipboard.copied(text);
    };
    pc.clipboard.copied('yankı');
    await settle();
    expect(written.length, lessThan(3));
  });

  test('elle göndermenin sonucu söylenir', () async {
    expect(await phone.clipboard.sendNow(' '), 'Panoda metin yok');
    expect(
      await phone.clipboard.sendNow('a'),
      'Ortak pano açık olan cihaz şu an görünmüyor',
    );
    await phone.setSharesClipboard(deviceOf(phone, pc), true);
    expect(await phone.clipboard.sendNow('a'), 'pc ortak panoyu henüz açmadı');
    expect(written, isEmpty);
  });

  test('komut satırındaki hedefe dosyalar tek aktarımda gider', () async {
    final id = phone.node.id;
    Future<String> file(String name) async {
      final file = File('${temp.path}/$name');
      await file.writeAsString(name);
      return file.path;
    }

    phone.node.inbox.autoAccept = (_) => true;
    // Windows her dosya için ayrı bir komut çalıştırır.
    pc.openArguments(['--to=$id', await file('a.txt')]);
    pc.openArguments(['--to=$id', await file('b.txt'), await file('c.txt')]);
    await until(
      () => pc.node.transfers.any((t) => t.isFinished),
      'aktarım bitti',
    );
    expect(pc.node.transfers.single.status, TransferStatus.done);
    expect(pc.node.transfers.single.files.map((f) => f.name), [
      'a.txt',
      'b.txt',
    ]);
    expect(pc.draft.files.single.name, 'c.txt', reason: 'hedefsiz olan bekler');
    expect(pc.quickTargets.single, (
      id: id,
      name: 'telefon',
      platform: 'android',
    ));
  });

  test('komut satırından istenen gönderimin sonucu dosyaya yazılır', () async {
    final id = phone.node.id;
    final file = File('${temp.path}/ç, ğ.txt');
    await file.writeAsString('içerik');
    Map<String, Object?> read(File report) =>
        jsonDecode(report.readAsStringSync()) as Map<String, Object?>;
    Future<Map<String, Object?>> send(String name, {String? to}) async {
      final report = File('${temp.path}/$name.json');
      pc.openArguments([
        '--to=${to ?? id}',
        file.path,
        '--report=${report.path}',
      ]);
      await until(
        () =>
            !{'searching', 'waiting', 'active'}.contains(read(report)['state']),
        name,
      );
      return read(report);
    }

    phone.node.inbox.autoAccept = (_) => true;
    expect(await send('ulaştı'), {
      'state': 'done',
      'device': 'telefon',
      'percent': 100,
    });

    phone.node.inbox.autoAccept = null;
    final answer = send('ret');
    await until(() => phone.node.pendingOffer != null, 'istek geldi');
    phone.node.decline(phone.node.pendingOffer!);
    expect((await answer)['state'], 'declined');

    expect(await send('yok', to: 'f' * 64), {
      'state': 'notfound',
      'device': 'Cihaz',
    });
    expect(pc.draft.isEmpty, isTrue, reason: 'sonucu isteyen program biliyor');

    // Var olan bir dosyanın üstüne yazılmaz.
    final other = File('${temp.path}/başka.json');
    await other.writeAsString('dokunma');
    pc.openArguments(['--to=$id', file.path, '--report=${other.path}']);
    await settle();
    expect(await other.readAsString(), 'dokunma');
  });

  test('sonucu istenen komut eksik ya da yanlışsa bunu söyler', () async {
    var count = 0;
    Future<String> error(List<String> arguments) async {
      final report = File('${temp.path}/hata${count++}.json');
      pc.openArguments(['--report=${report.path}', ...arguments]);
      String state() => report.existsSync() ? report.readAsStringSync() : '';
      await until(() => state().contains('failed'), 'sonuç yazıldı');
      return state();
    }

    final file = File('${temp.path}/var.txt');
    await file.writeAsString('x');
    await Directory('${temp.path}/boş').create();
    expect(await error([]), contains('Tek bir cihaz'));
    expect(
      await error(['--to=a', file.path, '--to=b', file.path]),
      contains('Tek bir cihaz'),
    );
    expect(
      await error(['--to=a', file.path, '--to=a', '${temp.path}/yok.txt']),
      contains('yok.txt'),
    );
    expect(await error(['--to=a', '${temp.path}/boş']), contains('dosya yok'));
  });

  test('vazgeçilen seçim, okunması bitince geri gelmez', () async {
    const late = LocalFile(path: 'geç', name: 'geç', size: 1);
    const next = LocalFile(path: 'yeni', name: 'yeni', size: 1);
    final reading = Completer<List<LocalFile>>();
    final first = pc.draft.add(() => reading.future);
    await settle();
    pc.draft.clear();
    await pc.draft.add(() => [next]);
    expect(pc.draft.files, [next], reason: 'yeni seçim eskisini beklemez');
    reading.complete([late]);
    await first;
    expect(pc.draft.files, [next]);
    expect(pc.draft.isReading, isFalse);

    // Gönderilen gider, okunmakta olan kalır.
    final slow = Completer<List<LocalFile>>();
    final adding = pc.draft.add(() => slow.future);
    expect(pc.draft.take().files, [next]);
    slow.complete([late]);
    await adding;
    expect(pc.draft.files, [late]);
  });

  test('Paylaş penceresinden gelen, seçilinin yerine geçer', () async {
    final file = File('${temp.path}/yeni.txt');
    await file.writeAsString('x');
    pc.draft.files.add(const LocalFile(path: 'eski', name: 'eski', size: 1));
    pc.openArguments(['--shared', file.path]);
    await until(
      () => pc.draft.files.any((f) => f.name == 'yeni.txt'),
      'dosya eklendi',
    );
    expect(pc.draft.files.single.name, 'yeni.txt');

    const text = '100% "iş" & güç\nhttps://ornek.com/?a=b+c 😀';
    pc.openArguments(['--shared', '--text=${Uri.encodeComponent(text)}']);
    expect(pc.draft.text, text);
    expect(pc.draft.files, isEmpty);
    pc.openArguments(['--text=100% olur']);
    expect(pc.draft.text, '100% olur', reason: 'kodlanmamış metin');
  });

  test('en sık gönderilen cihaz öne geçer', () async {
    // Kapalı bir porta bağlanmak Windows'ta iki saniye sürer; açık ama hemen
    // kapatan bir port aynı hatayı beklemeden verir.
    final closing = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(closing.close);
    closing.listen((socket) => socket.destroy());
    Peer peer(String id) => Peer(
      id: id,
      name: id,
      platform: 'android',
      address: '127.0.0.1',
      port: closing.port,
    );
    Future<void> send(String id) async {
      pc.draft.text = 'x';
      await pc.sendDraftTo(peer(id));
      pc.draft.clear();
    }

    expect(pc.quickTargets, isEmpty);
    for (final id in ['a', 'a', 'a', 'b', 'c', 'd']) {
      await send(id);
    }
    expect(pc.quickTargets.map((t) => t.id), ['a', 'd', 'c']);
    for (var i = 0; i < 4; i++) {
      await send('b');
    }
    expect(pc.quickTargets.first.id, 'b');
    // Kapatıp açınca sıralama durur.
    final again = AppController(await SharedPreferences.getInstance(), pc.node);
    expect(again.quickTargets, pc.quickTargets);
  });
}
