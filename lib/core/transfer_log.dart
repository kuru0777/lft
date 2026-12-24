import 'dart:async';

import 'language.dart';
import 'models.dart';

/// Süren ve biten aktarımlar.
class TransferLog {
  TransferLog({required this.onChanged, required this.onProgress});

  final void Function() onChanged;

  /// Bayt ilerledikçe, en çok saniyede on kez.
  final void Function() onProgress;

  /// En yeni en başta.
  final List<Transfer> all = [];

  /// Süren aktarımların bağlantısını ve dosyalarını bırakan işlemler.
  final Map<Transfer, void Function(TransferStatus status)> _releases = {};

  DateTime _ticked = DateTime.fromMillisecondsSinceEpoch(0);

  /// LFT haftalarca arka planda kalabilir; bitenler sonsuza dek birikmesin.
  static const _kept = 100;

  /// [release], aktarım nasıl biterse bitsin bir kez çağrılır.
  void add(
    Transfer transfer, {
    required void Function(TransferStatus status) release,
  }) {
    all.insert(0, transfer);
    _releases[transfer] = release;
    for (var i = all.length - 1; i >= _kept; i--) {
      if (all[i].isFinished) all.removeAt(i);
    }
    onChanged();
  }

  void begin(Transfer transfer) {
    if (transfer.isFinished) return;
    transfer.begin();
    onChanged();
  }

  void progress(Transfer transfer, int bytes) {
    transfer.addBytes(bytes);
    final now = transfer.lastActivity;
    if (now.difference(_ticked).inMilliseconds < 100) return;
    _ticked = now;
    onProgress();
  }

  void finish(Transfer transfer, TransferStatus status, [String? error]) {
    if (transfer.isFinished) return;
    transfer
      ..status = status
      ..error = error
      ..speed = 0;
    _releases.remove(transfer)?.call(status);
    onChanged();
  }

  /// Bağlantı koptu. Karşı taraf vazgeçtiyse bunun haberi kopmanın hemen
  /// ardından gelir; hataya "koptu" demeden önce onu bekler.
  Future<void> failUnlessTold(Transfer transfer, String message) async {
    if (transfer.isFinished) return;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    finish(transfer, TransferStatus.failed, message);
  }

  /// [limit] süresince hiç veri gelmeyen aktarımları bitirir.
  void failStalled(Duration limit) {
    final now = DateTime.now();
    for (final transfer in all.toList()) {
      // Tarayıcı, kullanıcısına "indirilsin mi" diye sorarken bekletir.
      final asking =
          transfer.viaLink && transfer.direction == TransferDirection.send;
      if (transfer.status == TransferStatus.active &&
          now.difference(transfer.lastActivity) > limit * (asking ? 10 : 1)) {
        finish(
          transfer,
          TransferStatus.failed,
          tr('Bağlantı koptu', 'Connection lost'),
        );
      }
    }
  }

  void removeFinished() {
    all.removeWhere((transfer) => transfer.isFinished);
    onChanged();
  }
}
