import 'dart:math';

import 'package:flutter/material.dart';

import 'theme.dart';

/// LFT simgesi: ortadan ayrılmış bir daire, yarımlar birbirinin üstünden kayar.
/// Oranlar design/icons/make_icon.py ile aynıdır.
class LftMark extends StatelessWidget {
  const LftMark({
    super.key,
    required this.size,
    required this.left,
    required this.right,
    this.slide = 1,
  });

  final double size;
  final Color left;
  final Color right;

  /// 0 iken yarımlar birleşip daire olur, 1 iken simgedeki yerlerindedir.
  final double slide;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _MarkPainter(left, right, slide),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.left, this.right, this.slide);

  final Color left;
  final Color right;
  final double slide;

  static const _corner = 0.15, _shift = 0.36, _gap = 0.13;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / (2 * (1 + _shift));
    canvas.translate(size.width / 2, size.height / 2);
    final half = _half(radius);
    final shift = _shift * radius * slide;
    canvas.save();
    canvas.translate(_gap * radius / 2, -shift);
    canvas.drawPath(half, Paint()..color = right);
    canvas.restore();
    canvas.scale(-1, 1);
    canvas.translate(_gap * radius / 2, shift);
    canvas.drawPath(half, Paint()..color = left);
  }

  /// Düz kenarı solda, köşeleri yumuşatılmış yarım daire.
  static Path _half(double radius) {
    final q = _corner * radius;
    final edge = sqrt(pow(radius - q, 2) - q * q);
    final reach = radius / (radius - q);
    final small = Radius.circular(q), large = Radius.circular(radius);
    return Path()
      ..moveTo(0, -edge)
      ..lineTo(0, edge)
      ..arcToPoint(
        Offset(q * reach, edge * reach),
        radius: small,
        clockwise: false,
      )
      ..arcToPoint(
        Offset(q * reach, -edge * reach),
        radius: large,
        clockwise: false,
      )
      ..arcToPoint(Offset(0, -edge), radius: small, clockwise: false)
      ..close();
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.slide != slide || old.left != left || old.right != right;
}

/// Cihaz aranırken yarımları gidip gelen simge.
class SearchingMark extends StatefulWidget {
  const SearchingMark({super.key, required this.size});

  final double size;

  @override
  State<SearchingMark> createState() => _SearchingMarkState();
}

class _SearchingMarkState extends State<SearchingMark>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
    } else if (!_motion.isAnimating) {
      _motion.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _motion,
      builder: (context, _) => LftMark(
        size: widget.size,
        left: scheme.primary,
        right: scheme.peach,
        slide: 2 * Curves.easeInOutCubicEmphasized.transform(_motion.value) - 1,
      ),
    );
  }
}
