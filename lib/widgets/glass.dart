import 'dart:ui';

import 'package:flutter/material.dart';

/// Frosted glass surface: blurred backdrop, a soft white gradient, a thin light rim and a top highlight.
/// [tint] is the base colour of the glass; [opacity] scales how milky it is.
class Glass extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double blur;
  final Color tint;
  final double opacity;
  final EdgeInsetsGeometry? padding;
  final List<BoxShadow> shadows;

  /// How bright the thin rim and the top-edge highlight are.
  final double rim, highlight;
  const Glass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.blur = 24,
    this.tint = Colors.white,
    this.opacity = 0.55,
    this.padding,
    this.shadows = const [],
    this.rim = 0.55,
    this.highlight = 0.12,
  });

  /// Smoked black glass (nav bar, floating bubbles): the page blurs through a dark tint,
  /// with a faint light rim and a soft highlight on the top edge.
  const Glass.dark({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    // A lighter blur keeps scrolling under the bar smooth on every phone
    this.blur = 16,
    this.opacity = 0.5,
    this.padding,
    this.shadows = const [],
  }) : tint = const Color(0xFF0B110D),
       rim = 0.16,
       highlight = 0.10;

  @override
  Widget build(BuildContext context) {
    final surface = _surface();
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: borderRadius, boxShadow: shadows),
      // blur 0 skips the backdrop blur, which is costly on screens that animate (hero, lists)
      child: ClipRRect(
        borderRadius: borderRadius,
        child: blur <= 0
            ? surface
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: surface,
              ),
      ),
    );
  }

  Widget _surface() => Container(
    padding: padding,
    decoration: BoxDecoration(
      borderRadius: borderRadius,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          tint.withValues(alpha: opacity + 0.18),
          tint.withValues(alpha: opacity * 0.6),
        ],
      ),
      border: Border.all(color: Colors.white.withValues(alpha: rim), width: 1),
    ),
    foregroundDecoration: BoxDecoration(
      borderRadius: borderRadius,
      // Light catching the top edge
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.center,
        colors: [
          Colors.white.withValues(alpha: highlight),
          Colors.white.withValues(alpha: 0),
        ],
      ),
    ),
    child: child,
  );
}

/// Round glass icon button with an optional count badge.
class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final int count;
  final double size;
  final Color iconColor;
  final double opacity;
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.count = 0,
    this.size = 44,
    this.iconColor = Colors.white,
    this.opacity = 0.16,
  });

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      backgroundColor: const Color(0xFFB5D334),
      textColor: const Color(0xFF111814),
      offset: const Offset(-2, 2),
      child: Glass(
        opacity: opacity,
        blur: 0,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, color: iconColor, size: size * 0.48),
            ),
          ),
        ),
      ),
    );
  }
}

/// A frosted-glass circle around an icon (no tap handling of its own), for back and close buttons on
/// light screens. Used app-wide through the theme's back/close button builders.
class GlassIconBadge extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;
  const GlassIconBadge(this.icon, {super.key, this.size = 40, this.color = const Color(0xFF111814)});

  @override
  Widget build(BuildContext context) => Glass(
    blur: 14,
    opacity: 0.62,
    rim: 0.95,
    highlight: 0.35,
    shadows: const [BoxShadow(color: Color(0x1A111814), blurRadius: 12, offset: Offset(0, 4))],
    child: SizedBox(
      width: size,
      height: size,
      child: Icon(icon, color: color, size: size * 0.52),
    ),
  );
}

/// Tappable frosted-glass round button (light), e.g. close/cart buttons over a page.
class GlassRoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  const GlassRoundButton({super.key, required this.icon, required this.onTap, this.size = 44});

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: GlassIconBadge(icon, size: size),
  );
}
