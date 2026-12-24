import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'language.dart';
import 'models.dart';
import 'save_place.dart';
import 'seal.dart';

/// Dosyaların aktığı bağlantı.
///
/// Dosya başına bir istek yapmak yerine hepsi, listedeki sırayla uç uca eklenip
/// tek bir TCP bağlantısından gider. Boyutlar istekte yazdığı için araya işaret
/// gerekmez; binlerce küçük dosya da tek tek yanıt beklemez.
///
///     gönderen → anahtar sözcük, ardından 256 KB'lık parçalar
///     alan     → hepsi diske yazılınca sonuç (JSON)
///
/// Her parça ayrı ayrı kilitlenir ve sırası da kilide girer: değiştirilen,
/// yinelenen ya da yeri değişen veri açılmaz. İki tarafta da şifreleme kapalıysa
/// aynı şey kilitsiz akar.
const _chunkSize = 256 * 1024;

/// Yanıtın sırası; veri parçalarının sayısı buna hiç ulaşamaz.
const _replyIndex = 0x7fffffffffffffff;

Future<Uint8List> _lock(Seal? seal, Uint8List data, int index) async =>
    seal == null ? data : await seal.lock(data, index);

Future<Uint8List> _unlock(Seal? seal, Uint8List data, int index) async {
  if (seal == null) return data;
  return await seal.unlock(data, index) ??
      (throw LftException(
        tr('Veri yolda bozuldu', 'The data was damaged on the way'),
      ));
}

/// Gönderen uç.
class PipeSender {
  PipeSender({
    required this.files,
    required this.token,
    required this.seal,
    required this.onBytes,
  });

  final List<LocalFile> files;
  final Uint8List token;
  final Seal? seal;
  final void Function(int count) onBytes;

  Socket? _socket;
  bool _closed = false;

  /// Okunamayan dosyanın hatası. Bağlantıyı da kapattığı için ayrıca saklanır.
  Object? _failure;

  /// Bağlantı kurulamadıysa kapanır ve false döner; o zaman karşıya hiçbir şey
  /// gitmemiştir.
  Future<bool> connect(String address, int port) async {
    try {
      final socket = await Socket.connect(
        address,
        port,
        timeout: const Duration(seconds: 5),
      );
      if (_closed) {
        socket.destroy();
        return false;
      }
      socket
        ..setOption(SocketOption.tcpNoDelay, true)
        ..done.ignore();
      _socket = socket;
      return true;
    } on SocketException {
      close();
      return false;
    }
  }

  /// Hepsini yollar, karşı tarafın kaydettiğini haber vermesini bekler ve
  /// kapanır.
  Future<void> run() => _run().whenComplete(close);

  Future<void> _run() async {
    final socket = _socket!;
    final reply = socket.fold(
      BytesBuilder(copy: false),
      (all, part) => all..add(part),
    )..ignore();
    final sending = socket.addStream(_locked())..ignore();
    try {
      // Alan taraf yarıda vazgeçerse yanıtı veri bitmeden gelir.
      await Future.any([sending, reply]);
    } on SocketException {
      // Nedeni yanıtta yazıyor olabilir; bağlantı koptuysa o da hata verir.
    }
    final bytes = (await reply).takeBytes();
    if (bytes.isEmpty) throw _failure ?? const SocketException.closed();
    final answer = await _unlock(seal, bytes, _replyIndex);
    if (jsonDecode(utf8.decode(answer)) case {'error': final String message}) {
      throw LftException(message);
    }
  }

  void close() {
    _closed = true;
    _socket?.destroy();
    seal?.dispose();
  }

  Stream<Uint8List> _locked() async* {
    var index = 0;
    yield await _lock(seal, token, index++);
    final chunks = StreamIterator(_chunks());
    try {
      // Bir parça yazılırken sıradaki okunur.
      var next = chunks.moveNext()..ignore();
      while (await next && !_closed) {
        final chunk = chunks.current;
        next = chunks.moveNext()..ignore();
        yield await _lock(seal, chunk, index++);
        onBytes(chunk.length);
      }
    } on Object catch (error) {
      _failure = error;
      _socket?.destroy();
    } finally {
      // Vazgeçilmişken okunamayan dosyayı kimse beklemiyor.
      await chunks.cancel().catchError((_) {});
    }
  }

