import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'core/language.dart';
import 'core/save_place.dart';

/// Android'in klasör seçicisinde seçilen yer. Uygulama oraya dosya yolu ile
/// değil, yalnızca sistemin verdiği izinle yazabilir (TreeWriter.kt).
final class AndroidPlace implements SavePlace {
  AndroidPlace(Uri folder) : _id = _call<int>('open', '$folder');

  static const _channel = MethodChannel('lft/tree');

  final Future<int> _id;

  static Future<T> _call<T>(String method, Object? arguments) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments) as T;
    } on PlatformException catch (error) {
      throw FileSystemException(
        error.message ?? tr('Yazılamadı', 'Could not write'),
      );
    }
  }

  @override
  Future<SavingFile> create(String name) async => _AndroidFile(
    await _call<int>('create', {'place': await _id, 'name': name}),
  );

  @override
  Future<String> save(String name, Uint8List data) async =>
      _call<String>('save', {'place': await _id, 'name': name, 'data': data});

  @override
  void close() =>
      unawaited(_id.then((id) => _call<void>('close', id)).catchError((_) {}));
}

final class _AndroidFile implements SavingFile {
  _AndroidFile(this._id);

  final int _id;

  @override
  Future<void> write(Uint8List data) =>
      AndroidPlace._call<void>('write', {'file': _id, 'data': data});

  @override
  Future<String> finish() => AndroidPlace._call<String>('finish', _id);

  @override
  Future<void> discard() =>
      AndroidPlace._call<void>('discard', _id).catchError((_) {});
}
