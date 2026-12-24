import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/identity.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/node.dart';
import 'package:lft/core/seal.dart';

/// Testlerin koştuğu işletim sisteminin şifrelemesi.
final SealFactory? systemSeal = Platform.isWindows ? WindowsSeal.new : null;

Uint8List noise(int length, {int seed = 7}) {
  final random = Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

Future<void> until(bool Function() condition, [String? what]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('zaman aşımı: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// [folder] içindeki dosyalar, göreli yollarıyla.
List<String> filesIn(String folder) =>
    Directory(folder)
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.substring(folder.length + 1).replaceAll(r'\', '/'))
        .toList()
      ..sort();

/// Aynı makinede çalışan iki gerçek düğüm: gerçek soketler, gerçek dosyalar.
///
/// Test dosyaları aynı anda koşar; her biri kendi [port] aralığını kullanır.
class Duo {
  Duo({required this.port, bool sealed = true})
    : seal = sealed ? systemSeal : null {
    setUp(_open);
    tearDown(_close);
  }

  final int port;

  /// İki tarafın da dosyaları şifrelemek için kullandığı.
  final SealFactory? seal;
  final List<String> texts = [];
  late Directory temp;
  late LftNode alice, bob;

  Future<void> _open() async {
    temp = await Directory.systemTemp.createTemp('lft_duo');
    texts.clear();
    await start(seal, seal);
  }

  /// Düğümleri, verilen şifrelemelerle baştan kurar.
  Future<void> start(SealFactory? ofAlice, SealFactory? ofBob) async {
    alice = await _node('alice', ofAlice);
    bob = await _node('bob', ofBob);
    await alice.start();
    await bob.start();
  }

  Future<void> stop() => Future.wait([alice.stop(), bob.stop()]);

  Future<void> _close() async {
    await stop();
    await temp.delete(recursive: true);
  }

  Future<LftNode> _node(String name, SealFactory? newSeal) async {
    final folder = await Directory('${temp.path}/$name').create();
    return LftNode(
      identity: Identity.create(),
      name: name,
      platform: 'test',
      saveDirectory: folder.path,
      basePort: port + 1,
      discoveryPort: port,
      stallTimeout: const Duration(seconds: 5),
      newSeal: newSeal,
      onText: (from, text) {
        texts.add('${from.name}: $text');
        return true;
      },
    );
  }

  Future<LocalFile> file(String name, List<int> bytes) async {
    final f = File('${temp.path}/kaynak/$name');
    await f.create(recursive: true);
    await f.writeAsBytes(bytes);
    return LocalFile(path: f.path, name: name, size: bytes.length);
  }

  /// Bellekte tutmadan diskte 400 MB ayırır.
  Future<LocalFile> hugeFile() async {
    const size = 400 * 1024 * 1024;
    final f = File('${temp.path}/dev.bin');
    final handle = await f.open(mode: FileMode.write);
    await handle.truncate(size);
    await handle.close();
    return LocalFile(path: f.path, name: 'dev.bin', size: size);
  }

  List<String> saved(LftNode node) => filesIn(node.saveDirectory);

  Peer peerOf(LftNode node, {String? id}) => Peer(
    id: id ?? node.id,
    name: node.name,
    platform: node.platform,
    address: '127.0.0.1',
    port: node.port,
  );

  /// Sertifikaya bakmayan, elle istek yollayan yabancı.
  static Future<(int, String)> raw(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int> body = const [],
  }) async {
    final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => client.close(force: true));
    final request = await client.openUrl(method, uri);
    headers.forEach(request.headers.set);
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }
}
