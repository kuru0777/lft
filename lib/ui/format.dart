import 'dart:io';

import 'package:flutter/material.dart';

import '../core/language.dart';
import '../core/models.dart';
import '../core/names.dart';

export '../core/bytes.dart';

String formatDuration(Duration duration) {
  if (duration.inSeconds < 60) {
    return tr('${duration.inSeconds} sn', '${duration.inSeconds} s');
  }
  if (duration.inMinutes < 60) {
    return tr(
      '${duration.inMinutes} dk ${duration.inSeconds % 60} sn',
      '${duration.inMinutes} min ${duration.inSeconds % 60} s',
    );
  }
  return tr(
    '${duration.inHours} sa ${duration.inMinutes % 60} dk',
    '${duration.inHours} h ${duration.inMinutes % 60} min',
  );
}

/// Dosyaların kısaca neler olduğu. Uzun ad kısalınca sayı kaybolmasın diye
/// önde durur.
String describeFiles(List<FileMeta> files) {
  final first = files.first.name;
  if (files.length == 1) return shortName(first);
  final slash = first.indexOf('/');
  final wholeFolder =
      slash > 0 &&
      files.every((f) => f.name.startsWith(first.substring(0, slash + 1)));
  final folder = wholeFolder ? first.substring(0, slash) : '';
  final what = wholeFolder
      ? tr('$folder klasörü', '$folder folder')
      : shortName(first);
  return '${countFiles(files.length)}: $what';
}

/// Listede küçük hali gösterilebilecek görsel; değilse null. Çok büyükler
/// açılırken bekleteceği için simgeyle kalır.
File? previewOf(LocalFile file) {
  if (file.reader != null || file.size > 16 * 1024 * 1024) return null;
  final image = RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false);
  return image.hasMatch(file.name) ? File(file.path) : null;
}

IconData fileIcon(String name) {
  final dot = name.lastIndexOf('.');
  return switch (dot < 0 ? '' : name.substring(dot + 1).toLowerCase()) {
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'heic' ||
    'bmp' ||
    'svg' => Icons.image_rounded,
    'mp4' || 'mov' || 'mkv' || 'avi' || 'webm' || '3gp' => Icons.movie_rounded,
    'mp3' ||
    'm4a' ||
    'wav' ||
    'ogg' ||
    'flac' ||
    'opus' => Icons.music_note_rounded,
    'pdf' => Icons.picture_as_pdf_rounded,
    'zip' || 'rar' || '7z' || 'gz' || 'tar' => Icons.folder_zip_rounded,
    'apk' => Icons.android_rounded,
    'ppt' || 'pptx' || 'odp' || 'key' => Icons.insert_chart_rounded,
    'doc' || 'docx' || 'txt' || 'md' || 'odt' => Icons.description_rounded,
    'xls' || 'xlsx' || 'ods' || 'csv' => Icons.table_chart_rounded,
    _ => Icons.insert_drive_file_rounded,
  };
}