  /// Dosyaların içeriği, sonuncusu dışında tam [_chunkSize] uzunluğunda.
  Stream<Uint8List> _chunks() async* {
    final pack = BytesBuilder(copy: false);
    await for (final piece in _pieces(() => _chunkSize - pack.length)) {
      var at = 0;
      while (piece.length - at >= _chunkSize - pack.length) {
        final end = at + _chunkSize - pack.length;
        pack.add(Uint8List.sublistView(piece, at, end));
        at = end;
        yield pack.takeBytes();
      }
      if (at < piece.length) pack.add(Uint8List.sublistView(piece, at));
    }
    if (pack.isNotEmpty) yield pack.takeBytes();
  }

  static const _readAhead = 16;

  static bool _isSmall(LocalFile file) =>
      file.reader == null && file.size <= _chunkSize;

  /// Dosyaların içeriği, okunduğu gibi. [room], içinde bulunulan parçada kalan
  /// yerdir; diskten o kadar okununca veri bir daha kopyalanmaz.
  Stream<Uint8List> _pieces(int Function() room) async* {
    final ahead = Queue<Future<Uint8List>>();
    for (final (index, file) in files.indexed) {
      if (!_isSmall(file)) {
        yield* _readLarge(file, room);
        continue;
      }
      // Küçük dosyada zaman okumaya değil açıp kapatmaya gider; sıradakiler
      // şimdiden okunur.
      while (ahead.length < _readAhead &&
          index + ahead.length < files.length &&
          _isSmall(files[index + ahead.length])) {
        ahead.add(_readSmall(files[index + ahead.length])..ignore());
      }
      yield await ahead.removeFirst();
    }
  }

  static Future<Uint8List> _readSmall(LocalFile file) async {
    final data = await File(file.path).readAsBytes();
    return data.length == file.size ? data : throw file.changed();
  }

  static Stream<Uint8List> _readLarge(
    LocalFile file,
    int Function() room,
  ) async* {
    var left = file.size;
    if (file.reader != null) {
      await for (final data in file.read()) {
        if (data.length > left) throw file.changed();
        left -= data.length;
        yield data is Uint8List ? data : Uint8List.fromList(data);
      }
      if (left > 0) throw file.changed();
      return;
    }
    final input = await File(file.path).open();
    try {
      if (await input.length() != left) throw file.changed();
      while (left > 0) {
        final data = await input.read(min(left, room()));
        if (data.isEmpty) throw file.changed();
        left -= data.length;
        yield data;
      }
    } finally {
      await input.close();
    }
  }
}

/// Alan uç. Bir aktarımlık bağlantı bekler; anahtar sözcüğü bilmeyeni geri
/// çevirir.
class PipeReceiver {
  PipeReceiver._(
    this._server, {
    required this.files,
    required this.token,
    required this.seal,
    required this.place,
    required this.onActivity,
    required this.onBytes,
    required this.onSaved,
    required this.describe,
  }) : port = _server.port {
    _done.future.ignore();
    _server.listen(_onConnection, onError: (_) {});
  }

  static Future<PipeReceiver> open({
    required List<FileMeta> files,
    required Uint8List token,
    required Seal? seal,
    required SavePlace place,
    required void Function() onActivity,
    required void Function(int count) onBytes,
    required void Function(String path) onSaved,
    required String Function(Object error) describe,
  }) async => PipeReceiver._(
    await ServerSocket.bind(InternetAddress.anyIPv4, 0),
    files: files,
    token: token,
    seal: seal,
    place: place,
    onActivity: onActivity,
    onBytes: onBytes,
    onSaved: onSaved,
    describe: describe,
  );

