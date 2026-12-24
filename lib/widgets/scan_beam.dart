import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/personalization_provider.dart';

/// Turns the personalisation scan off for everything below it (used on the bag and checkout pages).
class ScanScope extends InheritedWidget {
  final bool enabled;
  const ScanScope({super.key, required this.enabled, required super.child});

  static bool enabledOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ScanScope>()?.enabled ?? true;

  @override
  bool updateShouldNotify(ScanScope old) => old.enabled != enabled;
}

/// A scanning wave over [child]: a wavy front moves from the top of the card to the bottom, coloured at
/// the front and fading away upwards behind it. The wave's shape and colour are random for every card
/// and re-drawn on every sweep, and a sweep that has started always reaches the bottom.
///
/// It plays while the buyer's taste is re-read after a bag or wishlist change (cards lower on the
/// screen start a moment later, so it washes down the page), and while [hold] is true (long-press).
///
/// Built for smoothness: the painter repaints straight from the animation (no widget rebuilds per
/// frame), draws in a single pass without off-screen layers, and its colours are fixed per sweep.
class ScanBeam extends StatefulWidget {
  final Widget child;
  final double radius;
  final ValueListenable<bool>? hold;
  const ScanBeam({super.key, required this.child, this.radius = 24, this.hold});

  @override
  State<ScanBeam> createState() => _ScanBeamState();
}

class _ScanBeamState extends State<ScanBeam> with SingleTickerProviderStateMixin {
  static final _random = math.Random();
  static const _sweep = Duration(milliseconds: 1900);

  late final AnimationController _c = AnimationController(vsync: this, duration: _sweep)..addStatusListener(_onStatus);
  late final _state = _SweepState(_Scan.random(_random));
  bool _scanning = false; // personalisation scan (from the provider)
  bool _running = false;
  Timer? _start;

  bool get _held => widget.hold?.value ?? false;

  @override
  void initState() {
    super.initState();
    widget.hold?.addListener(_onHold);
  }

  @override
  void didUpdateWidget(ScanBeam old) {
    super.didUpdateWidget(old);
    if (old.hold != widget.hold) {
      old.hold?.removeListener(_onHold);
      widget.hold?.addListener(_onHold);
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if (_scanning || _held) {
      _next(); // still going: another pass with a new wave
    } else {
      setState(() => _running = false);
    }
  }

  void _onHold() {
    if (_held) _begin();
  }

  void _next() {
    _state
      ..scan = _Scan.random(_random)
      ..cycle += 1;
    _c.forward(from: 0);
  }

  void _begin() {
    if (!mounted || (!_scanning && !_held)) return;
    if (!_running) setState(() => _running = true);
    if (!_c.isAnimating) _next();
  }

  void _setScanning(bool scanning) {
    if (scanning == _scanning) return;
    _scanning = scanning;
    _start?.cancel();
    if (!scanning) return; // the running sweep reaches the bottom, then stops
    // Stagger by position on screen so the scan washes down the page
    final box = context.findRenderObject() as RenderBox?;
    final size = MediaQuery.sizeOf(context);
    var delay = 0.0;
    if (box != null && box.hasSize && box.attached) {
      final pos = box.localToGlobal(Offset.zero);
      delay = ((pos.dy / size.height) + (pos.dx / size.width) * 0.2).clamp(0.0, 1.2);
    }
    _start = Timer(Duration(milliseconds: (delay * 340).round() + _random.nextInt(80)), _begin);
  }

  @override
  void dispose() {
    widget.hold?.removeListener(_onHold);
    _start?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scanning = ScanScope.enabledOf(context) && context.select<PersonalizationProvider, bool>((p) => p.scanning);
    if (scanning != _scanning) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _setScanning(scanning) : null);
    return Stack(
      children: [
        widget.child,
        if (_running)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(child: CustomPaint(willChange: true, painter: _ScanPainter(_c, _state, widget.radius))),
            ),
          ),
      ],
    );
  }
}

