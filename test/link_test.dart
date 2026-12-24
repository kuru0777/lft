import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';

import 'support/duo.dart';

/// Tarayıcıların açtığı link.
void main() {
  final duo = Duo(port: 54460);
  const raw = Duo.raw;
  late LftNode alice;
  setUp(() => alice = duo.alice);

  late Uri page;

  Future<void> open({List<LocalFile> files = const [], String? text}) async {
    await alice.openLink(files: files, text: text);
    page = Uri.parse(alice.link!.urlFor('127.0.0.1'));
  }

  test('sayfadaki dosya tarayıcıyla iner', () async {
    final content = noise(200000);
    await open(
      files: [
        await duo.file(
          '<b>tatil & "deniz"</b>.txt'.replaceAll(RegExp('[<>"/]'), '_'),
          content,
        ),
        await duo.file('ğüşiöç.bin', content),
      ],
    );
    final (status, html) = await raw('GET', page);
    expect(status, 200);
    expect(html, contains('ğüşiöç.bin'));
    expect(html, contains('tatil &amp; '));

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(page.replace(path: '${page.path}/1'));
    request.headers.set('user-agent', 'Mozilla/5.0 (iPhone; CPU iPhone OS)');
    final response = await request.close();
    expect(
      response.headers.value('content-disposition'),
      contains(Uri.encodeComponent('ğüşiöç.bin')),
    );
    final bytes = [await for (final chunk in response) ...chunk];
    expect(bytes, content);
    await until(() => alice.transfers.single.isFinished);
    expect(alice.transfers.single.status, TransferStatus.done);
    expect(alice.transfers.single.peer.name, 'iPhone');
  });

  test('metin sayfada zararsız biçimde görünür', () async {
    await open(text: '</textarea><script>alert(1)</script>');
    final (_, html) = await raw('GET', page);
    expect(html, isNot(contains('<script>alert')));
    expect(html, contains('alert(1)'));
  });

  test('kodu bilmeyen hiçbir şey göremez', () async {
    await open(
      files: [
        await duo.file('a.txt', [1]),
      ],
    );
    for (final path in ['/', '/aaaaaaaa', '/aaaaaaaa/0', '${page.path}/7']) {
      final (status, body) = await raw('GET', page.replace(path: path));
      expect(status, 404, reason: path);
      expect(body, isEmpty);

      // Tarayıcıya ne yapacağını söyleyen bir sayfa gider, o kadar.
      final client = HttpClient();
      final request = await client.getUrl(page.replace(path: path));
      request.headers.set('accept', 'text/html,*/*;q=0.8');
      final response = await request.close();
      final html = await response.transform(utf8.decoder).join();
      client.close();
      expect(response.statusCode, 404, reason: path);
      expect(html, contains('Link bulunamadı'));
      for (final secret in ['alice', 'a.txt', page.pathSegments.first]) {
        expect(html, isNot(contains(secret)));
      }
    }
    expect((await raw('POST', page)).$1, 405);
    expect(alice.transfers, isEmpty);
  });

  Uri at(String path, [Map<String, String>? query]) =>
      page.replace(path: '${page.path}/$path', queryParameters: query);

  Future<(int, String)> offer(String id, Map<String, int> files) => raw(
    'POST',
    at('offer'),
    headers: {'user-agent': 'Mozilla/5.0 (Linux; Android 16)'},
    body: utf8.encode(
      jsonEncode({
        'id': id,
        'files': [
          for (final (index, MapEntry(:key, :value)) in files.entries.indexed)
            {'id': '$index', 'name': key, 'size': value},
        ],
      }),
    ),
  );

  test('okunamayan dosyada tarayıcı nedenini görür', () async {
    final gone = await duo.file('silinen.txt', [1, 2, 3]);
    final empty = await duo.file('boşalan.txt', [1, 2, 3]);
    final blank = await duo.file('boş.txt', []);
    await open(files: [gone, empty, blank]);
    await File(gone.path).delete();
    await File(empty.path).writeAsBytes([]);
    for (final (index, name) in ['silinen.txt', 'boşalan.txt'].indexed) {
      final (status, html) = await raw('GET', at('$index'));
      expect(status, 500);
      expect(html, contains('Dosya okunamadı'));
      expect(html, contains(name));
      await until(() => alice.transfers.first.isFinished);
      expect(alice.transfers.first.status, TransferStatus.failed);
      expect(alice.transfers.first.error, 'Dosya okunamadı: $name');
    }
    final (status, body) = await raw('GET', at('2'));
    expect((status, body), (200, ''));
    await until(() => alice.transfers.first.isFinished);
    expect(alice.transfers.first.status, TransferStatus.done);
  });

  test('link kapanınca dosyaların bırakılması haber verilir', () async {
    var released = 0;
    await alice.openLink(text: 'a', onClosed: () => released++);
    expect(released, 0);
    await alice.openLink(text: 'b');
    expect(released, 1, reason: 'yeni link eskisinin yerine geçer');
    await alice.closeLink();
    expect(released, 1);
  });

  test('tarayıcıdan gelen dosya her zaman onayla kaydedilir', () async {
    alice.inbox.autoAccept = (_) => true;
    await open();
    expect((await raw('GET', page)).$2, contains('Dosya yükle'));
    final content = noise(300000);
    final id = 'a' * 32;
    final answer = offer(id, {'../ğü şı.bin': content.length, 'boş.txt': 0});
    await until(() => alice.pendingOffer != null);
    final transfer = alice.pendingOffer!;
    expect(transfer.peer.name, 'Android telefon');
    expect(transfer.viaLink, isTrue);

    Future<int> upload(String token, int index, List<int> bytes) async =>
        (await raw(
          'PUT',
          at('upload', {'offer': id, 'file': '$index'}),
          headers: {'x-lft-token': token},
          body: bytes,
        )).$1;
    expect(await upload('yanlış'.codeUnits.join(), 0, content), 403);
    expect((await offer('b' * 32, {'c.txt': 1})).$1, 409);

    alice.accept(transfer);
    final (status, body) = await answer;
    expect(status, 200);
    final token = (jsonDecode(body) as Map)['token'] as String;
    expect(duo.saved(alice), isEmpty);
    expect(await upload(token, 0, content), 200);
    expect(await upload(token, 0, content), 400, reason: 'ikinci kez olmaz');
    expect(await upload(token, 1, const []), 200);
    await until(() => transfer.isFinished);
    expect(transfer.status, TransferStatus.done);
    expect(duo.saved(alice), ['boş.txt', 'ğü şı.bin']);
    expect(
      await File('${alice.saveDirectory}/ğü şı.bin').readAsBytes(),
      content,
    );
  });

  test('tarayıcı isteği reddedilir, vazgeçilir, linkle kapanır', () async {
    await open();
    var answer = offer('a' * 32, {'a.txt': 1});
    await until(() => alice.pendingOffer != null);
    alice.decline(alice.pendingOffer!);
    expect((await answer).$1, 403);

    answer = offer('b' * 32, {'a.txt': 1});
    await until(() => alice.pendingOffer != null);
    await raw(
      'POST',
      at('cancel'),
      body: utf8.encode(jsonEncode({'id': 'b' * 32})),
    );
    expect((await answer).$1, 403);
    expect(alice.pendingOffer, isNull);
    expect(alice.transfers.first.status, TransferStatus.cancelled);

    for (final body in ['', '[]', '{"id":"x"}', '{"id":"${'c' * 32}"}']) {
      final (status, _) = await raw(
        'POST',
        at('offer'),
        body: utf8.encode(body),
      );
      expect(status, 400, reason: body);
    }
    final wrong = page.replace(path: '/aaaaaaaa/offer');
    expect((await raw('POST', wrong)).$1, 404);
    expect(alice.pendingOffer, isNull);

    final broken = expectLater(
      offer('d' * 32, {'a.txt': 1}),
      throwsA(isA<IOException>()),
    );
    await until(() => alice.pendingOffer != null);
    await alice.closeLink();
    expect(alice.pendingOffer, isNull);
    await broken;
  });

  test('kapanınca erişilmez, okumayan tarayıcı da bırakılır', () async {
    await open(files: [await duo.hugeFile()]);
    final socket = await Socket.connect('127.0.0.1', page.port);
    addTearDown(socket.destroy);
    socket.write(
      'GET ${page.path}/0 HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n',
    );
    // Hiç okumayınca aktarım tıkanır.
    final reading = socket.listen(null, onError: (_) {})..pause();
    await until(() => alice.transfers.any((t) => t.doneBytes > 0));
    await alice.closeLink();
    expect(alice.transfers.single.status, TransferStatus.cancelled);
    expect(alice.link, isNull);
    await expectLater(raw('GET', page), throwsA(isA<SocketException>()));
    await reading.cancel();
  });
}
