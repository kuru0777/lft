import 'dart:io';

import 'package:flutter/material.dart';

import '../core/language.dart';
import '../core/models.dart';
import 'format.dart';
import 'theme.dart';

/// Fareyle tıklanır, parmakla dokunulur.
String get tapToSend => Platform.isAndroid
    ? tr('Göndermek için dokun', 'Tap to send')
    : tr('Göndermek için tıkla', 'Click to send');

/// Eklenen satırı açarak, çıkarılanı kapatarak gösteren sütun. Satırlar
/// [Widget.key] ile tanınır; anahtarı olmayan, sırasıyla tanınır.
class UnfoldColumn extends StatefulWidget {
  const UnfoldColumn({super.key, required this.children, this.wrap});

  final List<Widget> children;

  /// Satırı, kalan satırlar arasındaki yerine göre sarar.
  final Widget Function(
    Widget child, {
    required bool first,
    required bool last,
  })?
  wrap;

  @override
  State<UnfoldColumn> createState() => _UnfoldColumnState();
}

class _Row {
  _Row(this.key, this.child, this.motion)
    : size = CurvedAnimation(
        parent: motion,
        curve: Motion.enter,
        reverseCurve: Motion.leave,
      );

  final Key key;
  Widget child;
  final AnimationController motion;
  final CurvedAnimation size;
  bool leaving = false;

  void dispose() {
    size.dispose();
    motion.dispose();
  }
}

class _UnfoldColumnState extends State<UnfoldColumn>
    with TickerProviderStateMixin {
  List<_Row> _rows = [];

  static Key _keyOf(int index, Widget child) => child.key ?? ValueKey(index);

  @override
  void initState() {
    super.initState();
    _rows = [
      for (final (index, child) in widget.children.indexed)
        _Row(_keyOf(index, child), child, _controller(1)),
    ];
  }

  AnimationController _controller(double value) => AnimationController(
    vsync: this,
    value: value,
    duration: Motion.medium,
    reverseDuration: Motion.short,
  );

  @override
  void didUpdateWidget(UnfoldColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    final still = MediaQuery.disableAnimationsOf(context);
    final old = {for (final row in _rows) row.key: row};
    final next = <_Row>[];
    for (final (index, child) in widget.children.indexed) {
      final key = _keyOf(index, child);
      final row = old.remove(key) ?? _Row(key, child, _controller(0));
      row
        ..child = child
        ..leaving = false;
      if (still) {
        row.motion.value = 1;
      } else if (row.motion.value < 1) {
        row.motion.forward();
      }
      next.add(row);
    }
    // Kapanmakta olanlar, önlerindeki satırın ardında kalır.
    for (final (index, row) in _rows.indexed) {
      if (!old.containsKey(row.key)) continue;
      if (still) {
        row.dispose();
        continue;
      }
      if (!row.leaving) {
        row.leaving = true;
        row.motion.reverse().then((_) {
          if (!mounted || !row.leaving) return;
          setState(() => _rows.remove(row));
          row.dispose();
        });
      }
      final before = index == 0 ? -1 : next.indexOf(_rows[index - 1]);
      next.insert(before + 1, row);
    }
    _rows = next;
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final staying = [
      for (final row in _rows)
        if (!row.leaving) row,
    ];
    Widget wrapped(_Row row) =>
        widget.wrap?.call(
          row.child,
          first: row == (staying.firstOrNull ?? _rows.first),
          last: row == (staying.lastOrNull ?? _rows.last),
        ) ??
        row.child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in _rows)
          SizeTransition(
            key: row.key,
            alignment: Alignment.topCenter,
            sizeFactor: row.size,
            child: FadeTransition(
              opacity: row.motion,
              child: IgnorePointer(
                ignoring: row.leaving,
                // SizeTransition içeriği daraltıp ortalar.
                child: SizedBox(width: double.infinity, child: wrapped(row)),
              ),
            ),
          ),
      ],
    );
  }
}

/// Aralarında ince boşluk olan, ilk ve son öğesi geniş köşeli liste.
class SegmentedList extends StatelessWidget {
  const SegmentedList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const outer = Radius.circular(28), inner = Radius.circular(6);
    final color = Theme.of(context).colorScheme.surfaceBright;
    return UnfoldColumn(
      wrap: (child, {required first, required last}) => Padding(
        padding: EdgeInsets.only(top: first ? 0 : 3),
        child: Material(
          color: color,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.vertical(
            top: first ? outer : inner,
            bottom: last ? outer : inner,
          ),
          child: child,
        ),
      ),
      children: children,
    );
  }
}

/// Satır başındaki daire. Bütün listelerde aynı boyda ve hizadadır.
class RoundIcon extends StatelessWidget {
  const RoundIcon(this.icon, {super.key, this.colors, this.label});

  static const size = 44.0;

  final IconData icon;

  /// Zemin ve simge; verilmezse mavi.
  final (Color, Color)? colors;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) =
        colors ?? (scheme.primaryContainer, scheme.onPrimaryContainer);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: background),
      child: Icon(icon, size: 24, color: foreground, semanticLabel: label),
    );
  }
}

