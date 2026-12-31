import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'language.dart';
import 'models.dart';
import 'names.dart';
import 'pipe.dart';
import 'save_place.dart';
import 'seal.dart';
import 'transfer_log.dart';
import 'wire.dart';

class _Arrival {
  _Arrival(this.transfer)
    : pending = {for (final file in transfer.files) file.id: file};

  final Transfer transfer;
  final String token = randomId();
  final Completer<bool> decision = Completer();

  /// `/upload` ile gelmesi beklenenler.
  final Map<String, FileMeta> pending;

  /// Kabul edilince belli olur.
  SavePlace? place;
  PipeReceiver? pipe;
}

/// Bu cihaza gelenler. Aynı anda tek bir aktarım alınır.
class Inbox {
  Inbox({
    required this.self,
    required this.log,
    required this.newSeal,
    required this.offerTimeout,
    required this.stallTimeout,
    required this.defaultPlace,
  });

  final Self self;
  final TransferLog log;
  final SealFactory? newSeal;
  final Duration offerTimeout, stallTimeout;

  /// Kabul ederken bir yer seçilmezse dosyaların yazılacağı yer.
  final SavePlace Function() defaultPlace;

  /// Gönderen de istiyorsa dosyalar şifresiz gelebilir.
  bool allowPlain = false;

  /// Bu cihazdan gelenler sorulmadan alınsın mı? Kimlik doğrulandıktan sonra
  /// sorulur.
  bool Function(Peer peer)? autoAccept;
  void Function(String path)? onFileSaved;

  _Arrival? _arrival;

  Transfer? get current => _arrival?.transfer;

  /// Kullanıcının yanıtını bekleyen istek.
  Transfer? get pendingOffer =>
      current?.status == TransferStatus.waiting ? current : null;

  /// Gönderenin bağlanacağı yer ve şifreli olup olmadığı; testler içindir.
  ({int port, bool sealed})? get debugPipe => switch (_arrival?.pipe) {
    final pipe? => (port: pipe.port, sealed: pipe.seal != null),
    null => null,
  };

  void accept(Transfer transfer, {SavePlace? place}) {
    final arrival = _arrival;
    if (arrival == null || arrival.transfer != transfer) {
      return place?.close();
    }
    if (arrival.decision.isCompleted) return place?.close();
    arrival.place = place ?? defaultPlace();
    log.begin(transfer);
    arrival.decision.complete(true);
  }

  void open(Transfer transfer) => _open(transfer);

  _Arrival _open(Transfer transfer) {
    final arrival = _arrival = _Arrival(transfer);
    log.add(
      transfer,
      release: (_) {
        _arrival = null;
        if (!arrival.decision.isCompleted) arrival.decision.complete(false);
        arrival
          ..pipe?.close()
          ..place?.close();
      },
    );
    return arrival;
  }

  /// İsteği kullanıcıya sorar, kabul edilirse dosyaların nereye geleceğini
  /// söyler. [byPipe], gönderenin tek bağlantıdan yollamayı bildiğidir.
  Future<void> receive(
    HttpRequest request,
    Transfer transfer, {
    bool byPipe = false,
    bool plain = false,
  }) async {
    if (_arrival != null) return request.reply(409);
    // Tarayıcının kim olduğu bilinemez; ona her zaman sorulur.
    final known =
        !transfer.viaLink && (autoAccept?.call(transfer.peer) ?? false);
    final arrival = _open(transfer);
    if (known) accept(transfer);

    final accepted = await arrival.decision.future.timeout(
      offerTimeout,
      onTimeout: () {
        log.finish(
          transfer,
          TransferStatus.failed,
          tr('Yanıt verilmedi', 'No answer was given'),
        );
        return false;
      },
    );
    if (!accepted) return request.reply(403);
    await request.reply(200, {
      'token': arrival.token,
      if (transfer.note != null) 'note': true,
      if (byPipe) 'pipe': ?await _openPipe(arrival, plain: plain),
    });
  }

