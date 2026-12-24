import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'core/models.dart';

/// Komut satırından istenen gönderimin gidişatını bir dosyaya yazar; böylece
/// isteyen program dosyanın ulaşıp ulaşmadığını öğrenir.
///
/// Dosyada tek bir JSON nesnesi durur. `state`: `searching`, `waiting` (karşıda
/// onay bekleniyor), `active`, sonra biri: `done`, `failed`, `cancelled`,
/// `declined`, `notfound`. Diğer alanlar: `device`, `percent`, `error`.
class SendReport {
  SendReport._(this._file);

  /// Var olan bir dosyanın üstüne yazmaz; o zaman null döner.
  static SendReport? create(String path) {
    try {
      final file = File(path)..createSync(exclusive: true);
      return SendReport._(file).._write({'state': 'searching'});
    } on FileSystemException {
      return null;
    }
  }

  final File _file;
  Transfer? _transfer;
  String? _last;
  Timer? _retry;

  void follow(Transfer transfer) {
    _transfer = transfer;
    update();
  }

  void update() {
    final transfer = _transfer;
    if (transfer == null) return;
    _write({
      'state': transfer.status.name,
      'device': transfer.peer.name,
      'percent': (transfer.progress * 100).floor(),
      'error': ?transfer.error,
    });
  }

  void notFound(String device) =>
      _write({'state': 'notfound', 'device': device});

  void fail(String error) => _write({'state': 'failed', 'error': error});

  void _write(Map<String, Object> state) {
    final text = jsonEncode(state);
    if (text == _last) return;
    _last = text;
    _put(text, 5);
  }

  void _put(String text, int attempts) {
    _retry?.cancel();
    try {
      _file.writeAsStringSync(text);
    } on FileSystemException {
      // Okuyan program dosyayı o an kilitlemiş olabilir.
      if (attempts == 0) return;
      _retry = Timer(
        const Duration(milliseconds: 200),
        () => _put(text, attempts - 1),
      );
    }
  }
}
