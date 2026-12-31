import 'dart:io';

import 'language.dart';
import 'names.dart';

/// Kullanıcıya olduğu gibi gösterilebilen hata.
class LftException implements Exception {
  const LftException(this.message);

  LftException.tooOld(Peer peer)
    : message = tr(
        '${peer.name} cihazındaki LFT eski. Orada da yeni sürümü kur.',
        'LFT on ${peer.name} is too old. Install the new version there too.',
      );

  final String message;

  @override
  String toString() => message;
}

/// Ağda görülen bir cihaz.
class Peer {
  const Peer({
    required this.id,
    required this.name,
    required this.platform,
    required this.address,
    required this.port,
    this.protocol = currentProtocol,
  });

  /// Cihazların konuştuğu dil. Uyumsuz bir değişiklikte artar.
  static const currentProtocol = 2;

  final String id;
  final String name;
  final String platform;
  final String address;
  final int port;
  final int protocol;

  /// Bu cihazdaki LFT, bizimkiyle konuşamayacak kadar eski.
  bool get outdated => protocol < currentProtocol;

  /// Karşıdan gelen veriye güvenmeden okur; eksik ya da bozuksa null döner.
  static Peer? fromJson(Object? json, String address) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], platform = json['platform'];
    final port = json['port'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (name is! String || platform is! String) return null;
    if (platform.length > 32) return null;
    if (port is! int || port < 1 || port > 65535) return null;
    final cleaned = name
        .replaceAll(directionMarks, '')
        .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
        .trim();
    return Peer(
      id: id,
      name: cleaned.isEmpty
          ? address
          : String.fromCharCodes(cleaned.runes.take(48)),
      platform: platform,
      address: address,
      port: port,
      protocol: switch (json['v']) {
        final int version => version,
        _ => 1,
      },
    );
  }
}

/// Aktarımdaki bir dosyanın bilgisi. [name] klasörler için `a/b.txt` olabilir.
class FileMeta {
  const FileMeta({required this.id, required this.name, required this.size});

  final String id;
  final String name;
  final int size;

  Map<String, Object> toJson() => {'id': id, 'name': name, 'size': size};
}

/// Gönderilecek dosya.
class LocalFile {
  const LocalFile({
    required this.path,
    required this.name,
    required this.size,
    this.reader,
  });

  final String path;
  final String name;

  /// Seçildiği andaki boyutu; göndermeden önce [refreshed] ile yenilenir.
  final int size;

  /// Diskte yolu olmayan içeriği okur (Android'de galeri, bulut dosyaları).
  final Stream<List<int>> Function()? reader;

  /// İçeriği; boyutu [size] değilse hata verir. Yoksa büyüyen dosya kesik
  /// gider ve kimse fark etmez.
  Stream<List<int>> read() => reader?.call() ?? _readDisk();

  Stream<List<int>> _readDisk() async* {
    final file = File(path);
    if (await file.length() != size) throw changed();
    yield* file.openRead(0, size);
  }

  FileSystemException changed() =>
      FileSystemException('Dosya bu arada değişti', name);

  /// Seçildikten sonra değişmiş olabilen dosyanın şimdiki hali.
  Future<LocalFile> refreshed() async {
    if (reader != null) return this;
    final now = await File(path).length();
    return now == size ? this : LocalFile(path: path, name: name, size: now);
  }

  /// [read] sırasında çıkan hatanın kullanıcıya söylenecek hali.
  static String describe(FileSystemException error) => tr(
    'Dosya okunamadı: ${_baseName(error.path ?? '')}',
    'Could not read the file: ${_baseName(error.path ?? '')}',
  );

  /// Yolları dosya listesine çevirir, klasörleri içindekilerle birlikte açar.
  static Future<List<LocalFile>> expand(Iterable<String> paths) async {
    final result = <LocalFile>[];
    for (final path in paths) {
      if (await FileSystemEntity.isDirectory(path)) {
        final root = Directory(path).absolute.path;
        final rootName = _baseName(root);
        final entries = Directory(
          root,
        ).list(recursive: true, followLinks: false);
        await for (final entity in entries) {
          if (entity is! File) continue;
          final relative = entity.path
              .substring(root.length)
              .replaceAll(r'\', '/')
              .replaceFirst(RegExp('^/+'), '');
          result.add(
            LocalFile(
              path: entity.path,
              name: '$rootName/$relative',
              size: await entity.length(),
            ),
          );
        }
      } else {
        final file = File(path);
        if (!await file.exists()) continue;
        result.add(
          LocalFile(
            path: path,
            name: _baseName(path),
            size: await file.length(),
          ),
        );
      }
    }
    return result;
  }

  static String _baseName(String path) => path
      .split(RegExp(r'[\\/]'))
      .lastWhere((s) => s.isNotEmpty, orElse: () => path);
}

enum TransferDirection { send, receive }

enum TransferStatus { waiting, active, done, failed, cancelled, declined }

class Transfer {
  Transfer({
    required this.id,
    required this.direction,
    required this.peer,
    required this.files,
    this.note,
    this.viaLink = false,
  });

  final String id;

  /// Karşıdaki LFT değil, paylaşılan linki açan bir tarayıcı.
  final bool viaLink;
  final TransferDirection direction;
  final Peer peer;
  final List<FileMeta> files;

  /// Dosyalarla birlikte gelen ya da giden metin.
  final String? note;

  late final int totalBytes = files.fold(0, (sum, f) => sum + f.size);

  TransferStatus status = TransferStatus.waiting;
  int doneBytes = 0;

  /// Bayt/saniye; yumuşatılmış anlık hız.
  double speed = 0;
  String? error;

  /// Alınan dosyaların diskteki yolları.
  final List<String> savedPaths = [];

  DateTime lastActivity = DateTime.now();
  DateTime _sampleTime = DateTime.now();
  int _sampleBytes = 0;

  bool get isFinished =>
      status != TransferStatus.waiting && status != TransferStatus.active;

  double get progress => totalBytes == 0
      ? (status == TransferStatus.done ? 1 : 0)
      : (doneBytes / totalBytes).clamp(0, 1);

  Duration? get remaining => speed < 1
      ? null
      : Duration(seconds: ((totalBytes - doneBytes) / speed).ceil());

  void begin() {
    status = TransferStatus.active;
    lastActivity = _sampleTime = DateTime.now();
  }

  /// Bağlantının yaşadığını not eder.
  void touch() => lastActivity = DateTime.now();

  void addBytes(int count) {
    doneBytes += count;
    _sampleBytes += count;
    final now = lastActivity = DateTime.now();
    final elapsed = now.difference(_sampleTime).inMilliseconds;
    if (elapsed < 500) return;
    final current = _sampleBytes * 1000 / elapsed;
    speed = speed == 0 ? current : speed * 0.6 + current * 0.4;
    _sampleTime = now;
    _sampleBytes = 0;
  }
}
