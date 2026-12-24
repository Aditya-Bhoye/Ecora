import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import 'common.dart';
import 'glass.dart';
import 'motion.dart';

/// One hero slide. [categorySlug] null opens the whole catalogue. [top]/[bottom] tint the photo
/// and the page header behind it, so the top of Home changes colour with the slide.
class HeroSlide {
  final String badge, headline, subline;
  final IconData icon; // shown until a product photo is available
  final Color top, bottom;
  final String? categorySlug, categoryTitle;
  // Lifestyle photo for the category (assets/hero), used for the photo banners between Home sections
  final String? art;
  const HeroSlide({
    required this.badge,
    required this.headline,
    required this.subline,
    required this.icon,
    required this.top,
    required this.bottom,
    this.categorySlug,
    this.categoryTitle,
    this.art,
  });
}

// Only claims the store backs: offers are computed from real MRP cuts, delivery matches config.dart.
const heroSlides = [
  HeroSlide(
    badge: 'Bamboo essentials',
    headline: 'Plastic-free\nevery day!',
    subline: 'Brushes, boards, trays and more',
    icon: Icons.forest_rounded,
    top: Color(0xFF2E4220),
    bottom: Color(0xFF6E8B35),
    categorySlug: 'bamboo',
    categoryTitle: 'Bamboo Essentials',
    art: 'assets/hero/bamboo.jpg',
  ),
  HeroSlide(
    badge: 'Kitchen & dining',
    headline: 'Cook in clay\nserve in wood',
    subline: 'Kadai, tawa, handi and coconut-shell ware',
    icon: Icons.soup_kitchen_rounded,
    top: Color(0xFF5E2614),
    bottom: Color(0xFFB0602F),
    categorySlug: 'kitchen',
    categoryTitle: 'Kitchen & Dining',
    art: 'assets/hero/kitchen.jpg',
  ),
  HeroSlide(
    badge: 'Personal care',
    headline: 'Pure care\nfrom nature',
    subline: 'Handmade soaps, bars, balms and loofahs',
    icon: Icons.spa_rounded,
    top: Color(0xFF4A2236),
    bottom: Color(0xFF9A5872),
    categorySlug: 'personal-care',
    categoryTitle: 'Personal Care',
    art: 'assets/hero/personal-care.jpg',
  ),
  HeroSlide(
    badge: 'Home cleaning',
    headline: 'Clean home\nzero plastic',
    subline: 'Coir, sisal, soapnut and glass',
    icon: Icons.cleaning_services_rounded,
    top: Color(0xFF0D433C),
    bottom: Color(0xFF2E8270),
    categorySlug: 'cleaning',
    categoryTitle: 'Home Cleaning',
    art: 'assets/hero/cleaning.jpg',
  ),
  HeroSlide(
    badge: 'Fashion',
    headline: 'Wear what\ngrows!',
    subline: 'Khadi, linen, hemp and organic cotton',
    icon: Icons.checkroom_rounded,
    top: Color(0xFF1C2B4A),
    bottom: Color(0xFF46638F),
    categorySlug: 'fashion',
    categoryTitle: 'Fashion & Accessories',
    art: 'assets/hero/fashion.jpg',
  ),
  HeroSlide(
    badge: 'The Ecora promise',
    headline: 'Free delivery\nabove ₹499',
    subline: 'Cash on delivery available',
    icon: Icons.local_shipping_rounded,
    top: Color(0xFF0A3626),
    bottom: Color(0xFF237550),
    art: 'assets/hero/delivery.jpg',
  ),
];

