import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/identity.dart';
import 'package:lft/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory folder;
  setUp(() async => folder = await Directory.systemTemp.createTemp('lft_ayar'));
  tearDown(() => folder.delete(recursive: true));

  Future<Identity> open() async =>
      Store.openIdentity(await SharedPreferences.getInstance(), folder);

  test('kimlik kapanıp açılınca aynı kalır', () async {
    SharedPreferences.setMockInitialValues({});
    final first = await open();
    expect((await open()).id, first.id);
  });

  test('eski sürümün ayarlardaki kimliği kendi dosyasına taşınır', () async {
    final old = Identity.create();
    SharedPreferences.setMockInitialValues({'identity': old.encode()});
    expect((await open()).id, old.id);
    final settings = await SharedPreferences.getInstance();
    expect(settings.getString('identity'), isNull);
    expect((await open()).id, old.id);
  });

  test('kimlik dosyası varsa ayarlardaki eskisi yine de silinir', () async {
    SharedPreferences.setMockInitialValues({});
    final id = (await open()).id;
    SharedPreferences.setMockInitialValues({
      'identity': Identity.create().encode(),
    });
    expect((await open()).id, id);
    final settings = await SharedPreferences.getInstance();
    expect(settings.containsKey('identity'), isFalse);
  });

  test('bir an kilitli olan ayarlar silinmez, bozuk olanlar ayrılır', () async {
    SharedPreferences.setMockInitialValues({'name': 'PC'});
    final file = File('${folder.path}/shared_preferences.json');
    await file.writeAsString('{}');
    var tries = 0;
    await Store.openSettings(
      folder: folder,
      open: () async => ++tries < 3
          ? throw const FileSystemException('kilitli', '', OSError('', 32))
          : SharedPreferences.getInstance(),
    );
    expect(tries, 3);
    expect(file.existsSync(), isTrue);

    tries = 0;
    final settings = await Store.openSettings(
      folder: folder,
      open: () async => ++tries == 1
          ? throw const FormatException()
          : SharedPreferences.getInstance(),
    );
    expect(settings.getString('name'), 'PC');
    expect(file.existsSync(), isFalse);
    expect(File('${file.path}.bozuk').existsSync(), isTrue);
  });

  test('bozuk kimlik dosyası yerine yenisi yazılır', () async {
    SharedPreferences.setMockInitialValues({});
    await File('${folder.path}/identity').writeAsString('yarım');
    final fresh = await open();
    expect((await open()).id, fresh.id);
  });
}
