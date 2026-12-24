import 'package:flutter/material.dart';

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
          if (!t.isFinished)
            IconButton(
              tooltip: 'İptal et',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => app.node.cancel(t),
            )
          else if (t.savedPaths.isNotEmpty)
            IconButton(
              tooltip: 'Klasörde göster',
              icon: const Icon(Icons.folder_open_rounded),
              onPressed: () => Native.reveal(t.savedPaths.last),
            ),
        ],
      ),
    );
  }

  Widget _icon(ColorScheme scheme) {
    final neutral = (scheme.secondaryContainer, scheme.onSecondaryContainer);
    final way = _sending ? 'Gönderilen' : 'Alınan';
    return switch (transfer.status) {
      TransferStatus.failed => RoundIcon(
        Icons.priority_high_rounded,
        colors: scheme.failure,
        label: '$way, tamamlanamadı',
      ),
      TransferStatus.declined => RoundIcon(
        Icons.block_rounded,
        colors: neutral,
        label: '$way, reddedildi',
      ),
      TransferStatus.cancelled => RoundIcon(
        Icons.close_rounded,
        colors: neutral,
        label: '$way, iptal edildi',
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
    final who = _sending
        ? '${t.peer.name} cihazına'
        : '${t.peer.name} cihazından';
    return switch (t.status) {
      TransferStatus.waiting =>
        _sending ? '${t.peer.name} onayı bekleniyor' : 'Onayın bekleniyor',
      TransferStatus.active => [
        '%${(t.progress * 100).floor()}',
        if (t.speed > 0) '${formatBytes(t.speed)}/sn',
        if (t.remaining case final left?) '${formatDuration(left)} kaldı',
      ].join(', '),
      TransferStatus.done =>
        '$who ${_sending ? 'gönderildi' : 'alındı'}, '
            '${formatBytes(t.totalBytes)}',
      TransferStatus.failed => t.error ?? 'Aktarım tamamlanamadı',
      TransferStatus.cancelled => t.error ?? 'İptal edildi',
      TransferStatus.declined =>
        _sending ? '${t.peer.name} kabul etmedi' : 'Kabul etmedin',
    };
  }
}
