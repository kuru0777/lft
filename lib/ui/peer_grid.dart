import 'package:flutter/material.dart';

import '../core/language.dart';
import '../core/models.dart';
import 'parts.dart';
import 'shapes.dart';

/// Yakındaki cihazlar. Bir satırdakiler aynı boydadır. Son satıra tek cihaz
/// kalacaksa üsttekinden biri yanına iner; yine de tek kalan bütün genişliği
/// kaplar ve yazısı şeklin yanına geçer.
class PeerGrid extends StatelessWidget {
  const PeerGrid({
    super.key,
    required this.peers,
    required this.busy,
    required this.ready,
    required this.onTap,
  });

  final List<Peer> peers;

  /// Aktarım sürenlerin numaraları.
  final Set<String> busy;

  /// Gönderilecek bir şey seçili.
  final bool ready;
  final void Function(Peer peer) onTap;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = (constraints.maxWidth / 168).floor().clamp(2, 4);
      return UnfoldColumn(
        children: [
          for (final (index, row) in _split(columns).indexed)
            Padding(
              key: ValueKey(index),
              padding: EdgeInsets.only(top: index == 0 ? 0 : _gap),
              child: _row(row),
            ),
        ],
      );
    },
  );

  List<List<Peer>> _split(int columns) {
    final rows = [
      for (var start = 0; start < peers.length; start += columns)
        peers.skip(start).take(columns).toList(),
    ];
    if (columns > 2 && rows.length > 1 && rows.last.length == 1) {
      rows.last = [rows[rows.length - 2].removeLast(), ...rows.last];
    }
    return rows;
  }

  Widget _row(List<Peer> row) {
    Widget tile(Peer peer, {bool wide = false}) => _PeerTile(
      key: ValueKey(peer.id),
      peer: peer,
      busy: busy.contains(peer.id),
      ready: ready,
      wide: wide,
      onTap: () => onTap(peer),
    );
    if (row case [final only]) return tile(only, wide: true);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _gap,
        children: [for (final peer in row) Expanded(child: tile(peer))],
      ),
    );
  }
}

class _PeerTile extends StatelessWidget {
  const _PeerTile({
    super.key,
    required this.peer,
    required this.busy,
    required this.ready,
    required this.wide,
    required this.onTap,
  });

  final Peer peer;
  final bool busy;
  final bool ready;
  final bool wide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final align = wide ? TextAlign.start : TextAlign.center;
    final shape = DeviceShape(
      deviceId: peer.id,
      platform: peer.platform,
      size: wide ? 72 : 92,
      highlighted: ready,
      busy: busy,
    );
    final name = Text(
      peer.name,
      maxLines: 2,
      textAlign: align,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleMedium,
    );
    final detail = Text(
      busy
          ? tr('Aktarılıyor', 'Transferring')
          : ready
          ? tapToSend
          : peer.address,
      textAlign: align,
      style: (wide ? theme.textTheme.bodyMedium : theme.textTheme.bodySmall)
          ?.copyWith(
            color: ready || busy ? scheme.primary : scheme.onSurfaceVariant,
          ),
    );
    return Semantics(
      button: true,
      child: Material(
        color: scheme.surfaceBright,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: wide
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      shape,
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [name, detail],
                        ),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 20, 12, 18),
                  child: Column(
                    children: [
                      shape,
                      const SizedBox(height: 14),
                      name,
                      const SizedBox(height: 2),
                      detail,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