/// Dairesi, başlığı ve açıklaması olan, dokunulabilen satır.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    horizontalTitleGap: 14,
    minLeadingWidth: RoundIcon.size,
    leading: RoundIcon(icon),
    title: Text(title, style: Theme.of(context).textTheme.titleMedium),
    subtitle: detail == null
        ? null
        : Text(detail!, maxLines: 2, overflow: TextOverflow.ellipsis),
    onTap: onTap,
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8, bottom: 6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      // Yazılar büyükse düğme alt satıra geçer.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runAlignment: WrapAlignment.center,
        children: [
          Semantics(
            header: true,
            child: Text(text, style: Theme.of(context).textTheme.titleLarge),
          ),
          ?action,
        ],
      ),
    ),
  );
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

/// Simge, ad ve boyut. [onRemove] verilirse sonunda çarpı durur.
class FileRow extends StatelessWidget {
  const FileRow({
    super.key,
    required this.name,
    required this.size,
    this.color,
    this.mutedColor,
    this.iconColor,
    this.wrapName = false,
    this.preview,
    this.onRemove,
  });

  FileRow.of(FileMeta file, {Key? key})
    : this(key: key, name: file.name, size: file.size, wrapName: true);

  final String name;
  final int size;
  final Color? color, mutedColor, iconColor;

  /// Uzun ad kısaltılmak yerine alt satıra geçer.
  final bool wrapName;

  /// Simgenin yerinde küçük hali görünecek görsel.
  final File? preview;
  final VoidCallback? onRemove;

  static const _previewSize = 40.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = mutedColor ?? scheme.onSurfaceVariant;
    // Klasörden gelen dosyanın adı, uzun yolun sonunda kaybolmasın.
    final cut = name.lastIndexOf('/');
    final icon = Icon(
      fileIcon(name),
      size: 20,
      color: iconColor ?? scheme.primary,
    );
    final leading = preview == null
        ? icon
        : ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(
              preview!,
              width: _previewSize,
              height: _previewSize,
              fit: BoxFit.cover,
              cacheWidth:
                  (_previewSize * 2 * MediaQuery.devicePixelRatioOf(context))
                      .round(),
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) =>
                  SizedBox.square(dimension: _previewSize, child: icon),
            ),
          );
    return Padding(
      // İki satırlı olanlar birbirine yapışmasın.
      padding: EdgeInsets.fromLTRB(
        16,
        cut > 0 ? 4 : 0,
        onRemove == null ? 16 : 0,
        cut > 0 ? 4 : 0,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: preview != null
              ? _previewSize + 12
              : onRemove == null
              ? 40
              : 48,
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name.substring(cut + 1),
                    maxLines: wrapName ? 4 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(color: color),
                  ),
                  if (cut > 0)
                    Text(
                      name.substring(0, cut).replaceAll('/', ' / '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              formatBytes(size),
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            if (onRemove case final onRemove?)
              IconButton(
                tooltip: tr('Listeden çıkar', 'Remove from the list'),
                iconSize: 18,
                color: muted,
                icon: const Icon(Icons.close_rounded),
                onPressed: onRemove,
              ),
          ],
        ),
      ),
    );
  }
}

/// Kaydırılan içeriğin kesildiği kenarı yumuşatır. Yoksa kartlar başlığın
/// altında bıçakla kesilmiş gibi durur.
class SoftEdges extends StatefulWidget {
  const SoftEdges({
    super.key,
    required this.color,
    this.bottom = false,
    required this.child,
  });

  /// Arkadaki zeminin rengi.
  final Color color;

  /// Alt kenar da yumuşasın; pencerenin kenarında bitenler için gerekmez.
  final bool bottom;
  final Widget child;

  @override
  State<SoftEdges> createState() => _SoftEdgesState();
}

class _SoftEdgesState extends State<SoftEdges> {
  bool _above = false, _below = false;

  bool _onNotification(Notification notification) {
    final ScrollMetrics metrics;
    switch (notification) {
      case ScrollUpdateNotification(depth: 0):
        metrics = notification.metrics;
      case ScrollMetricsNotification(depth: 0):
        metrics = notification.metrics;
      default:
        return false;
    }
    final above = metrics.extentBefore > 0, below = metrics.extentAfter > 0;
    if (above != _above || below != _below) {
      setState(() {
        _above = above;
        _below = below;
      });
    }
    return false;
  }

  Widget _edge({required bool top, required bool visible}) => Positioned(
    top: top ? 0 : null,
    bottom: top ? null : 0,
    left: 0,
    right: 0,
    height: 16,
    child: IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.of(context, Motion.short),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: top ? Alignment.topCenter : Alignment.bottomCenter,
              end: top ? Alignment.bottomCenter : Alignment.topCenter,
              colors: [widget.color, widget.color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener(
        onNotification: _onNotification,
        child: widget.child,
      ),
      _edge(top: true, visible: _above),
      if (widget.bottom) _edge(top: false, visible: _below),
    ],
  );
}