/// A category's signature colour (the deeper and lighter tints of its hero slide), so chips, section
/// headers and cards all match the hero. Categories without a slide get a colour from a fixed set.
(Color, Color) categoryTint(String slug) {
  final slide = heroSlides.where((h) => h.categorySlug == slug).firstOrNull;
  if (slide != null) return (slide.top, slide.bottom);
  const extra = [
    (Color(0xFF5B2A86), Color(0xFF9C6ADE)),
    (Color(0xFF7A3B00), Color(0xFFE08A1E)),
    (Color(0xFF0B4F6C), Color(0xFF1E9BD7)),
    (Color(0xFF6B1E3A), Color(0xFFD63C6B)),
  ];
  return extra[slug.codeUnits.fold<int>(0, (a, b) => a + b) % extra.length];
}

/// What a slide shows from the live catalogue: a photo, the best real discount and the lowest price.
class HeroOffer {
  final String? image;
  final int maxOff;
  final double? fromPrice;
  const HeroOffer({this.image, this.maxOff = 0, this.fromPrice});

  String? get sticker => maxOff >= 10
      ? '$maxOff%\nOFF'
      : fromPrice != null
      ? 'FROM\n${formatPrice(fromPrice!)}'
      : null;
}

/// Colour of the page behind the hero at a (fractional) page position, blended between neighbouring slides.
(Color, Color) heroTintAt(List<HeroSlide> slides, double page) {
  if (slides.isEmpty) return (AppColors.primaryDark, AppColors.primary);
  // The carousel loops, so the page keeps growing; wrap it onto the slide list
  final n = slides.length, f = page.floor();
  final a = slides[f % n], b = slides[(f + 1) % n];
  final t = Curves.easeInOut.transform(page - f);
  return (Color.lerp(a.top, b.top, t)!, Color.lerp(a.bottom, b.bottom, t)!);
}

/// Full-width hero: photo slides with a slow zoom, parallax on swipe, a glass caption and a progress indicator.
/// [page] reports the live scroll position so the header can follow the slide colours.
class HeroCarousel extends StatefulWidget {
  final List<HeroSlide> slides;
  final Map<String?, HeroOffer> offers;
  final ValueNotifier<double> page;
  final void Function(HeroSlide) onTap;
  const HeroCarousel({super.key, required this.slides, required this.offers, required this.page, required this.onTap});

