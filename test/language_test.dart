import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/language.dart';
import 'package:lft/core/link_page.dart';
import 'package:lft/core/models.dart';
import 'package:lft/ui/format.dart';

void main() {
  tearDown(() => isTurkish = true);

  test('tercih sırasındaki bildiğimiz ilk dil seçilir', () {
    expect(prefersTurkish(['tr-TR', 'en-US']), isTrue);
    expect(prefersTurkish(['de', 'tr', 'en']), isTrue);
    expect(prefersTurkish(['tr;q=0.9']), isTrue);
    expect(prefersTurkish(['en_US', 'tr']), isFalse);
    expect(prefersTurkish(['de-DE']), isFalse);
    expect(prefersTurkish([]), isFalse);
  });

  test('sayılar dile göre yazılır', () {
    String all() => [
      formatBytes(1536),
      formatPercent(.625),
      countFiles(1),
      countFiles(3),
      formatDuration(const Duration(seconds: 65)),
      describeFiles(const [
        FileMeta(id: '0', name: 'a/b.txt', size: 1),
        FileMeta(id: '1', name: 'a/c.txt', size: 1),
      ]),
    ].join(' | ');
    expect(
      all(),
      '1,5\u00a0KB | %62 | 1 dosya | 3 dosya | 1 dk 5 sn | 2 dosya: a klasörü',
    );
    isTurkish = false;
    expect(
      all(),
      '1.5\u00a0KB | 62% | 1 file | 3 files | 1 min 5 s | 2 files: a folder',
    );
  });

  test('link sayfası ziyaretçinin dilinde açılır', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      writeSharePage(
        request,
        code: 'kod',
        deviceName: 'PC',
        files: [const LocalFile(path: 'a', name: 'a.txt', size: 1536)],
        text: 'selam',
      );
      request.response.close();
    });
    Future<String> page(String? languages) async {
      final client = HttpClient();
      addTearDown(client.close);
      final request = await client.get('127.0.0.1', server.port, '/kod');
      if (languages != null) {
        request.headers.set('accept-language', languages);
      }
      return utf8.decodeStream(await request.close());
    }

    final english = await page('en-US,en;q=0.9,tr;q=0.8');
    expect(english, contains('<html lang="en">'));
    expect(english, contains('Upload file'));
    expect(english, contains('1.5\u00a0KB'));
    expect(english, isNot(matches('[çğışİ]')));
    for (final turkish in [
      await page('tr-TR,tr;q=0.9,en;q=0.8'),
      await page(null),
    ]) {
      expect(turkish, contains('<html lang="tr">'));
      expect(turkish, contains('Dosya yükle'));
      expect(turkish, contains('1,5\u00a0KB'));
    }
  });
}
