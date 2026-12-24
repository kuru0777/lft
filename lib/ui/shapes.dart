import 'dart:math';

import 'package:flutter/material.dart';

import '../core/language.dart';
import 'theme.dart';

/// Kenarı dalgalı yuvarlak: [petals] çıkıntı sayısı, [depth] derinliği.
/// Animasyonda her karede çizildiği için yolu bir kez hesaplanır.
class PetalPainter extends CustomPainter {
  PetalPainter({
    required this.petals,
    required this.depth,
    required this.color,
  });

  final int petals;
  final double depth;
  final Color color;

  static final Map<(int, double, Size), Path> _paths = {};

  static Path _path(int petals, double depth, Size size) {
    const steps = 180;
    final path = Path();
    for (var i = 0; i < steps; i++) {
      final angle = i * 2 * pi / steps;
      final r = 1 - depth * (1 - cos(petals * angle)) / 2;
      final x = size.width / 2 * (1 + r * sin(angle));
      final y = size.height / 2 * (1 - r * cos(angle));
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    _paths[(petals, depth, size)] ??= _path(petals, depth, size),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(PetalPainter old) =>
      old.color != color || old.petals != petals || old.depth != depth;
}

/// Cihazın kimliğinden türeyen şekil; her cihaz hep aynı şekille görünür.
class DeviceShape extends StatefulWidget {
  const DeviceShape({
    super.key,
    required this.deviceId,
    required this.platform,
    required this.size,
    this.highlighted = false,
    this.busy = false,
  });

  final String deviceId;
  final String platform;
  final double size;

  /// Gönderilecek bir şey seçiliyken şekil öne çıkar.
  final bool highlighted;

  /// Bu cihazla aktarım sürerken şekil döner.
  final bool busy;

  @override
  State<DeviceShape> createState() => _DeviceShapeState();
}

class _DeviceShapeState extends State<DeviceShape>
    with SingleTickerProviderStateMixin {
  static const _forms = [(4, 0.24), (6, 0.17), (8, 0.13), (9, 0.11), (12, 0.1)];

  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  // String.hashCode oturumlar arasında sabit değil; kendi toplamımız sabit.
  late final int _seed = widget.deviceId.codeUnits.fold(
    7,
    (h, c) => (h * 31 + c) & 0xffff,
  );
  late final (int, double) _form = _forms[_seed % _forms.length];

  bool _spinning = false;

  void _update() {
    final spin = widget.busy && !MediaQuery.disableAnimationsOf(context);
    if (spin == _spinning) return;
    _spinning = spin;
    if (spin) {
      _spin.repeat();
      return;
    }
    // Yarım kalmasın: bir sonraki çıkıntıya kadar dönüp aynı görünümde durur.
    final (petals, _) = _form;
    _spin
        .animateTo(
          min(1, (_spin.value * petals).ceil() / petals),
          duration: Motion.of(context, Motion.long),
          curve: Easing.emphasizedDecelerate,
        )
        .then((_) {
          if (mounted && !_spinning) _spin.value = 0;
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(DeviceShape oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (petals, depth) = _form;
    final (background, foreground) = widget.highlighted || widget.busy
        ? (scheme.primary, scheme.onPrimary)
        : _seed ~/ _forms.length % 2 == 0
        ? scheme.received
        : (scheme.primaryContainer, scheme.onPrimaryContainer);
    final (icon, label) = switch (widget.platform) {
      'android' || 'ios' => (Icons.smartphone_rounded, tr('Telefon', 'Phone')),
      'windows' => (
        Icons.desktop_windows_rounded,
        tr('Bilgisayar', 'Computer'),
      ),
      _ => (Icons.laptop_rounded, tr('Bilgisayar', 'Computer')),
    };
    final duration = Motion.of(context, Motion.medium);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RotationTransition(
              turns: _spin,
              child: TweenAnimationBuilder(
                tween: ColorTween(end: background),
                duration: duration,
                builder: (context, color, _) => CustomPaint(
                  painter: PetalPainter(
                    petals: petals,
                    depth: depth,
                    color: color!,
                  ),
                ),
              ),
            ),
            TweenAnimationBuilder(
              tween: ColorTween(end: foreground),
              duration: duration,
              builder: (context, color, _) => Icon(
                icon,
                size: widget.size * 0.42,
                color: color,
                semanticLabel: label,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