  static const slideDuration = Duration(milliseconds: 5200);

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel> with SingleTickerProviderStateMixin {
  // Endless loop: start far from page 0 so it can be swiped either way, and always move forward
  static const _start = 6000;
  late final _controller = PageController(initialPage: _start - _start % widget.slides.length);
  late final AnimationController _progress = AnimationController(vsync: this, duration: HeroCarousel.slideDuration)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && _controller.hasClients && widget.slides.length > 1) {
        _controller.animateToPage(_raw + 1, duration: const Duration(milliseconds: 900), curve: Curves.easeInOutCubic);
      }
    });
  late int _raw = _controller.initialPage;
  int get _index => _raw % widget.slides.length;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => widget.page.value = (_controller.page ?? _raw.toDouble()) - _controller.initialPage);
    _progress.forward();
  }

  // Decode the banner photos up front so they never pop in while scrolling Home
  var _precached = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    for (final s in widget.slides) {
      if (s.art != null) precacheImage(AssetImage(s.art!), context);
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final height = (width * 0.92).clamp(300.0, 420.0);
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: NotificationListener<ScrollNotification>(
                  // Hold the timer while a finger is on the hero, restart it when the swipe ends
                  onNotification: (n) {
                    if (n is ScrollStartNotification && n.dragDetails != null) _progress.stop();
                    if (n is ScrollEndNotification && !_progress.isAnimating) _progress.forward(from: 0);
                    return false;
                  },
                  child: PageView.builder(
                    controller: _controller,
                    onPageChanged: (i) {
                      setState(() => _raw = i);
                      _progress.forward(from: 0);
                    },
                    itemBuilder: (_, i) {
                      final slide = widget.slides[i % widget.slides.length];
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        // The slide builds its photo, text and glass once; only the transforms that
                        // follow the swipe and the zoom update per frame, so nothing is rebuilt.
                        child: _Slide(
                          slide: slide,
                          offer: widget.offers[slide.categorySlug] ?? const HeroOffer(),
                          controller: _controller,
                          index: i,
                          fallbackPage: _raw.toDouble(),
                          zoom: _progress,
                          current: i == _raw,
                          onTap: () => widget.onTap(slide),
                        ),
                      );
                    },
                  ),
                ),
              ),
              // Slide progress sits inside the hero, so nothing separates it from the page below
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: IgnorePointer(
                  // Only the active dot's fill follows the timer; the row itself is not rebuilt per frame
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < widget.slides.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 450),
                          curve: Curves.easeOutCubic,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _index ? 26 : 5,
                          height: 5,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(4)),
                          child: i == _index
                              ? AnimatedBuilder(
                                  animation: _progress,
                                  child: const DecoratedBox(decoration: BoxDecoration(color: Colors.white)),
                                  builder: (_, child) => FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: _progress.value,
                                    child: child,
                                  ),
                                )
                              : null,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Slide extends StatelessWidget {
  final HeroSlide slide;
  final HeroOffer offer;
  final PageController controller;
  final int index; // this page's place in the endless PageView
  final double fallbackPage; // used until the controller has dimensions
  final Animation<double> zoom; // 0..1 over the time the slide is shown
  final bool current; // only the slide on screen zooms
  final VoidCallback onTap;
  const _Slide({
    required this.slide,
    required this.offer,
    required this.controller,
    required this.index,
    required this.fallbackPage,
    required this.zoom,
    required this.current,
    required this.onTap,
  });

  /// 0 = centred, ±1 = one page away.
  double get _delta {
    final page = controller.hasClients && controller.position.haveDimensions ? controller.page! : fallbackPage;
    return page - index;
  }

  @override
  Widget build(BuildContext context) {
    final sticker = offer.sticker;
    return GestureDetector(
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          boxShadow: [BoxShadow(color: slide.top.withValues(alpha: 0.35), blurRadius: 30, offset: const Offset(0, 14))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: LayoutBuilder(
            builder: (context, c) => Stack(
              fit: StackFit.expand,
              children: [
                // Photo, wider than the card so it can drift (parallax) and slowly zoom (Ken Burns).
                // The photo itself is built once and reused; only the transforms above it move.
                ColoredBox(color: slide.top),
                AnimatedBuilder(
                  // Only the slide on screen zooms, so the others follow the swipe alone
                  animation: current ? Listenable.merge([controller, zoom]) : controller,
                  child: OverflowBox(
                    maxWidth: c.maxWidth * 1.4,
                    minWidth: c.maxWidth * 1.4,
                    child: offer.image == null
                        ? DecoratedBox(
                            decoration: BoxDecoration(gradient: LinearGradient(colors: [slide.top, slide.bottom])),
                            child: Align(
                              alignment: const Alignment(0.45, -0.25),
                              child: Icon(slide.icon, size: 150, color: Colors.white.withValues(alpha: 0.14)),
                            ),
                          )
                        : NetImage(offer.image, width: c.maxWidth * 1.4, height: c.maxHeight),
                  ),
                  builder: (_, child) => Transform.translate(
                    offset: Offset(-_delta * c.maxWidth * 0.32, 0),
                    child: Transform.scale(
                      scale: 1.04 + 0.07 * Curves.easeOut.transform(current ? zoom.value : 0),
                      child: child,
                    ),
                  ),
                ),
                // Colour wash: keeps text readable and ties the photo to the header colour
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.38, 1],
                      colors: [slide.top.withValues(alpha: 0.30), slide.top.withValues(alpha: 0.05), slide.top.withValues(alpha: 0.94)],
                    ),
                  ),
                ),
                const RepaintBoundary(child: CustomPaint(painter: _HalftonePainter())),
                AnimatedBuilder(
                  animation: controller,
                  // Raster-cached, so fading and sliding it never re-draws the text
                  child: RepaintBoundary(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Glass(
                                opacity: 0.18,
                                blur: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                child: Text(
                                  slide.badge.toUpperCase(),
                                  style: const TextStyle(fontSize: 10.5, letterSpacing: 1.1, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                              ),
                              const Spacer(),
                              if (sticker != null)
                                AnimatedBuilder(
                                  animation: controller,
                                  child: SizedBox(
                                    width: 82,
                                    height: 82,
                                    child: CustomPaint(
                                      painter: const _StarburstPainter(),
                                      child: Center(
                                        child: Text(
                                          sticker,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontFamily: 'LuckiestGuy',
                                            fontSize: 15,
                                            height: 1.0,
                                            color: AppColors.ink,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  builder: (_, child) => Transform.rotate(angle: 0.2 - _delta * 0.8, child: child),
                                ),
                            ],
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              slide.headline,
                              style: const TextStyle(
                                fontSize: 30,
                                height: 1.08,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.8,
                                shadows: [Shadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 4))],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Glass(
                            opacity: 0.16,
                            blur: 0,
                            borderRadius: BorderRadius.circular(22),
                            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    slide.subline,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, height: 1.3, color: Colors.white.withValues(alpha: 0.92), fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Shop now',
                                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: slide.top),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(Icons.arrow_forward_rounded, size: 16, color: slide.top),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  builder: (_, child) {
                    final delta = _delta;
                    return Opacity(
                      opacity: (1 - delta.abs() * 1.4).clamp(0.0, 1.0),
                      child: Transform.translate(offset: Offset(delta * -60, 0), child: child),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lime starburst with an ink rim, for offer stickers.
class _StarburstPainter extends CustomPainter {
  const _StarburstPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    const points = 14;
    final path = Path();
    for (var i = 0; i < points * 2; i++) {
      final a = i * math.pi / points - math.pi / 2;
      final rr = i.isEven ? r : r * 0.8;
      final pt = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    canvas.drawPath(path.shift(const Offset(3, 4)), Paint()..color = AppColors.ink);
    canvas.drawPath(path, Paint()..color = AppColors.lime);
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Pop-art halftone dots fading in from the top-right corner.
class _HalftonePainter extends CustomPainter {
  const _HalftonePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.16);
    const step = 13.0;
    final corner = Offset(size.width, 0);
    final reach = size.width * 0.55;
    for (var y = step / 2; y < size.height * 0.6; y += step) {
      for (var x = size.width * 0.35; x < size.width; x += step) {
        final d = (Offset(x, y) - corner).distance;
        if (d > reach) continue;
        canvas.drawCircle(Offset(x, y), 3.2 * (1 - d / reach), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Full-width photo banner placed between Home sections: the slide's lifestyle photo with its colour
/// washing in from the left, the slide's badge and headline, and a "Shop now" pill.
class ArtBanner extends StatelessWidget {
  final HeroSlide slide;
  final VoidCallback onTap;
  const ArtBanner({super.key, required this.slide, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [BoxShadow(color: slide.top.withValues(alpha: 0.28), blurRadius: 26, offset: const Offset(0, 12))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: slide.top),
                Image.asset(slide.art!, fit: BoxFit.cover, alignment: Alignment.centerRight, gaplessPlayback: true),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: const [0, 0.42, 0.75],
                      colors: [slide.top.withValues(alpha: 0.92), slide.top.withValues(alpha: 0.55), slide.top.withValues(alpha: 0)],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Glass(
                        opacity: 0.18,
                        blur: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: Text(
                          slide.badge.toUpperCase(),
                          style: const TextStyle(fontSize: 10.5, letterSpacing: 0.8, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        slide.headline,
                        maxLines: 2,
                        style: const TextStyle(
                          fontSize: 24,
                          height: 1.08,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.5,
                          shadows: [Shadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 3))],
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: 210,
                        child: Text(
                          slide.subline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.9)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          slide.categorySlug == null ? 'Start shopping  ›' : 'Shop now  ›',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
