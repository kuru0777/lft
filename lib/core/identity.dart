import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Cihazın değişmeyen kimliği: bir P-256 anahtarı ve onunla imzalı sertifika.
///
/// Cihaz numarası ([id]) sertifikanın SHA-256 özetidir. Bu yüzden numara taklit
/// edilemez: bağlanılan cihaz TLS'te, istek gönderen cihaz da imzasında bu
/// anahtarın kendisinde olduğunu göstermek zorundadır.
class Identity {
  Identity._(this._d, this.certificate) : id = fingerprint(certificate);

  final BigInt _d;

  /// DER biçiminde sertifika; gizli değildir.
  final Uint8List certificate;
  final String id;

  static final _curve = ECCurve_secp256r1();

  static final _random = Random.secure();

  static Uint8List _randomBytes(int length) =>
      Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

  factory Identity.create() {
    BigInt d;
    do {
      d = _toInt(_randomBytes(32));
    } while (d == BigInt.zero || d >= _curve.n);

    final algorithm = _der(0x30, [_oidEcdsaSha256]);
    final name = _der(0x30, [
      _der(0x31, [
        _der(0x30, [
          _oidCommonName,
          _der(0x0c, [utf8.encode('LFT')]),
        ]),
      ]),
    ]);
    final body = _der(0x30, [
      _derInt(_toInt(_randomBytes(16))),
      algorithm,
      name,
      _der(0x30, [
        _der(0x17, [ascii.encode('200101000000Z')]),
        // RFC 5280: bitiş tarihi olmayan sertifika.
        _der(0x18, [ascii.encode('99991231235959Z')]),
      ]),
      name,
      [..._publicKeyPrefix, ...(_curve.G * d)!.getEncoded(false)],
    ]);
    final signature = _sign(d, body);
    return Identity._(
      d,
      _der(0x30, [
        body,
        algorithm,
        _der(0x03, [
          [0],
          _der(0x30, [_derInt(signature.r), _derInt(signature.s)]),
        ]),
      ]),
    );
  }

  /// [encode] çıktısını geri okur; bozuksa null döner.
  static Identity? decode(String? stored) {
    try {
      final [key, certificate] = stored!.split('.');
      return Identity._(_toInt(base64.decode(key)), base64.decode(certificate));
    } on Object {
      return null;
    }
  }

  String encode() =>
      '${base64.encode(_toBytes(_d))}.${base64.encode(certificate)}';

  late final SecurityContext securityContext = () {
    final key = _der(0x30, [
      _derInt(BigInt.one),
      _der(0x04, [_toBytes(_d)]),
      _der(0xa0, [_oidP256]),
    ]);
    return SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(_pem('CERTIFICATE', certificate))
      ..usePrivateKeyBytes(_pem('EC PRIVATE KEY', key));
  }();

  /// [message] için, yalnızca [recipient] numaralı cihazda geçerli imza.
  String sign(List<int> message, {required String recipient}) {
    final signature = _sign(_d, _scoped(message, recipient));
    return base64.encode([..._toBytes(signature.r), ..._toBytes(signature.s)]);
  }

  /// [message], [certificate] sahibi tarafından [recipient] için mi imzalanmış?
  static bool verify(
    List<int> message, {
    required String recipient,
    required Uint8List certificate,
    required String signature,
  }) {
    try {
      final key = _curve.curve.decodePoint(_publicKeyOf(certificate));
      final bytes = base64.decode(signature);
      if (key == null || key.isInfinity || bytes.length != 64) return false;
      // Kütüphane noktanın eğri üzerinde olduğuna bakmaz.
      final x = key.x!, y = key.y!;
      if (y * y != (x * x + _curve.curve.a!) * x + _curve.curve.b!) {
        return false;
      }
      final verifier = ECDSASigner(SHA256Digest())
        ..init(false, PublicKeyParameter(ECPublicKey(key, _curve)));
      return verifier.verifySignature(
        _scoped(message, recipient),
        ECSignature(
          _toInt(Uint8List.sublistView(bytes, 0, 32)),
          _toInt(Uint8List.sublistView(bytes, 32)),
        ),
      );
    } on Object {
      return false;
    }
  }

  static String fingerprint(Uint8List certificate) => SHA256Digest()
      .process(certificate)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();

  static Uint8List _scoped(List<int> message, String recipient) =>
      Uint8List.fromList([...utf8.encode('LFT 2\n$recipient\n'), ...message]);

  static ECSignature _sign(BigInt d, Uint8List message) {
    // RFC 6979: imzadaki tek kullanımlık sayı rastgeleliğe değil mesaja bağlı.
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter(ECPrivateKey(d, _curve)));
    return signer.generateSignature(message) as ECSignature;
  }

  /// Sertifikadaki açık anahtar. Sertifikaları hep [Identity.create] ürettiği
  /// için sabit öneki aramak yeter; başka biçimdeki sertifika reddedilir.
  static Uint8List _publicKeyOf(Uint8List certificate) {
    final last = certificate.length - _publicKeyPrefix.length - 65;
    for (var i = 0; i <= last; i++) {
      var match = 0;
      while (match < _publicKeyPrefix.length &&
          certificate[i + match] == _publicKeyPrefix[match]) {
        match++;
      }
      if (match == _publicKeyPrefix.length) {
        return Uint8List.sublistView(certificate, i + match, i + match + 65);
      }
    }
    throw const FormatException('P-256 anahtarı yok');
  }

  // --------------------------------------------------------------------- DER

  static const _oidEcdsaSha256 = [
    0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02, //
  ];
  static const _oidP256 = [
    0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, //
  ];
  static const _oidCommonName = [0x06, 0x03, 0x55, 0x04, 0x03];

  /// SubjectPublicKeyInfo'nun, 65 baytlık noktadan önceki sabit kısmı.
  static const _publicKeyPrefix = [
    0x30, 0x59, 0x30, 0x13, //
    0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, //
    ..._oidP256, //
    0x03, 0x42, 0x00,
  ];

  static Uint8List _der(int tag, List<List<int>> parts) {
    final length = parts.fold(0, (sum, part) => sum + part.length);
    return Uint8List.fromList([
      tag,
      if (length < 0x80)
        length
      else if (length < 0x100) ...[
        0x81,
        length,
      ] else ...[
        0x82,
        length >> 8,
        length & 0xff,
      ],
      for (final part in parts) ...part,
    ]);
  }

  static Uint8List _derInt(BigInt value) {
    final bytes = _toBytes(value);
    final start = bytes.indexWhere((byte) => byte != 0);
    final digits = start < 0 ? [0] : bytes.sublist(start);
    return _der(0x02, [
      if (digits.first >= 0x80) [0],
      digits,
    ]);
  }

  static BigInt _toInt(Uint8List bytes) => bytes.fold(
    BigInt.zero,
    (value, byte) => (value << 8) | BigInt.from(byte),
  );

  static Uint8List _toBytes(BigInt value) {
    final bytes = Uint8List(32);
    for (var i = 31; i >= 0; i--) {
      bytes[i] = (value & BigInt.from(0xff)).toInt();
      value >>= 8;
    }
    return bytes;
  }

  static Uint8List _pem(String label, Uint8List der) => ascii.encode(
    '-----BEGIN $label-----\n${base64.encode(der)}\n-----END $label-----\n',
  );
}
