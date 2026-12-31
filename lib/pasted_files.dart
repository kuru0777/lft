import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'core/language.dart';
import 'core/models.dart';

/// Panodaki görsellerin diskte yeri yoktur; gönderilene dek geçici bir klasörde
/// durur.
abstract final class PastedFiles {
  static int _count = 0;

  static Future<Directory> _folder() async => Directory(
    '${(await getTemporaryDirectory()).path}'
    '${Platform.pathSeparator}LFT-pano',
  );

  /// [write], içeriği verilen yola yazar. Dosya, yapıştırıldığı saatle
  /// adlandırılır.
  static Future<LocalFile> save(
    Future<void> Function(String path) write, {
    String extension = 'png',
  }) async {
    final folder = await (await _folder()).create(recursive: true);
    final now = DateTime.now();
    final file = File(
      '${folder.path}${Platform.pathSeparator}'
      '${now.microsecondsSinceEpoch}-${_count++}.$extension',
    );
    await write(file.path);
    return LocalFile(
      path: file.path,
      name: _imageName(now, extension),
      size: await file.length(),
    );
  }

  static String _imageName(DateTime now, String extension) {
    String two(int number) => '$number'.padLeft(2, '0');
    return '${tr('Görsel', 'Image')} '
        '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}.${two(now.minute)}.${two(now.second)}.$extension';
  }

  static final _onlyDigits = RegExp(r'^\d{12,}\.(png|jpe?g|webp|gif)$');

  /// Tarayıcılar kopyalanan görsele uzun bir sayı adı verir; yerine okunur bir
  /// ad koyar.
  static LocalFile named(LocalFile file) {
    final extension = _onlyDigits.firstMatch(file.name)?.group(1);
    return extension == null
        ? file
        : LocalFile(
            path: file.path,
            name: _imageName(DateTime.now(), extension),
            size: file.size,
            reader: file.reader,
          );
  }

  /// Gönderilenlerden bizim olanları siler; kullanıcının dosyalarına dokunmaz.
  static Future<void> discard(List<LocalFile> files) async {
    try {
      final folder = (await _folder()).path;
      for (final file in files) {
        if (File(file.path).parent.path == folder) {
          await File(file.path).delete();
        }
      }
    } on Object {
      // Kalanları sonraki açılış temizler.
    }
  }

  /// Önceki açılıştan kalanlar.
  static Future<void> removeLeftovers() async {
    try {
      final folder = await _folder();
      if (await folder.exists()) await folder.delete(recursive: true);
    } on Object {
      // Şart değil.
    }
  }
}
