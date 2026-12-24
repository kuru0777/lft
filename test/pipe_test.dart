import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/pipe.dart';
import 'package:lft/core/save_place.dart';
import 'package:lft/core/seal.dart';

import 'support/duo.dart';

const _chunk = 256 * 1024;
final _token = Uint8List.fromList(List.generate(32, (i) => i));
final _key = noise(Seal.keyLength, seed: 1);

class _FullDisk implements SavePlace {
  static const _error = FileSystemException('Disk dolu');

  @override
  Future<SavingFile> create(String name) => throw _error;

  @override
  Future<String> save(String name, Uint8List data) => throw _error;

  @override
  void close() {}
}

void main() {
  late Directory temp;
  late String target;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lft_pipe');
    target = (await Directory('${temp.path}/hedef').create()).path;
  });
  tearDown(() => temp.delete(recursive: true));

  group('Windows şifrelemesi', () {
    List<int> hex(String text) => [
      for (var i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ];

    test('AES-256-GCM standardına uyar', () {
      // NIST'in 14. sınama örneği; telefondaki Java da aynı sonucu verir.
      final seal = WindowsSeal(Uint8List(32));
      addTearDown(seal.dispose);
      expect(
        seal.lock(Uint8List(16), 0),
        hex('cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919'),
      );
      expect(
        seal.lock(Uint8List(0), 0),
        hex('530f8afbc74536b9a963b4f1c4cb738b'),
      );
    });

    test('yalnızca kilitlendiği gibi açılır', () {
      final seal = WindowsSeal(_key), other = WindowsSeal(noise(32, seed: 2));
      final data = noise(100000);
      final locked = Uint8List.fromList(seal.lock(data, 5));
      expect(seal.unlock(locked, 5), data);
      expect(seal.unlock(locked, 6), isNull, reason: 'sırası değişmiş');
      expect(other.unlock(locked, 5), isNull, reason: 'anahtar başka');
      for (final at in [0, 50000, locked.length - 1]) {
        final broken = Uint8List.fromList(locked)..[at] ^= 1;
        expect(seal.unlock(broken, 5), isNull, reason: '$at. bayt değişmiş');
      }
      expect(seal.unlock(Uint8List.sublistView(locked, 0, 9), 5), isNull);
      other.dispose();
      seal
        ..dispose()
        ..dispose();
      expect(seal.unlock(locked, 5), isNull);
      expect(() => seal.lock(data, 7), throwsStateError);
    });
  }, skip: !Platform.isWindows);

  for (final sealed in [true, false]) {
    group(sealed ? 'şifreli' : 'şifresiz', () {
      Seal? seal() => sealed ? systemSeal!(_key) : null;

      Future<LocalFile> file(String name, Uint8List data, {int? size}) async {
        final file = File('${temp.path}/kaynak/$name');
        await file.create(recursive: true);
        await file.writeAsBytes(data);
        return LocalFile(
          path: file.path,
          name: name,
          size: size ?? data.length,
        );
      }

      Future<PipeReceiver> receiver(
        List<LocalFile> files, {
        SavePlace? place,
        List<String>? saved,
        void Function(int count)? onBytes,
      }) async {
        final receiver = await PipeReceiver.open(
          files: [
            for (final (index, file) in files.indexed)
              FileMeta(id: '$index', name: file.name, size: file.size),
          ],
          token: _token,
          seal: seal(),
          place: place ?? FolderPlace(target),
          onActivity: () {},
          onBytes: onBytes ?? (_) {},
          onSaved: (path) => saved?.add(path),
          describe: (error) => 'neden: $error',
        );
        addTearDown(receiver.close);
        return receiver;
      }

      Future<PipeSender> sender(
        List<LocalFile> files,
        int port, {
        Uint8List? token,
        void Function(int count)? onBytes,
      }) async {
        final sender = PipeSender(
          files: files,
          token: token ?? _token,
          seal: seal(),
          onBytes: onBytes ?? (_) {},
        );
        addTearDown(sender.close);
        expect(await sender.connect('127.0.0.1', port), isTrue);
        return sender;
      }

      /// Gönderenle alanın arasına girer: [change] geçen her parçayı görür;
      /// null dönerse bağlantı kopar.
      Future<int> middleman(
        int port,
        Uint8List? Function(Uint8List data, int offset) change,
      ) async {
        final door = await ServerSocket.bind('127.0.0.1', 0);
        addTearDown(door.close);
        door.listen((client) async {
          final server = await Socket.connect('127.0.0.1', port);
          client.done.ignore();
          server.done.ignore();
          server.listen(
            client.add,
            onDone: client.close,
            onError: (_) => client.destroy(),
          );
          var offset = 0;
          client.listen(
            (data) {
              final changed = change(data, offset);
              offset += data.length;
              if (changed != null) return server.add(changed);
              client.destroy();
              server.destroy();
            },
            onDone: server.destroy,
            onError: (_) => server.destroy(),
          );
        });
        return door.port;
      }

      test('parça sınırlarına denk gelen dosyalar bozulmaz', () async {
        final sizes = [
          0, 1, _chunk - 1, _chunk, _chunk + 1, 0, 0, 3 * _chunk, 5, //
          for (var i = 0; i < 300; i++) i * 37 % 9000,
          2 * _chunk - 7, 0, 0,
        ];
        final all = noise(4 * _chunk);
        final contents = {
          for (final (index, size) in sizes.indexed)
            'klasör ${index % 7}/$index.bin': Uint8List.sublistView(
              all,
              index,
              index + size,
            ),
        };
        final files = [
          for (final MapEntry(:key, :value) in contents.entries)
            await file(key, value),
        ];
        final total = files.fold(0, (sum, file) => sum + file.size);
        var sent = 0, received = 0;
        final saved = <String>[];
        final r = await receiver(
          files,
          saved: saved,
          onBytes: (count) => received += count,
        );
        final s = await sender(
          files,
          r.port,
          onBytes: (count) => sent += count,
        );
        await Future.wait([s.run(), r.done]);
        expect((sent, received), (total, total));
        expect(saved, hasLength(files.length));
        expect(filesIn(target), contents.keys.toList()..sort());
        for (final MapEntry(:key, :value) in contents.entries) {
          expect(File('$target/$key').readAsBytesSync(), value, reason: key);
        }
      });

      test('yalnızca boş dosyalar da gider', () async {
        final files = [
          for (var i = 0; i < 20; i++) await file('$i', Uint8List(0)),
        ];
        final r = await receiver(files);
        await Future.wait([(await sender(files, r.port)).run(), r.done]);
        expect(filesIn(target), hasLength(20));
      });

      test('aynı ada gelenler birbirini ezmez', () async {
        final a = await file('x/a.txt', Uint8List.fromList([1]));
        final names = ['a.txt', 'A.TXT', 'a.txt', 'b/a.txt'];
        final files = [
          for (final name in names)
            LocalFile(path: a.path, name: name, size: a.size),
        ];
        await File('$target/a (1).txt').writeAsString('eski');
        final r = await receiver(files);
        await Future.wait([(await sender(files, r.port)).run(), r.done]);
        expect(filesIn(target), hasLength(5));
        expect(File('$target/a (1).txt').readAsStringSync(), 'eski');
      });

      test('anahtar sözcüğü bilmeyen, bileni engellemez', () async {
        final files = [await file('a.bin', noise(3 * _chunk))];
        final r = await receiver(files);
        for (final junk in [noise(100), Uint8List(0)]) {
          final stranger = await Socket.connect('127.0.0.1', r.port);
          stranger.done.ignore();
          stranger.add(junk);
          if (junk.isNotEmpty) {
            expect(await stranger.isEmpty.catchError((_) => true), isTrue);
          }
          addTearDown(stranger.destroy);
        }
        await expectLater(
          (await sender(files, r.port, token: noise(32))).run(),
          throwsA(isA<SocketException>()),
        );
        expect(filesIn(target), isEmpty);
        await Future.wait([(await sender(files, r.port)).run(), r.done]);
        expect(filesIn(target), ['a.bin']);
      });

      test('yolda değişen veri kaydedilmez', () async {
        final files = [
          await file('a.bin', noise(5 * _chunk)),
          await file('b.bin', noise(5 * _chunk)),
        ];
        final r = await receiver(files);
        final port = await middleman(r.port, (data, offset) {
          const target = 7 * _chunk;
          if (offset <= target && target < offset + data.length) {
            data[target - offset] ^= 1;
          }
          return data;
        });
        final broken = throwsA(
          isA<LftException>().having(
            (e) => e.message,
            'neden',
            contains('bozuldu'),
          ),
        );
        await Future.wait([
          expectLater((await sender(files, port)).run(), broken),
          expectLater(r.done, broken),
        ]);
        expect(filesIn(target), ['a.bin'], reason: 'ilki sağlam gelmişti');
      }, skip: !sealed);

      test('kopan bağlantı iki tarafta da görülür', () async {
        final files = [await file('a.bin', noise(20 * _chunk))];
        final r = await receiver(files);
        final port = await middleman(
          r.port,
          (data, offset) => offset > 9 * _chunk ? null : data,
        );
        await Future.wait([
          expectLater(
            (await sender(files, port)).run(),
            throwsA(isA<SocketException>()),
          ),
          expectLater(r.done, throwsA(isA<SocketException>())),
        ]);
        expect(filesIn(target), isEmpty);
      });

      test('alan kaydedemezse gönderen nedenini öğrenir', () async {
        final files = [
          await file('a.bin', noise(9)),
          await file('b.bin', noise(60 * _chunk)),
        ];
        final r = await receiver(files, place: _FullDisk());
        await Future.wait([
          expectLater(
            (await sender(files, r.port)).run(),
            throwsA(
              isA<LftException>().having(
                (e) => e.message,
                'neden',
                allOf(startsWith('neden:'), contains('Disk dolu')),
              ),
            ),
          ),
          expectLater(r.done, throwsA(isA<FileSystemException>())),
        ]);
        expect(filesIn(target), isEmpty);
      });

      for (final size in [100, 2 * _chunk]) {
        test('okurken kısalan dosya ($size) gönderilmiş sayılmaz', () async {
          final files = [await file('a.bin', noise(size), size: size + 1)];
          final r = await receiver(files);
          await Future.wait([
            expectLater(
              (await sender(files, r.port)).run().whenComplete(r.close),
              throwsA(isA<FileSystemException>()),
            ),
            expectLater(r.done, throwsA(anything)),
          ]);
          await until(() => filesIn(target).isEmpty, 'temizlik');
        });
      }

      test('kaynak söylediğinden çok verirse aktarım başarısız olur', () async {
        final content = noise(_chunk + 10);
        for (final parts in [
          [content],
          // Boyuta tam ulaşan parçadan sonra bir de fazlası gelir.
          [content.sublist(0, _chunk), content.sublist(_chunk)],
        ]) {
          final files = [
            LocalFile(
              path: '',
              name: 'a',
              size: _chunk,
              reader: () => Stream.fromIterable(parts),
            ),
            await file('sonraki', noise(10)),
          ];
          final r = await receiver(files);
          await Future.wait([
            expectLater(
              (await sender(files, r.port)).run(),
              throwsA(isA<FileSystemException>()),
            ),
            expectLater(r.done, throwsA(anything)),
          ]);
        }
      });

      test('beklerken kapatılınca kimse bağlanamaz', () async {
        final files = [await file('a.bin', noise(10))];
        final r = await receiver(files);
        r.close();
        await expectLater(r.done, throwsA(isA<LftException>()));
        await expectLater(
          Socket.connect(
            '127.0.0.1',
            r.port,
            timeout: const Duration(milliseconds: 300),
          ),
          throwsA(isA<SocketException>()),
        );
      });
    }, skip: sealed && systemSeal == null);
  }

  group('klasöre kaydetme', () {
    Uint8List text(String text) => Uint8List.fromList(text.codeUnits);

    test('ikinci kez gelen klasör ilkine karışmaz', () async {
      for (var turn = 0; turn < 2; turn++) {
        final place = FolderPlace(target);
        await Future.wait([
          place.save('Tatil 1.5/a.txt', text('a$turn')),
          place.save('Tatil 1.5/alt/b.txt', text('b$turn')),
          place.save('tatil 1.5/c.txt', text('c$turn')),
        ]);
      }
      expect(filesIn(target), [
        'Tatil 1.5 (1)/a.txt',
        'Tatil 1.5 (1)/alt/b.txt',
        'Tatil 1.5 (1)/c.txt',
        'Tatil 1.5/a.txt',
        'Tatil 1.5/alt/b.txt',
        'Tatil 1.5/c.txt',
      ]);
      expect(File('$target/Tatil 1.5/a.txt').readAsStringSync(), 'a0');
    });

    test('gelirken aynı adla oluşan dosya ezilmez', () async {
      final file = await FolderPlace(target).create('ğ [1].txt');
      await file.write(text('gelen'));
      await File('$target/ğ [1].txt').writeAsString('burada');
      expect(await file.finish(), endsWith('ğ [1] (1).txt'));
      expect(File('$target/ğ [1].txt').readAsStringSync(), 'burada');
    });

    test('yarıda kapanmadan kalanlar silinir', () async {
      await File('$target/film.mkv.lftpart').writeAsString('yarım');
      await File('$target/film.mkv').writeAsString('tam');
      await FolderPlace.removeLeftovers(target);
      await FolderPlace.removeLeftovers('$target/yok');
      expect(filesIn(target), ['film.mkv']);
    });
  });
}
