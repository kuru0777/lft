import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/identity.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';
import 'package:lft/core/wire.dart';

import 'support/duo.dart';

/// Keşif, istekler, kimlik ve metin.
void main() {
  final duo = Duo(port: 54420);
  const raw = Duo.raw;
  late LftNode alice, bob;
  setUp(() => (alice, bob) = (duo.alice, duo.bob));

  test('cihazlar birbirini bulur, kapanan listeden düşer', () async {
    expect(alice.port, isNot(bob.port));
    await until(
      () =>
          alice.peers.any((p) => p.id == bob.id) &&
          bob.peers.any((p) => p.id == alice.id),
      'keşif',
    );
    await bob.stop();
    await until(() => alice.peers.isEmpty, 'veda');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(alice.peers, isEmpty, reason: 'geç gelen paket geri getirmemeli');

    await bob.start();
    await until(() => alice.peers.any((p) => p.id == bob.id), 'geri dönüş');
  });

  test('yanıt, selamın çıktığı porttan alınır', () async {
    // Güvenlik duvarı arkasındaki bir PC keşif portundan hiçbir şey duyamaz;
    // yalnızca kendi yolladığı pakete dönen yanıtı alır.
    final group = InternetAddress('239.255.53.42');
    final phone = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      54420,
      reuseAddress: true,
    );
    addTearDown(phone.close);
    for (final i in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      try {
        phone.joinMulticast(group, i);
      } on Object {
        // Bu arayüz multicast desteklemiyor.
      }
    }
    phone.listen((_) {
      for (var d = phone.receive(); d != null; d = phone.receive()) {
        final json = jsonDecode(utf8.decode(d.data)) as Map;
        if (json['id'] != alice.id || json['type'] != 'hello') continue;
        final reply = {
          'app': 'lft', 'type': 'reply', 'run': 'r', 'seq': 1, //
          'id': 'telefon', 'name': 'Telefon', 'platform': 'android', //
          'port': 53421,
        };
        phone.send(utf8.encode(jsonEncode(reply)), d.address, d.port);
      }
    });
    await until(() => alice.peers.any((p) => p.id == 'telefon'), 'yanıt');
  });

  test('meşgul cihaz ikinci isteği geri çevirir', () async {
    final first = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.txt', [1]),
    ]);
    await until(() => bob.pendingOffer != null);
    final second = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('b.txt', [2]),
    ]);
    await until(() => second.isFinished);
    expect(second.status, TransferStatus.failed);
    expect(second.error, contains('başka bir dosya'));
    expect(first.status, TransferStatus.waiting);
  });

  test('metin gider', () async {
    await alice.sendText(duo.peerOf(bob), 'merhaba dünya 👋');
    expect(duo.texts, ['alice: merhaba dünya 👋']);
  });

  test('pano yalnızca izin verilen cihazdan alınır', () async {
    final clips = <String>[], requests = <String>[];
    bob
      ..onClip = ((from, text, age) => clips.add('${from.name}: $text $age'))
      ..onClipRequest = (from) => requests.add(from.name);
    expect(await alice.sendClip(duo.peerOf(bob), 'gizli'), isFalse);
    expect(await alice.sendClip(duo.peerOf(bob), null), isFalse);
    expect(clips, isEmpty);
    expect(requests, ['alice']);

    bob.sharesClipboard = (peer) => peer.id == alice.id;
    expect(await alice.sendClip(duo.peerOf(bob), null), isTrue);
    expect(
      await alice.sendClip(
        duo.peerOf(bob),
        'çok\nsatır 👋',
        age: const Duration(seconds: 2),
      ),
      isTrue,
    );
    expect(clips, ['alice: çok\nsatır 👋 0:00:02.000000']);
    expect(duo.texts, isEmpty, reason: 'ekrana metin olarak düşmemeli');
  });

  Matcher fails(String text) => throwsA(
    isA<LftException>().having((e) => e.message, 'mesaj', contains(text)),
  );

  test('IP ile eklenir; olmayan adres anlaşılır hata verir', () async {
    expect((await bob.addByAddress('127.0.0.1')).id, alice.id);
    // İlk port başkasındaysa sonrakine de bakılır.
    expect((await alice.addByAddress('127.0.0.1')).id, bob.id);
    await bob.stop();
    await expectLater(
      alice.addByAddress('127.0.0.1'),
      fails('bu cihazın adresi'),
    );
    await alice.stop();
    await expectLater(alice.addByAddress('127.0.0.1'), fails('ulaşılamadı'));
  });

  test('metin dosyaların yanında tek istekle gider', () async {
    final sent = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.png', [1, 2]),
    ], note: 'merhaba\nğüş');
    await until(() => bob.pendingOffer != null);
    expect(bob.pendingOffer!.note, 'merhaba\nğüş');
    bob.accept(bob.pendingOffer!);
    await until(() => sent.isFinished);
    expect(sent.status, TransferStatus.done);
    expect(duo.saved(bob), ['a.png']);
    expect(duo.texts, isEmpty, reason: 'bir de ayrıca gelmez');

    expect(
      () => alice.sendFiles(
        duo.peerOf(bob),
        const [],
        note: 'ğ' * (maxTextBytes ~/ 2 + 1),
      ),
      fails('Dosya olarak gönder'),
    );
  });

  test(
    'metni dosyayla birlikte alamayan eski sürüme ayrıca yollanır',
    () async {
      final identity = Identity.create();
      final asked = <Map<Object?, Object?>>[];
      var takesText = true;
      final old = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        identity.securityContext,
      );
      addTearDown(() => old.close(force: true));
      old.listen((request) async {
        final body = await readAll(request);
        switch (request.uri.path) {
          case '/upload':
            await request.reply(200);
          case '/cancel':
            asked.add({'cancel': (parseJson(body)! as Map)['error']});
            await request.reply(200);
          case _:
            final offer = parseJson(body)! as Map<Object?, Object?>;
            asked.add(offer);
            offer.containsKey('files')
                ? await request.reply(200, {'token': 'x'})
                : await request.reply(takesText ? 200 : 409);
        }
      });
      final peer = Peer(
        id: identity.id,
        name: 'eski',
        platform: 'test',
        address: '127.0.0.1',
        port: old.port,
      );
      final files = [
        await duo.file('a.txt', [1]),
      ];
      var sent = alice.sendFiles(peer, files, note: 'selam');
      await until(() => sent.isFinished);
      expect(sent.status, TransferStatus.done);
      expect(asked.map((a) => a['text']), [null, 'selam']);

      asked.clear();
      takesText = false;
      sent = alice.sendFiles(peer, files, note: 'selam');
      await until(() => sent.isFinished);
      expect(sent.status, TransferStatus.failed);
      expect(asked.last['cancel'], sent.error, reason: 'boşuna beklemesin');
    },
  );

  test('çok uzun ya da alınmayan metin gitmez', () async {
    await expectLater(
      alice.sendText(duo.peerOf(bob), 'ğ' * (maxTextBytes ~/ 2 + 1)),
      fails('Dosya olarak gönder'),
    );
    bob.onText = (_, _) => false;
    await expectLater(
      alice.sendText(duo.peerOf(bob), 'x'),
      fails('gönderilemedi'),
    );
    expect(duo.texts, isEmpty);
  });

  test('karşıdan gelen cihaz bilgisine güvenilmez', () {
    Peer? read(Map<String, Object> changes) =>
        Peer.fromJson({...alice.info(), ...changes}, '10.0.0.1');
    expect(read({}), isNotNull);
    expect(read({'platform': 'x' * 33}), isNull);
    expect(read({'port': 0}), isNull);
    expect(read({'id': ''}), isNull);
    expect(read({'name': 'a\u202e\u200bb\nc'})!.name, 'ab c');
    expect(read({'name': ' \u200f '})!.name, '10.0.0.1');
    expect(read({'name': 'ş' * 100})!.name, hasLength(48));
  });

  Uri bobUri(String path, [Map<String, String>? query]) =>
      Uri.https('127.0.0.1:${bob.port}', path, query);

  test('izinsiz istekler reddedilir', () async {
    Future<int> put(String offer, String token, {bool header = true}) async {
      final (status, _) = await raw(
        'PUT',
        bobUri('/upload', {'offer': offer, 'file': '0'}),
        headers: {if (header) 'x-lft': '1', 'x-lft-token': token},
        body: [1],
      );
      return status;
    }

    expect(await put('x', 'y', header: false), 403);
    expect(await put('x', 'y'), 403);

    final t = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.txt', [1]),
    ]);
    await until(() => bob.pendingOffer != null);
    expect(await put(t.id, 'tahmin'), 403, reason: 'kabul edilmeden');
    expect(duo.saved(bob), isEmpty);
  });

  group('kimlik', () {
    test('saklanıp geri okununca aynı kalır', () {
      final identity = Identity.create();
      final restored = Identity.decode(identity.encode())!;
      expect(restored.id, identity.id);
      final signature = restored.sign([1, 2], recipient: 'x');
      bool valid(List<int> message, String to, Identity by) => Identity.verify(
        message,
        recipient: to,
        certificate: by.certificate,
        signature: signature,
      );
      expect(valid([1, 2], 'x', identity), isTrue);
      expect(valid([1, 3], 'x', identity), isFalse, reason: 'mesaj değişti');
      expect(valid([1, 2], 'y', identity), isFalse, reason: 'başkasına');
      expect(valid([1, 2], 'x', Identity.create()), isFalse);
      expect(Identity.decode(null), isNull);
      expect(Identity.decode('bozuk'), isNull);
    });

    test('başka cihazın numarasıyla istek gönderilemez', () async {
      // bob, alice'e güveniyor; mallory kendini alice diye tanıtıyor.
      bob.inbox.autoAccept = (peer) => peer.id == alice.id;
      final mallory = Identity.create();
      final offer = {
        'id': randomId(),
        'files': [
          {'id': '0', 'name': 'virüs.exe', 'size': 1},
        ],
      };
      Future<int> send(
        Identity signer, {
        required String claimedId,
        required Identity certificate,
        String? recipient,
      }) async {
        final body = utf8.encode(
          jsonEncode({
            ...offer,
            'from': {...alice.info(), 'id': claimedId},
          }),
        );
        final (status, _) = await raw(
          'POST',
          bobUri('/offer'),
          headers: {
            'x-lft': '1',
            'x-lft-certificate': base64.encode(certificate.certificate),
            'x-lft-signature': signer.sign(
              body,
              recipient: recipient ?? bob.id,
            ),
          },
          body: body,
        );
        return status;
      }

      final real = alice.identity;
      expect(
        await send(mallory, claimedId: alice.id, certificate: mallory),
        401,
        reason: 'numara sertifikayla uyuşmuyor',
      );
      expect(
        await send(mallory, claimedId: alice.id, certificate: real),
        401,
        reason: 'imza sertifikayla uyuşmuyor',
      );
      expect(
        await send(
          real,
          claimedId: alice.id,
          certificate: real,
          recipient: mallory.id,
        ),
        401,
        reason: 'başka cihaza yazılmış istek burada kullanılamaz',
      );
      expect(bob.transfers, isEmpty);
      expect(
        await send(real, claimedId: alice.id, certificate: real),
        200,
        reason: 'denetim gerçek cihazı geçirmeli',
      );
    });

    test('araya giren cihaza hiçbir şey gönderilmez', () async {
      // Adreste bob var ama biz başka bir cihazı arıyoruz.
      final wrong = duo.peerOf(bob, id: Identity.create().id);
      final t = alice.sendFiles(wrong, [
        await duo.file('gizli.txt', [1]),
      ]);
      await until(() => t.isFinished);
      expect(t.status, TransferStatus.failed);
      expect(t.error, contains('kimliği doğrulanamadı'));
      await expectLater(
        alice.sendText(wrong, 'gizli'),
        throwsA(isA<LftException>()),
      );
      expect(bob.transfers, isEmpty);
      expect(duo.texts, isEmpty);
    });

    test('eski sürümlü cihaz için ne yapılacağı söylenir', () async {
      final old = Peer.fromJson({...bob.info()..remove('v')}, '127.0.0.1')!;
      await expectLater(
        alice.sendText(old, 'x'),
        throwsA(
          isA<LftException>().having(
            (e) => e.message,
            'mesaj',
            contains('yeni sürümü kur'),
          ),
        ),
      );
    });
  });

  group('otomatik kabul', () {
    test('yalnızca seçilen cihazdan sormadan alır', () async {
      bob.inbox.autoAccept = (peer) => peer.id == alice.id;
      final t = alice.sendFiles(duo.peerOf(bob), [
        await duo.file('a.txt', [1]),
      ]);
      await until(() => t.isFinished && bob.transfers.first.isFinished);
      expect(t.status, TransferStatus.done, reason: t.error);
      expect(duo.saved(bob), ['a.txt']);

      bob.inbox.autoAccept = (peer) => false;
      alice.sendFiles(duo.peerOf(bob), [
        await duo.file('b.txt', [1]),
      ]);
      await until(() => bob.pendingOffer != null);
      expect(duo.saved(bob), ['a.txt']);
    });
  });

  test('sessiz cihaz seslenmez ama bilinen adresten bulunur', () async {
    alice.discovery.quiet = true;
    await until(
      () => bob.peers.any((p) => p.id == alice.id),
      'yanıtla bulunma',
    );
    alice.discovery.quiet = false;
    await until(() => alice.peers.any((p) => p.id == bob.id), 'geri dönüş');
  });
}
