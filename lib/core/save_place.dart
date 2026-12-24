import 'dart:io';
import 'dart:typed_data';

import 'names.dart';

/// Alınan dosyaların yazıldığı yer.
abstract interface class SavePlace {
  /// Parça parça gelen dosya. [name] klasör de içerebilir (`a/b.txt`). Aynı adda
  /// dosya varsa yenisi numara alır. Birkaç dosya aynı anda yazılabilir.
  Future<SavingFile> create(String name);

  /// İçeriğinin tamamı elde olan dosya. Adresini verir.
  Future<String> save(String name, Uint8List data);

  /// Buraya başka dosya yazılmayacak.
  void close();
}

/// Yazılmakta olan dosya. Her işlem bir öncekinin bitmesini bekler.
abstract interface class SavingFile {
  Future<void> write(Uint8List data);

  /// Dosyayı asıl adıyla yerine koyar ve adresini verir.
  Future<String> finish();

  /// Yarım kalan dosyayı siler.
  Future<void> discard();
}

/// Diskteki bir klasör.
final class FolderPlace implements SavePlace {
  FolderPlace(this.path);

  final String path;

  /// Bu aktarımın kullandığı yollar. Windows ve Android'in ortak alanı büyük
  /// küçük harf ayırmaz.
  final Set<String> _claimed = {};

  /// Gelen klasörlerin buradaki karşılıkları.
  final Map<String, Future<String>> _folders = {};

  bool _claim(String path) => _claimed.add(path.toLowerCase());

  /// En dıştaki klasör her aktarımda yenidir; ikinci kez gönderilen klasör
  /// ilkinin içine karışmaz.
  Future<String> _folder(String relative) =>
      _folders[relative.toLowerCase()] ??= () async {
        final slash = relative.lastIndexOf('/');
        final folder = slash < 0
            ? await freePath(path, relative, isFolder: true, claim: _claim)
            : [
                await _folder(relative.substring(0, slash)),
                relative.substring(slash + 1),
              ].join(Platform.pathSeparator);
        await Directory(folder).create(recursive: true);
        return folder;
      }();

  Future<String> _place(String relative) async {
    final slash = relative.lastIndexOf('/');
    final String folder;
    if (slash < 0) {
      folder = path;
      await (_folders[''] ??= Directory(
        path,
      ).create(recursive: true).then((created) => created.path));
    } else {
      folder = await _folder(relative.substring(0, slash));
    }
    return freePath(folder, relative.substring(slash + 1), claim: _claim);
  }

  @override
  Future<SavingFile> create(String name) async {
    final target = await _place(name);
    final part = File('$target$partExtension');
    return _FolderFile(target, part, await part.open(mode: FileMode.write));
  }

  /// Ara ad kullanmaz: antivirüs her ad değişikliğinde dosyayı baştan tarar ve
  /// küçük dosyaların süresini üçe katlar.
  @override
  Future<String> save(String name, Uint8List data) async {
    final target = await _place(name);
    try {
      await File(target).writeAsBytes(data);
    } on FileSystemException {
      await _delete(File(target));
      rethrow;
    }
    return target;
  }

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Hiç oluşmamış ya da disk çıkarılmış.
    }
  }

  @override
  void close() {}

  /// Tamamlanmamış dosya, bitmiş sanılmasın diye sonuna bu eklenerek durur.
  static const partExtension = '.lftpart';

  /// LFT'nin yarıda kapanmasından kalan dosyaları siler.
  static Future<void> removeLeftovers(String path) async {
    try {
      await for (final entity in Directory(path).list()) {
        if (entity is File && entity.path.endsWith(partExtension)) {
          await _delete(entity);
        }
      }
    } on FileSystemException {
      // Klasör henüz yok.
    }
  }
}

final class _FolderFile implements SavingFile {
  _FolderFile(this._target, this._part, this._output);

  final String _target;
  final File _part;
  final RandomAccessFile _output;
  bool _open = true;

  @override
  Future<void> write(Uint8List data) => _output.writeFrom(data);

  Future<void> _close() async {
    if (!_open) return;
    _open = false;
    await _output.close();
  }

  @override
  Future<String> finish() async {
    await _close();
    // Dosya gelirken aynı adla başka bir dosya oluşmuş olabilir.
    final file = File(_target);
    final target = await freePath(file.parent.path, file.uri.pathSegments.last);
    await _part.rename(target);
    return target;
  }

  @override
  Future<void> discard() async {
    await _close().catchError((_) {});
    await FolderPlace._delete(_part);
  }
}