  final ServerSocket _server;
  final int port;
  final List<FileMeta> files;
  final Uint8List token;
  final Seal? seal;
  final SavePlace place;
  final void Function() onActivity;
  final void Function(int count) onBytes;
  final void Function(String path) onSaved;

  /// Hatanın, iki tarafa da gösterilen açıklaması.
  final String Function(Object error) describe;

  final _done = Completer<void>();
  final Set<Socket> _guests = {};
  Socket? _sender;
  bool _closed = false;

  /// Hepsi kaydedilince biter; alınamazsa hata verir.
  Future<void> get done => _done.future;

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_server.close());
    for (final socket in [..._guests, ?_sender]) {
      socket.destroy();
    }
    if (_sender != null) return; // Gerisini _receive toplar.
    seal?.dispose();
    _done.completeError(LftException(tr('İptal edildi', 'Cancelled')));
  }

  Future<void> _onConnection(Socket socket) async {
    socket.done.ignore();
    if (_sender != null || _guests.length >= 4) return socket.destroy();
    _guests.add(socket);
    final input = _Input(socket, onActivity);
    try {
      final hello = await input
          .take(token.length + _overhead)
          .timeout(const Duration(seconds: 5));
      if (!_matches(await _unlock(seal, hello, 0))) return socket.destroy();
    } on Object {
      return socket.destroy();
    } finally {
      _guests.remove(socket);
    }
    if (_sender != null || _closed) return socket.destroy();
    _sender = socket;
    unawaited(_server.close());
    await _receive(socket, input);
  }

  int get _overhead => seal == null ? 0 : Seal.overhead;

  bool _matches(Uint8List hello) {
    var difference = hello.length ^ token.length;
    for (var i = 0; i < min(hello.length, token.length); i++) {
      difference |= hello[i] ^ token[i];
    }
    return difference == 0;
  }

  Future<void> _receive(Socket socket, _Input input) async {
    final writer = _Writer(place, files, onSaved);
    try {
      var left = files.fold(0, (sum, file) => sum + file.size);
      for (var index = 1; left > 0; index++) {
        final size = min(left, _chunkSize);
        final data = await _unlock(
          seal,
          await input.take(size + _overhead),
          index,
        );
        // Kilitten çıkan veri bir sonraki parçada ezilir; yazılması sürebilir.
        await writer.add(seal == null ? data : Uint8List.fromList(data));
        left -= size;
        onBytes(size);
      }
      await writer.finish();
      // Dosyalar yerinde; gönderen bunu öğrenemeden gitmiş olsa da alındılar.
      await _reply(socket, const {}).catchError((_) {});
      _done.complete();
    } on Object catch (error) {
      await writer.abandon();
      if (!_closed) await _refuse(socket, input, describe(error));
      _done.completeError(error);
    } finally {
      seal?.dispose();
      await input.cancel();
      socket.destroy();
    }
  }

  Future<void> _reply(Socket socket, Map<String, Object> answer) async {
    socket.add(await _lock(seal, utf8.encode(jsonEncode(answer)), _replyIndex));
    await socket.close();
  }

  /// Okunmamış verisi olan bir bağlantı kapanınca karşıya giden yanıt da
  /// yitebilir; bu yüzden gelen, gönderen susana dek okunup atılır.
  Future<void> _refuse(Socket socket, _Input input, String message) async {
    try {
      await _reply(socket, {'error': message});
      await input.drain().timeout(const Duration(seconds: 3));
    } on Object {
      // Gönderen zaten gitmiş.
    }
  }
}

/// Soketten istenen uzunlukta veri okur.
class _Input {
  _Input(Socket socket, this._onActivity) : _parts = StreamIterator(socket);

  final StreamIterator<Uint8List> _parts;
  final void Function() _onActivity;
  Uint8List _part = Uint8List(0);
  int _at = 0;

  Future<bool> _more() async {
    if (!await _parts.moveNext()) return false;
    _part = _parts.current;
    _at = 0;
    _onActivity();
    return true;
  }

