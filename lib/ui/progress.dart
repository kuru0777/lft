import 'dart:math';

import 'package:flutter/material.dart';

import 'theme.dart';

/// Dolan kısmı dalgalı ilerleme çubuğu. [value] null ise bekleme hareketi.
class WavyProgress extends StatefulWidget {
  const WavyProgress({super.key, required this.value, this.track});

  final double? value;

  /// Dolmayan kısmın rengi.
  final Color? track;

  @override
  State<WavyProgress> createState() => _WavyProgressState();
}

class _WavyProgressState extends State<WavyProgress>
    with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      // Hareketsizken de bekleme çubuğunda bir parça dolu görünsün.
      _wave
        ..stop()
        ..value = 0.6;
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  Widget _paint(BuildContext context, double? value) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      size: const Size(double.infinity, 14),
      painter: _WavePainter(
        value: value,
        phase: _wave,
        active: scheme.primary,
        track: widget.track ?? scheme.secondaryContainer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: switch (widget.value) {
        // Saniyede on kez gelen değerler arasını doldurur.
        final value? => TweenAnimationBuilder(
          tween: Tween<double>(end: value),
          duration: Motion.of(context, Motion.short),
          builder: (context, value, _) => _paint(context, value),
        ),
        null => _paint(context, null),
      },
    ),
  );
}

class _WavePainter extends CustomPainter {
  const _WavePainter({
    required this.value,
    required this.phase,
    required this.active,
    required this.track,
  }) : super(repaint: phase);

  final double? value;
  final Animation<double> phase;
  final Color active;
  final Color track;

  static const _stroke = 5.0, _height = 3.5, _length = 32.0, _gap = 9.0;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = this.phase.value;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    const left = _stroke / 2;
    final right = size.width - _stroke / 2;
    final width = right - left;
    final y = size.height / 2;

    final double from, to;
    if (value case final v?) {
      from = left;
      to = left + width * v.clamp(0.0, 1.0);
    } else {
      final head = phase * 1.4;
      from = left + width * (head - 0.4).clamp(0.0, 1.0);
      to = left + width * head.clamp(0.0, 1.0);
    }

    paint.color = track;
    if (from - _gap > left) {
      canvas.drawLine(Offset(left, y), Offset(from - _gap, y), paint);
    }
    if (to + _gap < right) {
      canvas.drawLine(Offset(to + _gap, y), Offset(right, y), paint);
    }

    if (to <= from) return;
    paint.color = active;
    // Bir dalga boyundan kısayken dalga değil, eğri bir çizik görünür.
    final height = _height * ((to - from) / _length - 0.5).clamp(0.0, 1.0);
    final path = Path();
    for (var x = from; ; x += 2) {
      final at = min(x, to);
      // Uçlarda dalga düzleşir ki yuvarlak uç çizgide kalsın.
      final edge = min(1.0, min(at - from, to - at) / 10);
      final dy =
          sin((at / _length - phase * 2) * 2 * pi) * height * max(0.0, edge);
      x == from ? path.moveTo(at, y + dy) : path.lineTo(at, y + dy);
      if (at >= to) break;
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.value != value || old.active != active || old.track != track;
}
