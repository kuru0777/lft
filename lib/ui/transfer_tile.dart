import 'package:flutter/material.dart';

import '../core/language.dart';
import '../app_controller.dart';
import '../core/models.dart';
import '../native.dart';
import 'format.dart';
import 'parts.dart';
import 'progress.dart';
import 'theme.dart';

class TransferTile extends StatelessWidget {
  const TransferTile({super.key, required this.app, required this.transfer});

  final AppController app;
  final Transfer transfer;

  bool get _sending => transfer.direction == TransferDirection.send;

  @override
  Widget build(BuildContext context) {
    final t = transfer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          _icon(Theme.of(context).colorScheme),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  describeFiles(t.files),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                // Süren aktarımda yalnızca burası yeniden çizilir.
                if (t.isFinished)
                  _status(context)
                else
                  ListenableBuilder(
                    listenable: app.progress,
                    builder: (context, _) => _status(context),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (t.note case final note? when _canCopyNote)
            IconButton(
              tooltip: tr('Metni kopyala', 'Copy the text'),
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () => app.copyNote(note),
            ),
          if (!t.isFinished)
            IconButton(
              tooltip: tr('İptal et', 'Cancel'),
              icon: const Icon(Icons.close_rounded),
              onPressed: () => app.node.cancel(t),
            )
          else if (t.savedPaths.isNotEmpty)
            IconButton(
              tooltip: tr('Klasörde göster', 'Show in folder'),
              icon: const Icon(Icons.folder_open_rounded),
              onPressed: () => Native.reveal(t.savedPaths.last),
            ),
        ],
      ),
    );
  }

  /// Kabul edilmeyenin metni de alınmamış sayılır. Gönderen ise yazdığını her
  /// durumda geri alabilir.
  bool get _canCopyNote =>
      _sending ||
      (transfer.status != TransferStatus.waiting &&
          transfer.status != TransferStatus.declined);

  Widget _icon(ColorScheme scheme) {
    final neutral = (scheme.secondaryContainer, scheme.onSecondaryContainer);
    final way = _sending ? tr('Gönderilen', 'Sent') : tr('Alınan', 'Received');
    return switch (transfer.status) {
      TransferStatus.failed => RoundIcon(
        Icons.priority_high_rounded,
        colors: scheme.failure,
        label: tr('$way, tamamlanamadı', '$way, failed'),
      ),
      TransferStatus.declined => RoundIcon(
        Icons.block_rounded,
        colors: neutral,
        label: tr('$way, reddedildi', '$way, declined'),
      ),
      TransferStatus.cancelled => RoundIcon(
        Icons.close_rounded,
        colors: neutral,
        label: tr('$way, iptal edildi', '$way, cancelled'),
      ),
      _ when _sending => RoundIcon(Icons.arrow_upward_rounded, label: way),
      _ => RoundIcon(
        Icons.arrow_downward_rounded,
        colors: scheme.received,
        label: way,
      ),
    };
  }

  Widget _status(BuildContext context) {
    final theme = Theme.of(context);
    final t = transfer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _detail(),
          style: theme.textTheme.bodyMedium?.copyWith(
            // Rakamlar değiştikçe satır titremesin.
            fontFeatures: [
              if (!t.isFinished) const FontFeature.tabularFigures(),
            ],
            color: t.status == TransferStatus.failed
                ? theme.colorScheme.error
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (!t.isFinished) ...[
          const SizedBox(height: 8),
          WavyProgress(
            value: t.status == TransferStatus.active ? t.progress : null,
          ),
        ],
      ],
    );
  }

  String _detail() {
    final t = transfer;
    final name = t.peer.name;
    return switch (t.status) {
      TransferStatus.waiting =>
        _sending
            ? tr('$name onayı bekleniyor', 'Waiting for $name to accept')
            : tr('Onayın bekleniyor', 'Waiting for you to accept'),
      TransferStatus.active => [
        formatPercent(t.progress),
        if (t.speed > 0) '${formatBytes(t.speed)}/${tr('sn', 's')}',
        if (t.remaining case final left?)
          tr('${formatDuration(left)} kaldı', '${formatDuration(left)} left'),
      ].join(', '),
      TransferStatus.done =>
        '${_sending ? tr('$name cihazına gönderildi', 'Sent to $name') : tr('$name cihazından alındı', 'Received from $name')}, '
            '${formatBytes(t.totalBytes)}',
      TransferStatus.failed =>
        t.error ?? tr('Aktarım tamamlanamadı', 'Transfer failed'),
      TransferStatus.cancelled => t.error ?? tr('İptal edildi', 'Cancelled'),
      TransferStatus.declined =>
        _sending
            ? tr('$name kabul etmedi', '$name declined')
            : tr('Kabul etmedin', 'You declined'),
    };
  }
}
