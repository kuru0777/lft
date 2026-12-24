import 'package:flutter/services.dart';

import 'core/seal.dart';

/// Android'in kendi AES'i (NativeBridge.kt). İleti: tek bayt yön, 8 bayt sıra
/// numarası, anahtar, veri.
final class AndroidSeal implements Seal {
  AndroidSeal(this._key) {
    if (_key.length != Seal.keyLength) throw ArgumentError.value(_key.length);
  }

  static const _channel = BasicMessageChannel('lft/seal', BinaryCodec());
  static const _header = 1 + 8 + Seal.keyLength;

  final Uint8List _key;

  Future<Uint8List?> _run(int mode, Uint8List data, int index) async {
    final message = Uint8List(_header + data.length)
      ..[0] = mode
      ..setAll(9, _key)
      ..setAll(_header, data);
    final view = ByteData.sublistView(message)..setInt64(1, index);
    final reply = await _channel.send(view);
    return reply == null ? null : Uint8List.sublistView(reply);
  }

  @override
  Future<Uint8List> lock(Uint8List data, int index) async =>
      await _run(1, data, index) ?? (throw StateError('Şifrelenemedi'));

  @override
  Future<Uint8List?> unlock(Uint8List locked, int index) =>
      _run(0, locked, index);

  @override
  void dispose() {}
}
