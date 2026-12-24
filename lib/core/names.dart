import 'dart:convert';
import 'dart:io';

/// Klasörden gelen dosyanın yolu olmadan adı.
String shortName(String name) => name.substring(name.lastIndexOf('/') + 1);

/// Görünmeyen yön işaretleri. "fatura[U+202E]fdp.exe" ekranda "faturaexe.pdf"
/// diye görünür.
final directionMarks = RegExp(
  '[\u200b\u200e\u200f\u202a-\u202e\u2066-\u2069\ufeff]',
);

final _illegal = RegExp(r'[<>:"|?*\x00-\x1f\x7f]');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])(\..*)?$',
  caseSensitive: false,
);

/// Karşıdan gelen dosya adını, kayıt klasörünün dışına çıkamayan ve her iki
/// işletim sisteminde de geçerli olan göreli bir yola çevirir.
String safeRelativePath(String raw) {
  final parts = raw
      .split(RegExp(r'[\\/]+'))
      .map(_safeSegment)
      .where((s) => s.isNotEmpty)
      .toList();
  return parts.isEmpty ? 'dosya' : parts.join('/');
}

String _safeSegment(String raw) {
  // Sondaki nokta ve boşlukları Windows sessizce atar; "." ve ".." da burada
  // boş kalıp elenir.
  String trimEnd(String s) => s.replaceFirst(RegExp(r'[. ]+$'), '');

  var name = trimEnd(
    raw.replaceAll(directionMarks, '').replaceAll(_illegal, '_').trim(),
  );
  if (name.isEmpty) return '';
  if (_reserved.hasMatch(name)) name = '_$name';

  // Dosya sistemleri ad başına 255 bayt tanır; " (12)" ve ".lftpart" için pay
  // bırakıyoruz.
  const limit = 200;
  if (utf8.encode(name).length <= limit) return name;
  final (stem, extension) = _splitExtension(name);
  final keptExtension = utf8.encode(extension).length > 20 ? '' : extension;
  final buffer = StringBuffer();
  var used = utf8.encode(keptExtension).length;
  for (final rune in stem.runes) {
    final char = String.fromCharCode(rune);
    used += utf8.encode(char).length;
    if (used > limit) break;
    buffer.write(char);
  }
  return trimEnd('$buffer$keptExtension');
}

(String, String) _splitExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? (name, '') : (name.substring(0, dot), name.substring(dot));
}

/// [folder] içinde boş olan ilk yol: gerekirse "ad (1).uzantı". Uzantı
/// klasörlerde aranmaz. [claim], adı o anda başkası kullanacaksa false döner.
Future<String> freePath(
  String folder,
  String name, {
  bool isFolder = false,
  bool Function(String path)? claim,
}) async {
  final (stem, extension) = isFolder ? (name, '') : _splitExtension(name);
  final start = '$folder${Platform.pathSeparator}';
  var candidate = '$start$name';
  for (
    var i = 1;
    await FileSystemEntity.type(candidate) != FileSystemEntityType.notFound ||
        !(claim?.call(candidate) ?? true);
    i++
  ) {
    candidate = '$start$stem ($i)$extension';
  }
  return candidate;
}
