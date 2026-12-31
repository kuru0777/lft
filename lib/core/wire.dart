import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'language.dart';
import 'identity.dart';
import 'models.dart';

/// Bir isteğin en çok taşıyabileceği; yaklaşık 80.000 dosyanın listesi.
const maxJsonBytes = 8 * 1024 * 1024;

/// Ekranda gösterilecek bir metnin sınırı.
const maxTextBytes = 1024 * 1024;

/// Gönderilemeyecek kadar uzun metinde hata verir.
void checkTextSize(String text) {
  if (utf8.encode(text).length > maxTextBytes) {
    throw LftException(
      tr(
        'Metin çok uzun. Dosya olarak gönder.',
        'The text is too long. Send it as a file.',
      ),
    );
  }
}

/// İstek yarıdayken kaybolan bir cihaz bağlantıyı açık tutmasın.
const _silence = Duration(seconds: 15);

Uint8List randomBytes(int count) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < count; i++) random.nextInt(256),
  ]);
}

String randomId() => [
  for (final byte in randomBytes(16)) byte.toRadixString(16).padLeft(2, '0'),
].join();

/// İstekleri yapan, yani bu cihaz.
typedef Self = ({Identity identity, Map<String, Object> Function() info});

final _noRoots = SecurityContext(withTrustedRoots: false);

/// Sertifikalar kendinden imzalı olduğu için hepsi [trusts] denetiminden geçer.
HttpClient newHttpClient(bool Function(String id) trusts) =>
    HttpClient(context: _noRoots)
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, _, _) =>
          trusts(Identity.fingerprint(certificate.der));

/// Bir cihaza yapılan istekler. Bağlantı TLS'tir; karşıdaki, aranan cihaz
/// değilse kurulmaz.
class PeerClient {
  PeerClient(this._self, this.peer);

  final Self _self;
  final Peer peer;
  late final HttpClient _http = newHttpClient((id) => id == peer.id);

  void close() => _http.close(force: true);

  Future<HttpClientRequest> open(
    String method,
    String path, [
    Map<String, String>? query,
  ]) async {
    final uri = Uri.https('${peer.address}:${peer.port}', path, query);
    return await _http.openUrl(method, uri)
      ..headers.set('x-lft', '1');
  }

  Future<(int status, Object? body)> post(
    String path,
    Map<String, Object> content,
  ) => _post(path, utf8.encode(jsonEncode(content)));

  /// Kimin yolladığını kanıtlayan istek.
  Future<(int status, Object? body)> postSigned(
    String path,
    Map<String, Object> content,
  ) {
    if (peer.outdated) throw LftException.tooOld(peer);
    final body = utf8.encode(jsonEncode({...content, 'from': _self.info()}));
    if (body.length > maxJsonBytes) {
      throw LftException(
        tr(
          'Tek seferde gönderilemeyecek kadar çok dosya var. Klasörü sıkıştırıp '
              'gönder.',
          'Too many files to send at once. Compress the folder into one file first.',
        ),
      );
    }
    return _post(path, body, {
      'x-lft-certificate': base64.encode(_self.identity.certificate),
      'x-lft-signature': _self.identity.sign(body, recipient: peer.id),
    });
  }

  Future<(int, Object?)> _post(
    String path,
    Uint8List body, [
    Map<String, String> headers = const {},
  ]) async {
    final request = await open('POST', path);
    headers.forEach(request.headers.set);
    request
      ..headers.contentType = ContentType.json
      ..contentLength = body.length
      ..add(body);
    final response = await request.close();
    return (response.statusCode, await readJson(response));
  }

  /// Cihaza neden ulaşılamadığı.
  String describe(Object error) => error is HandshakeException
      ? tr(
          "${peer.name} cihazının kimliği doğrulanamadı. LFT'yi orada kapatıp "
              'yeniden aç.',
          'Could not verify the identity of ${peer.name}. Close LFT there and open it again.',
        )
      : peer.platform == 'windows'
      ? tr(
          "${peer.name} cihazına ulaşılamadı. Orada LFT'ye güvenlik duvarı izni "
              'verildi mi?',
          'Could not reach ${peer.name}. Is LFT allowed through the firewall there?',
        )
      : tr('${peer.name} cihazına ulaşılamadı', 'Could not reach ${peer.name}');
}

/// Aktarımın bittiğini karşı tarafa söyler. [error] yoksa bu bir iptaldir.
Future<void> tellEnd(Self self, Transfer transfer, [String? error]) async {
  final client = PeerClient(self, transfer.peer);
  try {
    await client
        .post('/cancel', {'id': transfer.id, 'error': ?error})
        .timeout(const Duration(seconds: 2));
  } on Object {
    // Karşı taraf gitmişse söyleyecek kimse yok.
  } finally {
    client.close();
  }
}

Future<Uint8List> readAll(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false);
  final chunks = StreamIterator(stream);
  try {
    while (await chunks.moveNext().timeout(_silence)) {
      bytes.add(chunks.current);
      if (bytes.length > maxJsonBytes) throw const FormatException();
    }
    return bytes.takeBytes();
  } finally {
    unawaited(chunks.cancel());
  }
}

Object? parseJson(Uint8List bytes) =>
    bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes));

/// İçerik yoksa null.
Future<Object?> readJson(Stream<List<int>> stream) async =>
    parseJson(await readAll(stream));

extension Replies on HttpRequest {
  Future<void> reply(int status, [Map<String, Object> body = const {}]) {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    return response.close();
  }

  /// Bağlantı kapanmışsa sessizce geçer.
  Future<void> tryReply(
    int status, [
    Map<String, Object> body = const {},
  ]) async {
    try {
      await reply(status, body);
    } on Object {
      // Yanıtı bekleyen kalmamış.
    }
  }

  String get remoteAddress => connectionInfo!.remoteAddress.address;
}
