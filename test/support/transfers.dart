import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';

import 'duo.dart';

/// Dosyaların bir düğümden ötekine gitmesi; hangi yoldan olursa olsun aynı
/// sonucu verir. İki yol ayrı dosyalarda, aynı anda sınanır.
void transferTests({required int port, required bool sealed}) {
  final duo = Duo(port: port, sealed: sealed);
  late LftNode alice, bob;
  setUp(() => (alice, bob) = (duo.alice, duo.bob));

  test('dosyalar bozulmadan, klasör yapısıyla gider', () async {
    final big = noise(5 * 1024 * 1024 + 13);
    final t = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('büyük dosya.bin', big),
      await duo.file('boş.txt', []),
      await duo.file('klasör/alt/not.txt', [1, 2, 3]),
    ]);
    await until(() => bob.pendingOffer != null, 'istek');
    expect(bob.pendingOffer!.files, hasLength(3));
    expect(duo.saved(bob), isEmpty, reason: 'kabul edilmeden yazılmamalı');

    final r = bob.pendingOffer!;
    bob.accept(r);
    await until(() => t.isFinished && r.isFinished, 'bitiş');
    expect(t.status, TransferStatus.done, reason: t.error);
    expect(r.status, TransferStatus.done, reason: r.error);
    expect(t.progress, 1);
    expect(duo.saved(bob), [
      'boş.txt',
      'büyük dosya.bin',
      'klasör/alt/not.txt',
    ]);
    expect(
      await File('${bob.saveDirectory}/büyük dosya.bin').readAsBytes(),
      big,
    );
  });

  test('aynı dosya ikinci kez gelince ilkini ezmez', () async {
    for (final content in [
      [1],
      [2],
    ]) {
      final t = alice.sendFiles(duo.peerOf(bob), [
        await duo.file('a.txt', content),
      ]);
      await until(() => bob.pendingOffer != null);
      bob.accept(bob.pendingOffer!);
      await until(() => t.isFinished && bob.transfers.first.isFinished);
    }
    expect(duo.saved(bob), ['a (1).txt', 'a.txt']);
    expect(File('${bob.saveDirectory}/a.txt').readAsBytesSync(), [1]);
  });

  test('reddedilen aktarım hiçbir şey yazmaz', () async {
    final t = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.txt', [1]),
    ]);
    await until(() => bob.pendingOffer != null);
    bob.decline(bob.pendingOffer!);
    await until(() => t.isFinished);
    expect(t.status, TransferStatus.declined);
    expect(duo.saved(bob), isEmpty);
  });

  test('gönderen beklerken vazgeçerse istek kapanır', () async {
    final t = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.txt', [1]),
    ]);
    await until(() => bob.pendingOffer != null);
    await alice.cancel(t);
    await until(() => bob.pendingOffer == null);
    expect(bob.transfers.single.status, TransferStatus.cancelled);
  });

  for (final side in ['gönderen', 'alan']) {
    test('$side ortada iptal edince yarım dosya kalmaz', () async {
      final t = alice.sendFiles(duo.peerOf(bob), [await duo.hugeFile()]);
      await until(() => bob.pendingOffer != null);
      final r = bob.pendingOffer!;
      bob.accept(r);
      await until(() => r.doneBytes > 0, 'ilk bayt');
      await (side == 'alan' ? bob.cancel(r) : alice.cancel(t));
      await until(() => t.isFinished && r.isFinished);
      expect(t.status, TransferStatus.cancelled, reason: t.error);
      expect(r.status, TransferStatus.cancelled, reason: r.error);
      await until(() => duo.saved(bob).isEmpty, 'temizlik');
    });
  }

  test('seçildikten sonra değişen dosya kesik gitmez', () async {
    bob.inbox.autoAccept = (_) => true;
    final first = await duo.file('a.txt', [1, 2, 3]);
    final changed = await duo.file('b.txt', [1, 2, 3]);
    await File(changed.path).writeAsBytes([1, 2, 3, 4]);
    final t = alice.sendFiles(duo.peerOf(bob), [first, changed]);
    await until(() => t.isFinished && bob.transfers.first.isFinished);
    expect(t.status, TransferStatus.failed);
    expect(t.error, 'Dosya okunamadı: b.txt');
    expect(bob.transfers.first.error, 'alice: Dosya okunamadı: b.txt');
    expect(duo.saved(bob), isNot(contains('b.txt')));
    expect((await changed.refreshed()).size, 4);
  });

  test('okunamayan dosya alıcıyı bekletmez', () async {
    bob.inbox.autoAccept = (_) => true;
    final gone = await duo.file('b.txt', [1]);
    await File(gone.path).delete();
    final watch = Stopwatch()..start();
    final t = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('a.txt', [1]),
      gone,
    ]);
    await until(() => t.isFinished && bob.transfers.first.isFinished);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect(bob.transfers.first.error, contains('b.txt'));

    final again = alice.sendFiles(duo.peerOf(bob), [
      await duo.file('c.txt', [1]),
    ]);
    await until(() => again.isFinished);
    expect(again.status, TransferStatus.done, reason: again.error);
  });

  test('alan kaydedemezse gönderen nedenini öğrenir', () async {
    // Kayıt klasörünün yerinde bir dosya duruyor.
    bob
      ..saveDirectory = (await duo.file('engel', [1])).path
      ..inbox.autoAccept = (_) => true;
    final t = alice.sendFiles(duo.peerOf(bob), [await duo.hugeFile()]);
    await until(() => t.isFinished && bob.transfers.first.isFinished);
    expect(t.status, TransferStatus.failed);
    expect(t.error, contains('Dosya kaydedilemedi'));
    expect(bob.transfers.first.error, startsWith('Dosya kaydedilemedi'));
    expect(t.doneBytes, lessThan(t.totalBytes));
  });

  test('susan gönderen sonsuza dek beklenmez', () async {
    bob.inbox.autoAccept = (_) => true;
    final silent = StreamController<List<int>>();
    addTearDown(silent.close);
    final t = alice.sendFiles(duo.peerOf(bob), [
      LocalFile(path: '', name: 'a.bin', size: 10, reader: () => silent.stream),
    ]);
    await until(() => bob.transfers.isNotEmpty);
    await until(() => bob.transfers.first.isFinished, 'takılan aktarım');
    expect(bob.transfers.first.error, 'Bağlantı koptu');
    expect(duo.saved(bob), isEmpty);
    await until(() => t.isFinished, 'gönderen');
  });
}
