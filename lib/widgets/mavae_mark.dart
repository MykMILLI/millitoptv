import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Mavae's signature mark: a glass globe of teal, blue and violet light with a
/// glowing cube at its heart (the same face she shows in Home Hub).
///
/// Set [animate] for a slow turn of the cube; the static mark suits buttons
/// and list icons.
class MavaeMark extends StatefulWidget {
  const MavaeMark({super.key, this.size = 24, this.animate = false});

  final double size;
  final bool animate;

  @override
  State<MavaeMark> createState() => _MavaeMarkState();
}

class _MavaeMarkState extends State<MavaeMark>
    with SingleTickerProviderStateMixin {
  AnimationController? _spin;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(MavaeMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) _sync();
  }

  void _sync() {
    if (widget.animate && _spin == null) {
      _spin = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 14),
      )..repeat();
    } else if (!widget.animate && _spin != null) {
      _spin!.dispose();
      _spin = null;
    }
  }

  @override
  void dispose() {
    _spin?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spin = _spin;
    final mark = Semantics(
      label: 'Mavae',
      image: true,
      child: SizedBox.square(dimension: widget.size),
    );
    if (spin == null) {
      return CustomPaint(painter: const _MavaePainter(0.6), child: mark);
    }
    return AnimatedBuilder(
      animation: spin,
      builder: (_, child) => CustomPaint(
        painter: _MavaePainter(0.6 + spin.value * math.pi * 2),
        child: child,
      ),
      child: mark,
    );
  }
}

class _MavaePainter extends CustomPainter {
  const _MavaePainter(this.turn);

  final double turn;

  static const _teal = Color(0xFF6EEDE0);
  static const _blue = Color(0xFF58A8F6);
  static const _violet = Color(0xFF9660FF);

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final center = size.center(Offset.zero);
    final r = s / 2;

    // The glass globe, lit from inside.
    final globe = Rect.fromCircle(center: center, radius: r * 0.96);
    canvas.drawCircle(
      center,
      r * 0.96,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.15, -0.2),
          radius: 0.95,
          colors: [Color(0xFF1B2B5C), Color(0xFF14123A), Color(0xFF0A0A20)],
          stops: [0, 0.65, 1],
        ).createShader(globe),
    );
    // Plasma glow around the core.
    canvas.drawCircle(
      center,
      r * 0.8,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _teal.withAlpha(150),
            _blue.withAlpha(90),
            _violet.withAlpha(50),
            _violet.withAlpha(0),
          ],
          stops: const [0, 0.35, 0.7, 1],
        ).createShader(Rect.fromCircle(center: center, radius: r * 0.8)),
    );
    // The glass rim and a highlight.
    canvas.drawCircle(
      center,
      r * 0.93,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, s * 0.045)
        ..shader = const SweepGradient(
          colors: [_teal, _blue, _violet, _blue, _teal],
        ).createShader(globe),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r * 0.78),
      math.pi * 1.1,
      math.pi * 0.45,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(0.8, s * 0.035)
        ..color = Colors.white.withAlpha(90),
    );

    // The cube: a wireframe turned on two axes, projected flat.
    final half = r * 0.3;
    final cosY = math.cos(turn), sinY = math.sin(turn);
    const tilt = 0.62;
    final cosX = math.cos(tilt), sinX = math.sin(tilt);
    Offset project(double x, double y, double z) {
      final x1 = x * cosY + z * sinY;
      final z1 = -x * sinY + z * cosY;
      final y1 = y * cosX - z1 * sinX;
      return center + Offset(x1 * half, y1 * half);
    }

    const corners = [
      [-1.0, -1.0, -1.0],
      [1.0, -1.0, -1.0],
      [1.0, 1.0, -1.0],
      [-1.0, 1.0, -1.0],
      [-1.0, -1.0, 1.0],
      [1.0, -1.0, 1.0],
      [1.0, 1.0, 1.0],
      [-1.0, 1.0, 1.0],
    ];
    final points = [for (final c in corners) project(c[0], c[1], c[2])];
    const edges = [
      [0, 1],
      [1, 2],
      [2, 3],
      [3, 0],
      [4, 5],
      [5, 6],
      [6, 7],
      [7, 4],
      [0, 4],
      [1, 5],
      [2, 6],
      [3, 7],
    ];
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.6, s * 0.09)
      ..color = _teal.withAlpha(70)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(1, s * 0.04));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(0.9, s * 0.045)
      ..color = const Color(0xFFEBFAFF);
    for (final edge in edges) {
      canvas.drawLine(points[edge[0]], points[edge[1]], glow);
    }
    for (final edge in edges) {
      canvas.drawLine(points[edge[0]], points[edge[1]], line);
    }
    // A bright heart in the cube.
    canvas.drawCircle(
      center,
      math.max(1, s * 0.05),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_MavaePainter oldDelegate) => oldDelegate.turn != turn;
}
