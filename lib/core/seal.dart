import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef SealFactory = Seal Function(Uint8List key);

/// Tek bir aktarımın verisini kilitleyen anahtar (AES-256-GCM).
///
/// Dart'ın TLS'i veriyi 8 KB'lık parçalarla işlediği için hızlı bir ağın
/// gerisinde kalır. Dosyalar bu yüzden işletim sisteminin AES'iyle şifrelenir.
/// Anahtar her aktarımda yeniden üretilir ve karşıya TLS içinden gider.
abstract interface class Seal {
  static const keyLength = 32;

  /// Şifreli verinin, aslından ne kadar uzun olduğu.
  static const overhead = 16;

  /// Dönen veri bir sonraki çağrıya kadar geçerlidir. [index] aynı anahtarla
  /// ikinci kez kullanılmamalı; yinelenirse şifre güvenliğini yitirir.
  FutureOr<Uint8List> lock(Uint8List data, int index);

  /// Veri değiştirilmişse ya da başka bir [index] ile kilitlenmişse null.
  /// Dönen veri bir sonraki çağrıya kadar geçerlidir.
  FutureOr<Uint8List?> unlock(Uint8List locked, int index);

  void dispose();
}

/// Windows'un kendi şifreleme kütüphanesi.
final class WindowsSeal implements Seal {
  WindowsSeal(Uint8List key) {
    if (key.length != Seal.keyLength) throw ArgumentError.value(key.length);
    final handle = calloc<IntPtr>(), secret = calloc<Uint8>(key.length);
    try {
      secret.asTypedList(key.length).setAll(0, key);
      _check(_generateKey(_aesGcm, handle, nullptr, 0, secret, key.length, 0));
      _key = handle.value;
    } finally {
      secret.asTypedList(key.length).fillRange(0, key.length, 0);
      calloc
        ..free(secret)
        ..free(handle);
    }
    _info.ref
      ..size = sizeOf<_CipherInfo>()
      ..version = 1
      ..nonce = _nonce
      ..nonceLength = 12
      ..tag = _tag
      ..tagLength = Seal.overhead;
  }

  /// BCRYPT_AES_GCM_ALG_HANDLE
  static const _aesGcm = 0x1e1;

  static final _library = DynamicLibrary.open('bcrypt.dll');
  static final _generateKey = _library
      .lookupFunction<_GenerateKeyNative, _GenerateKey>(
        'BCryptGenerateSymmetricKey',
      );
  static final _destroyKey = _library
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'BCryptDestroyKey',
      );
  static final _encrypt = _library.lookupFunction<_CryptNative, _Crypt>(
    'BCryptEncrypt',
    isLeaf: true,
  );
  static final _decrypt = _library.lookupFunction<_CryptNative, _Crypt>(
    'BCryptDecrypt',
    isLeaf: true,
  );

  late final int _key;
  final _info = calloc<_CipherInfo>();
  final _nonce = calloc<Uint8>(12);
  final _tag = calloc<Uint8>(Seal.overhead);
  final _written = calloc<Uint32>();
  Pointer<Uint8> _buffer = nullptr;
  int _capacity = 0;
  bool _disposed = false;

  /// En az [length] baytlık, yeniden kullanılan bellek.
  Uint8List _view(int length) {
    if (length > _capacity) {
      calloc.free(_buffer);
      _buffer = calloc<Uint8>(length);
      _capacity = length;
    }
    return _buffer.asTypedList(length);
  }

  int _run(_Crypt crypt, int length, int index) {
    (_nonce + 4).asTypedList(8).buffer.asByteData().setUint64(0, index);
    return crypt(
      _key,
      _buffer,
      length,
      _info,
      nullptr,
      0,
      _buffer,
      length,
      _written,
      0,
    );
  }

  @override
  Uint8List lock(Uint8List data, int index) {
    if (_disposed) throw StateError('Anahtar silindi');
    final length = data.length;
    final view = _view(length + Seal.overhead)..setAll(0, data);
    _check(_run(_encrypt, length, index));
    return view..setAll(length, _tag.asTypedList(Seal.overhead));
  }

  @override
  Uint8List? unlock(Uint8List locked, int index) {
    final length = locked.length - Seal.overhead;
    if (_disposed || length < 0) return null;
    final view = _view(locked.length)..setAll(0, locked);
    _tag
        .asTypedList(Seal.overhead)
        .setAll(0, Uint8List.sublistView(view, length));
    return _run(_decrypt, length, index) == 0
        ? Uint8List.sublistView(view, 0, length)
        : null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _destroyKey(_key);
    calloc
      ..free(_buffer)
      ..free(_info)
      ..free(_nonce)
      ..free(_tag)
      ..free(_written);
  }

  static void _check(int status) {
    if (status != 0) {
      throw StateError(
        'CNG hatası 0x${status.toUnsigned(32).toRadixString(16)}',
      );
    }
  }
}

/// BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO
final class _CipherInfo extends Struct {
  @Uint32()
  external int size;
  @Uint32()
  external int version;
  external Pointer<Uint8> nonce;
  @Uint32()
  external int nonceLength;
  external Pointer<Uint8> extra;
  @Uint32()
  external int extraLength;
  external Pointer<Uint8> tag;
  @Uint32()
  external int tagLength;
  external Pointer<Uint8> mac;
  @Uint32()
  external int macLength;
  @Uint32()
  external int extraTotal;
  @Uint64()
  external int dataTotal;
  @Uint32()
  external int flags;
}

typedef _GenerateKeyNative =
    Int32 Function(
      IntPtr algorithm,
      Pointer<IntPtr> key,
      Pointer<Uint8> object,
      Uint32 objectLength,
      Pointer<Uint8> secret,
      Uint32 secretLength,
      Uint32 flags,
    );
typedef _GenerateKey =
    int Function(
      int algorithm,
      Pointer<IntPtr> key,
      Pointer<Uint8> object,
      int objectLength,
      Pointer<Uint8> secret,
      int secretLength,
      int flags,
    );
typedef _CryptNative =
    Int32 Function(
      IntPtr key,
      Pointer<Uint8> input,
      Uint32 inputLength,
      Pointer<_CipherInfo> info,
      Pointer<Uint8> iv,
      Uint32 ivLength,
      Pointer<Uint8> output,
      Uint32 outputLength,
      Pointer<Uint32> written,
      Uint32 flags,
    );
typedef _Crypt =
    int Function(
      int key,
      Pointer<Uint8> input,
      int inputLength,
      Pointer<_CipherInfo> info,
      Pointer<Uint8> iv,
      int ivLength,
      Pointer<Uint8> output,
      int outputLength,
      Pointer<Uint32> written,
      int flags,
    );
