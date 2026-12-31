import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'language.dart';
import 'models.dart';
import 'pipe.dart';
import 'seal.dart';
import 'transfer_log.dart';
import 'wire.dart';

class _Departure {
  _Departure(this.transfer, this.files, this.client);

  final Transfer transfer;
  final List<LocalFile> files;
  final PeerClient client;
  PipeSender? pipe;

  void close() {
    client.close();
    pipe?.close();
  }
}

/// Bu cihazdan gidenler.
class Outbox {
  Outbox({
    required this.self,
    required this.log,
    required this.newSeal,
    required this.offerTimeout,
  });

  final Self self;
  final TransferLog log;
  final SealFactory? newSeal;
  final Duration offerTimeout;

  /// Kapalıyken dosyalar, karşı tarafta da kapalıysa şifresiz gider.
  bool encryptFiles = true;

  final Map<String, _Departure> _departures = {};

  Transfer? operator [](Object? id) => _departures[id]?.transfer;

  Future<void> sendText(Peer peer, String text) async {
    checkTextSize(text);
    final status = await _ask(peer, '/offer', {'id': randomId(), 'text': text});
    if (status != 200) {
      throw LftException(tr('Metin gönderilemedi', 'Could not send the text'));
    }
  }

  /// Karşı taraf bu cihazla ortak panoyu açmadıysa false.
  Future<bool> sendClip(Peer peer, String? text, Duration age) async {
    final status = await _ask(peer, '/clip', {
      'text': ?text,
      'age': age.inMilliseconds,
    });
    return switch (status) {
      200 => true,
      403 => false,
      404 => throw LftException.tooOld(peer),
      _ => throw LftException(
        tr('Pano gönderilemedi', 'Could not send the clipboard'),
      ),
    };
  }

  Future<int> _ask(Peer peer, String path, Map<String, Object> content) async {
    final client = PeerClient(self, peer);
    try {
      final (status, _) = await client
          .postSigned(path, content)
          .timeout(const Duration(seconds: 15));
      return status;
    } on LftException {
      rethrow;
    } on Object catch (error) {
      throw LftException(client.describe(error));
    } finally {
      client.close();
    }
  }

  Transfer send(
    Peer peer,
    List<LocalFile> files, {
    String? note,
    void Function()? onClosed,
  }) {
    if (note != null) checkTextSize(note);
    final transfer = Transfer(
      id: randomId(),
      direction: TransferDirection.send,
      peer: peer,
      files: [
        for (final (index, file) in files.indexed)
          FileMeta(id: '$index', name: file.name, size: file.size),
      ],
      note: note,
    );
    final departure = _Departure(
      transfer,
      List.of(files),
      PeerClient(self, peer),
    );
    _departures[transfer.id] = departure;
    log.add(
      transfer,
      release: (status) {
        _departures.remove(transfer.id);
        // İptal haberi gitmeden kesilen bağlantı karşıda kopma sanılır;
        // o yüzden iptalde bağlantıyı [cancel] kapatır.
        if (status != TransferStatus.cancelled) departure.close();
        onClosed?.call();
      },
    );
    unawaited(_run(departure));
    return transfer;
  }

  /// Vazgeçer ve karşı tarafa haber verir.
  Future<void> cancel(Transfer transfer) async {
    final departure = _departures[transfer.id];
    log.finish(transfer, TransferStatus.cancelled);
    await tellEnd(self, transfer);
    departure?.close();
  }

  /// Karşı taraf vazgeçti.
  void cancelled(Transfer transfer, String reason) {
    final departure = _departures[transfer.id];
    log.finish(transfer, TransferStatus.cancelled, reason);
    departure?.close();
  }