  Future<Uint8List> take(int length) async {
    final result = Uint8List(length);
    for (var filled = 0; filled < length;) {
      if (_at == _part.length && !await _more()) {
        throw const SocketException.closed();
      }
      final count = min(length - filled, _part.length - _at);
      result.setRange(filled, filled + count, _part, _at);
      filled += count;
      _at += count;
    }
    return result;
  }

  Future<void> drain() async {
    while (await _more()) {}
  }

  Future<void> cancel() async => _parts.cancel();
}

/// Gelen veriyi dosyalara böler. Küçük dosyada zaman yazmaya değil açmaya
/// gittiği için birkaçı aynı anda yazılır.
class _Writer {
  _Writer(this._place, this._files, this._onSaved);

  static const _maxOpen = 16, _maxWaiting = 8 * 1024 * 1024;

  final SavePlace _place;
  final List<FileMeta> _files;
  final void Function(String path) _onSaved;

  int _next = 0;

  /// Şu an yazılanların sayısı.
  int _open = 0;

  /// Diske yazılmayı bekleyen bayt.
  int _waiting = 0;

  /// Parçaları gelmeye devam eden dosya.
  _Growing? _growing;
  Object? _error;
  Completer<void>? _change;

  Future<void> add(Uint8List data) async {
    for (var at = 0; at < data.length;) {
      final left = data.length - at;
      if (_growing case final file?) {
        final size = min(left, file.left);
        file.add(Uint8List.sublistView(data, at, at + size));
        _waiting += size;
        at += size;
        if (file.left == 0) _growing = null;
        continue;
      }
      final meta = _files[_next++];
      await _until(() => _open < _maxOpen);
      if (meta.size <= left) {
        final content = Uint8List.sublistView(data, at, at + meta.size);
        _run(() => _place.save(meta.name, content));
        at += meta.size;
      } else {
        final file = _growing = _Growing(meta.size);
        _run(() => _write(meta.name, file));
      }
    }
    await _until(() => _waiting <= _maxWaiting);
  }

  void _run(Future<String> Function() save) {
    _open++;
    unawaited(
      Future.sync(save)
          .then(_onSaved, onError: (Object error) => _error ??= error)
          .whenComplete(() {
            _open--;
            _changed();
          }),
    );
  }

  Future<String> _write(String name, _Growing file) async {
    final output = await _place.create(name);
    try {
      await for (final data in file.data) {
        if (_error case final error?) throw error;
        await output.write(data);
        _waiting -= data.length;
        _changed();
      }
      if (_error case final error?) throw error;
      return await output.finish();
    } on Object {
      await output.discard();
      rethrow;
    }
  }

  void _changed() {
    _change?.complete();
    _change = null;
  }

  Future<void> _wait() => (_change ??= Completer()).future;

  Future<void> _until(bool Function() condition) async {
    while (_error == null && !condition()) {
      await _wait();
    }
    if (_error case final error?) throw error;
  }

  /// Verinin tamamı geldi. Sondaki boş dosyaları da yazar ve hepsinin diske
  /// inmesini bekler.
  Future<void> finish() async {
    while (_next < _files.length) {
      final name = _files[_next++].name;
      await _until(() => _open < _maxOpen);
      _run(() => _place.save(name, Uint8List(0)));
    }
    await _until(() => _open == 0);
  }

  /// Yarım kalanı siler; bitmiş dosyalar durur.
  Future<void> abandon() async {
    _error ??= LftException(tr('İptal edildi', 'Cancelled'));
    _growing?.close();
    while (_open > 0) {
      await _wait();
    }
  }
}

class _Growing {
  _Growing(this.left);

  final _queue = StreamController<Uint8List>();
  int left;

  Stream<Uint8List> get data => _queue.stream;

  void add(Uint8List data) {
    _queue.add(data);
    left -= data.length;
    if (left == 0) close();
  }

  void close() => unawaited(_queue.close());
}