  /// Dosyaların akacağı bağlantıyı açar ve gönderene söylenecekleri döner.
  /// Şifrelemek gerekip de bu cihazda yapılamıyorsa null.
  Future<Map<String, Object>?> _openPipe(
    _Arrival arrival, {
    required bool plain,
  }) async {
    final Uint8List? key;
    if (plain && allowPlain) {
      key = null;
    } else if (newSeal != null) {
      key = randomBytes(Seal.keyLength);
    } else {
      return null;
    }
    final transfer = arrival.transfer;
    final PipeReceiver pipe;
    try {
      pipe = await PipeReceiver.open(
        files: transfer.files,
        token: utf8.encode(arrival.token),
        seal: key == null ? null : newSeal!(key),
        place: arrival.place!,
        onActivity: transfer.touch,
        onBytes: (count) => log.progress(transfer, count),
        onSaved: (path) => _saved(transfer, path),
        describe: _describe,
      );
    } on SocketException {
      return null;
    }
    if (transfer.isFinished) {
      pipe.close();
      return null;
    }
    arrival.pipe = pipe;
    unawaited(
      pipe.done.then(
        (_) => log.finish(transfer, TransferStatus.done),
        // Bu cihazdan kaynaklananı gönderen, bağlantının kendisinden öğrendi.
        onError: (Object error) => _isOurs(error)
            ? log.finish(transfer, TransferStatus.failed, _describe(error))
            : log.failUnlessTold(transfer, _describe(error)),
      ),
    );
    return {'port': pipe.port, if (key != null) 'key': base64.encode(key)};
  }

  static const _batch = 256 * 1024;

  /// Eski sürümlerin ve tarayıcıların tek tek yolladığı dosyalar.
  Future<void> upload(HttpRequest request) async {
    final arrival = _arrival;
    final query = request.uri.queryParameters;
    if (arrival == null ||
        arrival.transfer.status != TransferStatus.active ||
        query['offer'] != arrival.transfer.id ||
        request.headers.value('x-lft-token') != arrival.token) {
      return request.reply(403);
    }
    final transfer = arrival.transfer;
    final meta = arrival.pending[query['file']];
    if (meta == null || request.contentLength != meta.size) {
      return request.reply(400);
    }
    arrival.pending.remove(meta.id);

    SavingFile? output;
    var writing = Future<void>.value();
    try {
      output = await arrival.place!.create(meta.name);
      // TLS veriyi 8 KB'lık parçalarla verir; her biri ayrı yazılmasın.
      final batch = BytesBuilder(copy: false);
      var left = meta.size;
      await for (final chunk in request.timeout(stallTimeout)) {
        if (transfer.isFinished) {
          throw LftException(tr('İptal edildi', 'Cancelled'));
        }
        left -= chunk.length;
        batch.add(chunk);
        if (batch.length >= _batch) {
          await writing;
          writing = output.write(batch.takeBytes())..ignore();
        }
        log.progress(transfer, chunk.length);
      }
      await writing;
      if (batch.isNotEmpty) await output.write(batch.takeBytes());
      if (left != 0) {
        throw LftException(
          tr('Dosya eksik geldi', 'The file arrived incomplete'),
        );
      }
      if (transfer.isFinished) {
        throw LftException(tr('İptal edildi', 'Cancelled'));
      }
      final path = await output.finish();
      output = null;
      _saved(transfer, path);
      await request.reply(200);
      if (arrival.pending.isEmpty) log.finish(transfer, TransferStatus.done);
    } on Object catch (error) {
      await writing.catchError((_) {});
      await output?.discard();
      final message = _describe(error);
      if (!_isOurs(error)) {
        await request.tryReply(500);
        return log.failUnlessTold(transfer, message);
      }
      final told = transfer.isFinished;
      log.finish(transfer, TransferStatus.failed, message);
      // Yanıt, dosyanın kalanı gelene dek yola çıkmaz; neden önden gitsin.
      if (!told && !transfer.viaLink) await tellEnd(self, transfer, message);
      await request.tryReply(500, {'error': message});
    }
  }

  void _saved(Transfer transfer, String path) {
    transfer.savedPaths.add(path);
    onFileSaved?.call(path);
  }

  static bool _isOurs(Object error) =>
      error is LftException || error is FileSystemException;

  static String _describe(Object error) => switch (error) {
    LftException(:final message) => message,
    FileSystemException() => tr(
      'Dosya kaydedilemedi: ${error.osError?.message.trim() ?? error.message}',
      'Could not save the file: ${error.osError?.message.trim() ?? error.message}',
    ),
    _ => tr('Bağlantı koptu', 'Connection lost'),
  };

  static List<FileMeta> parseFiles(Object? json) {
    if (json is! List || json.isEmpty) throw const FormatException();
    final ids = <String>{};
    return [
      for (final item in json)
        if (item case {
          'id': final String id,
          'name': final String name,
          'size': final int size,
        } when size >= 0 && ids.add(id))
          FileMeta(id: id, name: safeRelativePath(name), size: size)
        else
          throw const FormatException(),
    ];
  }
}
