import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/names.dart';

void main() {
  test('kayıt klasörünün dışına çıkılamaz', () {
    expect(safeRelativePath('../../etc/passwd'), 'etc/passwd');
    expect(safeRelativePath(r'..\..\Windows\x.dll'), 'Windows/x.dll');
    expect(safeRelativePath('/kok/a.txt'), 'kok/a.txt');
    expect(safeRelativePath(r'C:\a.txt'), 'C_/a.txt');
    expect(safeRelativePath('.. /a.txt'), 'a.txt');
    expect(safeRelativePath('..'), 'dosya');
    expect(safeRelativePath(''), 'dosya');
  });

  test('Windows\'ta geçersiz adlar düzeltilir', () {
    expect(safeRelativePath('a:b?.txt'), 'a_b_.txt');
    expect(safeRelativePath('nul.txt'), '_nul.txt');
    expect(safeRelativePath('COM1'), '_COM1');
    expect(safeRelativePath('ad. . '), 'ad');
    expect(safeRelativePath('Çığ öğün ş.pdf'), 'Çığ öğün ş.pdf');
    expect(safeRelativePath('.gitignore'), '.gitignore');
  });

  test('uzun ad kısalır, uzantı kalır', () {
    final name = safeRelativePath('${'ğ' * 300}.jpeg');
    expect(utf8.encode(name).length, lessThanOrEqualTo(200));
    expect(name, endsWith('.jpeg'));
  });

  test('var olan dosyanın üstüne yazılmaz', () async {
    final dir = await Directory.systemTemp.createTemp('lft_names');
    addTearDown(() => dir.delete(recursive: true));
    final sep = Platform.pathSeparator;
    Future<String> next({bool isFolder = false}) async => (await freePath(
      dir.path,
      'a.tar.gz',
      isFolder: isFolder,
    )).split(sep).last;

    expect(await next(), 'a.tar.gz');
    await File('${dir.path}${sep}a.tar.gz').create();
    expect(await next(), 'a.tar (1).gz');
    expect(await next(isFolder: true), 'a.tar.gz (1)');
    await File('${dir.path}${sep}a.tar (1).gz').create();
    expect(await next(), 'a.tar (2).gz');

    final claimed = <String>{};
    Future<String> claim() => freePath(dir.path, 'b.txt', claim: claimed.add);
    expect(await claim(), endsWith('b.txt'));
    expect(await claim(), endsWith('b (1).txt'));
  });

  test('uzantıyı gizleyen yön işaretleri atılır', () {
    expect(safeRelativePath('fatura\u202efdp.exe'), 'faturafdp.exe');
    expect(safeRelativePath('\u200b\u200f'), 'dosya');
  });
}
