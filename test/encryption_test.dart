import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/models.dart';

import 'support/duo.dart';

/// Hangi iki tarafın dosyaları nasıl şifrelediği.
void main() {
  final duo = Duo(port: 54500);

  test('sığmayacak kadar çok dosyada ne yapılacağı söylenir', () async {
    final one = LocalFile(path: 'x', name: 'x' * 200, size: 1);
    final t = duo.alice.sendFiles(duo.peerOf(duo.bob), List.filled(40000, one));
    await until(() => t.isFinished);
    expect(t.error, contains('sıkıştır'));
    expect(duo.bob.transfers, isEmpty);
  });

  group('şifreleme ayarı', () {
    for (final (sends, receives, expected) in [
      (true, true, true),
      (true, false, true),
      (false, true, true),
      (false, false, false),
    ]) {
      test('gönderen $sends, alan $receives', () async {
        duo.alice.encryptFiles = sends;
        final bob = duo.bob..encryptFiles = receives;
        bob.inbox.autoAccept = (_) => true;
        final content = noise(300000);
        final pipes = <({int port, bool sealed})?>[];
        final t = duo.alice.sendFiles(duo.peerOf(bob), [
          LocalFile(
            path: '',
            name: 'a.bin',
            size: content.length,
            reader: () {
              pipes.add(bob.debugPipe);
              return Stream.value(content);
            },
          ),
          await duo.file('b.bin', content),
        ]);
        await until(() => t.isFinished && bob.transfers.first.isFinished);
        expect(t.status, TransferStatus.done, reason: t.error);
        expect(pipes.single?.sealed, expected);
        for (final name in duo.saved(bob)) {
          expect(File('${bob.saveDirectory}/$name').readAsBytesSync(), content);
        }
        await expectLater(
          Socket.connect(
            '127.0.0.1',
            pipes.single!.port,
            timeout: const Duration(milliseconds: 300),
          ),
          throwsA(isA<SocketException>()),
          reason: 'kapı kapanmalı',
        );
      }, skip: systemSeal == null);
    }

    for (final (sender, receiver) in [(systemSeal, null), (null, systemSeal)]) {
      test('şifreleyemeyen tarafla (${sender == null ? 'gönderen' : 'alan'}) '
          'TLS kullanılır', () async {
        await duo.stop();
        await duo.start(sender, receiver);
        final bob = duo.bob;
        bob.inbox.autoAccept = (_) => true;
        // Şifresiz gönderim yalnızca iki taraf da isterse olur.
        (sender == null ? duo.alice : bob).encryptFiles = false;
        ({int port, bool sealed})? pipe;
        final t = duo.alice.sendFiles(duo.peerOf(bob), [
          LocalFile(
            path: '',
            name: 'a.bin',
            size: 3,
            reader: () {
              pipe = bob.debugPipe;
              return Stream.value([1, 2, 3]);
            },
          ),
        ]);
        await until(() => t.isFinished && bob.transfers.first.isFinished);
        expect(t.status, TransferStatus.done, reason: t.error);
        // Gönderen anahtarı kullanamıyorsa açılan kapı boş kalır.
        expect(pipe, sender == null ? isNotNull : isNull);
        expect(File('${bob.saveDirectory}/a.bin').readAsBytesSync(), [1, 2, 3]);
      }, skip: systemSeal == null);
    }
  });
}