/// What the painter needs that changes between sweeps (kept outside the painter so it is not rebuilt).
class _SweepState {
  _Scan scan;
  int cycle = 0;
  _SweepState(this.scan);
}

/// One sweep's random wave: three sine parts with their own frequency, phase, drift speed and height,
/// plus its colours (worked out once, not every frame).
class _Scan {
  final List<(double freq, double phase, double speed, double amp)> wave;
  final List<Color> colours; // from the faint top of the trail down to the front
  const _Scan(this.wave, this.colours);

  factory _Scan.random(math.Random r) {
    double rnd(double a, double b) => a + r.nextDouble() * (b - a);
    final hue = rnd(0, 360);
    final spread = rnd(40, 90) * (r.nextBool() ? 1 : -1);
    Color c(double dh, double s) => HSVColor.fromAHSV(1, (hue + dh) % 360, s, 1).toColor();
    return _Scan(
      [for (var i = 0; i < 3; i++) (rnd(0.012, 0.028) * (i + 1), rnd(0, math.pi * 2), rnd(1.2, 3.2) * (r.nextBool() ? 1 : -1), (9 - i * 3) * rnd(0.6, 1.2))],
      [c(spread, 0.35), c(spread * 0.5, 0.45), c(0, 0.55)],
    );
  }

  double edge(double x, double time, double swell) {
    var y = 0.0;
    for (final (f, p, s, a) in wave) {
      y += a * math.sin(x * f + p + time * s);
    }
    return y * swell;
  }
}

double _smooth(double a, double b, double x) {
  final k = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return k * k * (3 - 2 * k);
}

/// Just the scan: a wavy front moving from the top of the card to the bottom, coloured at the front and
/// fading away upwards. One path, one gradient, no layers.
class _ScanPainter extends CustomPainter {
  final AnimationController anim;
  final _SweepState state;
  final double radius;
  _ScanPainter(this.anim, this.state, this.radius) : super(repaint: anim);

  final _path = Path();
  final _paint = Paint()..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value;
    final scan = state.scan;
    // The colour eases in as the wave enters and out as it leaves, so a sweep never pops
    final presence = _smooth(0, 0.2, t) * (1 - _smooth(0.78, 1, t));
    if (presence <= 0.002) return;
    final time = (state.cycle + t) * 1.9;
    final swell = 0.5 + 0.6 * math.sin(math.pi * t); // the wave is liveliest mid-card
    const reach = 24.0;
    final front = -reach + Curves.easeInOutCubic.transform(t) * (size.height + 2 * reach);
    final trail = math.min(size.height * 0.5, 120.0);

    // The wavy front as one smooth curve, closed over the area above it
    _path.reset();
    const step = 14.0;
    var px = -step, py = front + scan.edge(px, time, swell);
    _path.moveTo(px, py);
    for (var x = 0.0; x <= size.width + step; x += step) {
      final y = front + scan.edge(x, time, swell);
      _path.quadraticBezierTo(px, py, (px + x) / 2, (py + y) / 2);
      px = x;
      py = y;
    }
    _path
      ..lineTo(px, py)
      ..lineTo(px, front - trail - reach)
      ..lineTo(-step, front - trail - reach)
      ..close();

    // Strong colour at the front, fading to nothing above it
    final a = presence;
    _paint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        scan.colours[0].withValues(alpha: 0),
        scan.colours[0].withValues(alpha: 0.10 * a),
        scan.colours[1].withValues(alpha: 0.28 * a),
        scan.colours[2].withValues(alpha: 0.62 * a),
      ],
      stops: const [0, 0.4, 0.75, 1],
    ).createShader(Rect.fromLTRB(0, front - trail, size.width, front + reach));

    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    canvas.drawPath(_path, _paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScanPainter old) => old.anim != anim || old.state != state || old.radius != radius;
}
