import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/identity.dart';

/// Kapanınca silinmeyenler: ayarlar ve cihazın kimliği.
abstract final class Store {
  /// Windows'ta ayar dosyası yazılırken elektrik giderse yarım kalır ve bir daha
  /// okunamaz. LFT bu yüzden hiç açılmaz olmasın; ayarlar sıfırlanır, kimlik
  /// ayrı dosyada olduğu için cihazlar bizi tanımayı sürdürür.
  static Future<SharedPreferences> openSettings({
    Directory? folder,
    Future<SharedPreferences> Function() open = SharedPreferences.getInstance,
  }) async {
    try {
      return await _patiently(open);
    } on Object catch (error) {
      if (_isLocked(error)) rethrow;
      debugPrint('Ayarlar okunamadı: $error');
      folder ??= await getApplicationSupportDirectory();
      final file = File(
        '${folder.path}${Platform.pathSeparator}shared_preferences.json',
      );
      if (await file.exists()) await file.rename('${file.path}.bozuk');
      return open();
    }
  }

  /// Dosyanın içi bozuk değil, o an okunamıyor.
  static bool _isLocked(Object error) =>
      error is FileSystemException && error.osError != null;

  /// Virüs tarayıcısı ya da yedekleme dosyayı bir an kilitlemiş olabilir.
  static Future<T> _patiently<T>(Future<T> Function() read) async {
    for (var left = 20; ; left--) {
      try {
        return await read();
      } on FileSystemException catch (error) {
        if (left == 0 || !_isLocked(error)) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  static const _file = 'identity';

  /// 1.3 ve öncesi kimliği ayarların içinde tutardı.
  static const _oldKey = 'identity';

  static Future<Identity> openIdentity(
    SharedPreferences settings, [
    Directory? folder,
  ]) async {
    folder ??= await getApplicationSupportDirectory();
    final file = File('${folder.path}${Platform.pathSeparator}$_file');
    if (await _read(file) case final identity?) {
      if (settings.containsKey(_oldKey)) await settings.remove(_oldKey);
      return identity;
    }

    final old = Identity.decode(settings.getString(_oldKey));
    final identity = old ?? Identity.create();
    try {
      final draft = File('${file.path}.yeni');
      await folder.create(recursive: true);
      await draft.writeAsString(identity.encode(), flush: true);
      await draft.rename(file.path);
      await settings.remove(_oldKey);
    } on FileSystemException catch (error) {
      // Disk doluysa kimlik eski yerinde kalsın; bir dahakine taşınır.
      debugPrint('Kimlik yazılamadı: $error');
      if (old == null) await settings.setString(_oldKey, identity.encode());
    }
    return identity;
  }

  static Future<Identity?> _read(File file) async {
    if (!await file.exists()) return null;
    try {
      return Identity.decode(await _patiently(file.readAsString));
    } on FileSystemException {
      return null;
    }
  }
}
