import 'dart:async';

import 'package:flutter/material.dart';

/// Fades and lifts its child in once, when it first scrolls into view (or straight away when it is
/// already on screen). [index] staggers items in a list.
class FadeSlideIn extends StatelessWidget {
  final Widget child;
  final int index;
  final double offset;
  const FadeSlideIn({super.key, required this.child, this.index = 0, this.offset = 18});

  @override
  Widget build(BuildContext context) => _Reveal(index: index, launch: false, offset: offset, child: child);
}

/// The bolder entrance for product and video cards: as a card scrolls into view it launches up from
/// below, growing from a slight tilt with a springy overshoot. Works in vertical lists, horizontal rails
/// and grids alike. [index] staggers neighbours so a row cascades in.
class LaunchIn extends StatelessWidget {
  final Widget child;
  final int index;
  const LaunchIn({super.key, required this.child, this.index = 0});

  @override
  Widget build(BuildContext context) => _Reveal(index: index, launch: true, offset: 56, child: child);
}

class _Reveal extends StatefulWidget {
  final Widget child;
  final int index;
  final bool launch;
  final double offset;
  const _Reveal({required this.child, required this.index, required this.launch, required this.offset});

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: widget.launch ? 760 : 520),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _c,
    curve: Interval(0, widget.launch ? 0.55 : 1, curve: Curves.easeOut),
  );
  late final Animation<double> _move = CurvedAnimation(parent: _c, curve: widget.launch ? Curves.easeOutBack : Curves.easeOutCubic);
  final _positions = <ScrollPosition>[];
  bool _shown = false, _queued = false;
  Timer? _delay, _retry;
  Animation<double>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown) return;
    _detach();
    // Every scrolling list around this widget (e.g. a sideways rail inside the page) can bring it into view
    BuildContext? ctx = context;
    while (ctx != null) {
      final scrollable = Scrollable.maybeOf(ctx);
      if (scrollable == null) break;
      _positions.add(scrollable.position..addListener(_schedule));
      ctx = scrollable.context;
    }
    // Pages and sheets that slide in move their content without any scrolling: also check when the
    // page's opening animation ends, and a few times while things settle
    _route?.removeStatusListener(_onRoute);
    _route = ModalRoute.of(context)?.animation?..addStatusListener(_onRoute);
    _retry?.cancel();
    var tries = 0;
    _retry = Timer.periodic(const Duration(milliseconds: 120), (t) {
      if (_shown || ++tries > 12) return t.cancel();
      _check();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _onRoute(AnimationStatus status) {
    if (status == AnimationStatus.completed) _check();
  }

  void _detach() {
    for (final p in _positions) {
      p.removeListener(_schedule);
    }
    _positions.clear();
  }

  /// A fling fires many scroll notifications per frame; this folds them into one visibility test
  /// per frame, so a list of cards waiting to appear costs one check each while it scrolls.
  void _schedule() {
    if (_shown || _queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      _check();
    });
  }

  void _check() {
    if (_shown || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final screen = MediaQuery.sizeOf(context);
    if (rect.bottom < 0 || rect.top > screen.height * 0.97 || rect.right < 0 || rect.left > screen.width) return;
    _shown = true;
    _detach();
    _retry?.cancel();
    _route?.removeStatusListener(_onRoute);
    _delay = Timer(Duration(milliseconds: widget.index.clamp(0, 6) * (widget.launch ? 80 : 70)), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _retry?.cancel();
    _route?.removeStatusListener(_onRoute);
    _detach();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // FadeTransition fades on the compositor instead of cutting an off-screen layer every frame
    // (which is what a plain Opacity costs), and the boundary below keeps the card's drawing
    // cached while it moves, so a reveal only re-composites it.
    return FadeTransition(
      opacity: _fade,
      child: AnimatedBuilder(
        animation: _move,
        child: RepaintBoundary(child: widget.child),
        builder: (context, child) {
          final m = _move.value;
          final dy = (1 - m) * widget.offset;
          if (!widget.launch) return Transform.translate(offset: Offset(0, dy), child: child);
          // The tilt and the growth share the card's centre, so one matrix does the work of
          // three nested transforms
          final s = 0.82 + 0.18 * m;
          final matrix = Matrix4.translationValues(0, dy, 0)
            ..rotateZ((1 - m) * -0.05)
            ..multiply(Matrix4.diagonal3Values(s, s, 1));
          return Transform(transform: matrix, alignment: Alignment.center, child: child);
        },
      ),
    );
  }
}

/// Shrinks slightly while pressed, then springs back: a soft, tactile tap for cards and buttons.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final double scale;
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.97});

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => _set(true),
      onTapUp: widget.onTap == null ? null : (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 90 : 260),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// Smoothly swaps what sits in one spot of a list when the list is re-ordered (e.g. after the taste
/// scan): the old child fades and sinks slightly while the new one fades in and lifts into place.
/// Children are told apart by their [Widget.key]; [index] staggers the swaps so they cascade along
/// the list. The first build shows the child as is.
///
/// Everything runs on transitions driven by one controller, so a swap never rebuilds widgets per frame.
class RankSwap extends StatefulWidget {
  final Widget child;
  final int index;
  const RankSwap({super.key, required this.child, this.index = 0});

  @override
  State<RankSwap> createState() => _RankSwapState();
}

class _RankSwapState extends State<RankSwap> with SingleTickerProviderStateMixin {
  static const _swap = 700, _step = 65; // ms

  late final AnimationController _c = AnimationController(vsync: this, value: 1);
  Widget? _old;
  late Animation<double> _out, _in;

  @override
  void initState() {
    super.initState();
    _curves(0);
  }

  /// Old leaves during the first 55% of its window, new arrives from 30% to the end (they overlap).
  void _curves(int delayMs) {
    final total = (_swap + delayMs).toDouble();
    final d = delayMs / total;
    final w = _swap / total;
    _out = CurvedAnimation(
      parent: _c,
      curve: Interval(d, d + w * 0.55, curve: Curves.easeInOutSine),
    );
    _in = CurvedAnimation(
      parent: _c,
      curve: Interval(d + w * 0.3, 1, curve: Curves.easeOutCubic),
    );
    _c.duration = Duration(milliseconds: total.round());
  }

  @override
  void didUpdateWidget(RankSwap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child.key == widget.child.key) return;
    _old = _c.isAnimating ? _old : oldWidget.child;
    _curves(_step * widget.index.clamp(0, 8));
    _c.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted) setState(() => _old = null);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Same structure before, during and after a swap (keyed), so the card is never rebuilt from scratch
    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (_old != null)
          FadeTransition(
            key: const ValueKey('old'),
            opacity: ReverseAnimation(_out),
            child: SlideTransition(
              position: Tween(begin: Offset.zero, end: const Offset(0, 0.025)).animate(_out),
              child: ScaleTransition(scale: Tween(begin: 1.0, end: 0.97).animate(_out), child: _old),
            ),
          ),
        FadeTransition(
          key: const ValueKey('current'),
          opacity: _in,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.035), end: Offset.zero).animate(_in),
            child: ScaleTransition(scale: Tween(begin: 0.965, end: 1.0).animate(_in), child: widget.child),
          ),
        ),
      ],
    );
  }
}