  Future<void> _run(_Departure departure) async {
    final _Departure(:transfer, :client) = departure;
    var accepted = false;
    try {
      final (status, body) = await client
          .postSigned('/offer', {
            'id': transfer.id,
            'files': transfer.files,
            'note': ?transfer.note,
            if (!encryptFiles) 'plain': true,
            if (!encryptFiles || newSeal != null) 'pipe': 1,
          })
          .timeout(offerTimeout + const Duration(seconds: 10));
      if (transfer.isFinished) return;
      if (status == 403) {
        return log.finish(transfer, TransferStatus.declined);
      }
      if (status == 409) {
        throw LftException(
          tr(
            'Karşı cihaz şu an başka bir dosya alıyor',
            'The other device is busy with another transfer',
          ),
        );
      }
      if (status != 200 || body is! Map || body['token'] is! String) {
        throw LftException(
          tr(
            'Karşı cihaz isteği işleyemedi',
            'The other device could not handle the request',
          ),
        );
      }

      final token = body['token'] as String;
      accepted = true;
      log.begin(transfer);
      if (transfer.note case final note? when body['note'] != true) {
        await _sendNoteApart(transfer, note);
        if (transfer.isFinished) return;
      }
      if (!await _sendByPipe(departure, token, body['pipe'])) {
        for (final (index, file) in departure.files.indexed) {
          await _upload(departure, transfer.files[index], file, token);
          if (transfer.isFinished) return;
        }
      }
      log.finish(transfer, TransferStatus.done);
    } on LftException catch (error) {
      log.finish(transfer, TransferStatus.failed, error.message);
    } on FileSystemException catch (error) {
      if (transfer.isFinished) return;
      final message = LocalFile.describe(error);
      // Karşı taraf bunu öğrenmezse kopan bağlantının geri gelmesini bekler.
      if (accepted) await tellEnd(self, transfer, message);
      log.finish(transfer, TransferStatus.failed, message);
    } on Object catch (error) {
      await log.failUnlessTold(
        transfer,
        accepted
            ? tr('Bağlantı koptu', 'Connection lost')
            : client.describe(error),
      );
    }
  }

  /// 1.5 ve öncesi dosyaların yanındaki metni görmez; onlara ayrıca yollanır.
  Future<void> _sendNoteApart(Transfer transfer, String note) async {
    try {
      await sendText(transfer.peer, note);
    } on LftException catch (error) {
      // Yoksa dosyaları boşuna beklerdi.
      await tellEnd(self, transfer, error.message);
      rethrow;
    }
  }

  /// Karşı taraf bağlanacak bir yer vermediyse ya da oraya ulaşılamıyorsa false.
  Future<bool> _sendByPipe(
    _Departure departure,
    String token,
    Object? pipe,
  ) async {
    if (pipe is! Map) return false;
    final port = pipe['port'], key = pipe['key'];
    if (port is! int || port < 1 || port > 65535) return false;
    final Seal? seal;
    if (key is String && newSeal != null) {
      seal = newSeal!(base64.decode(key));
    } else if (key == null && !encryptFiles) {
      seal = null;
    } else {
      return false;
    }
    final sender = departure.pipe = PipeSender(
      files: departure.files,
      token: utf8.encode(token),
      seal: seal,
      onBytes: (count) => log.progress(departure.transfer, count),
    );
    if (!await sender.connect(departure.transfer.peer.address, port)) {
      return false;
    }
    await sender.run();
    return true;
  }

  /// Eski sürümlere ve bağlantı açamayanlara, dosya başına bir istekle.
  Future<void> _upload(
    _Departure departure,
    FileMeta meta,
    LocalFile file,
    String token,
  ) async {
    final transfer = departure.transfer;
    final request = await departure.client.open('PUT', '/upload', {
      'offer': transfer.id,
      'file': meta.id,
    });
    request
      ..headers.set('x-lft-token', token)
      ..headers.contentType = ContentType.binary
      ..contentLength = meta.size;
    // Okuma hatasını HttpClient kimi zaman yutar, kimi zaman kopma diye verir.
    final unreadable = Completer<HttpClientResponse>();
    final content = file
        .read()
        .handleError((Object error) {
          if (!unreadable.isCompleted) unreadable.completeError(error);
          throw error;
        })
        .map((chunk) {
          log.progress(transfer, chunk.length);
          return chunk;
        });
    final response = await Future.any([
      request.addStream(content).then((_) => request.close()),
      unreadable.future,
    ]);
    final body = await readJson(response);
    if (response.statusCode == 200) return;
    throw LftException(switch (body) {
      {'error': final String message} => message,
      _ => tr(
        'Karşı cihaz dosyayı kaydedemedi',
        'The other device could not save the file',
      ),
    });
  }
}
