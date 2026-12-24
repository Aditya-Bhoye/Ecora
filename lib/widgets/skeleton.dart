import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Runs one shimmer sweep for every [Bone] below it, so all placeholders pulse together.
class Shimmer extends StatefulWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      // Cached, so the sweep re-composites the placeholders instead of re-drawing them every frame
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (rect) {
          final x = -1.5 + 3 * _c.value;
          return LinearGradient(
            begin: Alignment(x - 1, -0.3),
            end: Alignment(x + 1, 0.3),
            colors: const [Color(0xFFE6EBE2), Color(0xFFF7F9F4), Color(0xFFE6EBE2)],
            stops: const [0.35, 0.5, 0.65],
          ).createShader(rect);
        },
        child: child,
      ),
    );
  }
}

/// A grey placeholder block (inside a [Shimmer]).
class Bone extends StatelessWidget {
  final double? width, height;
  final double radius;
  const Bone({super.key, this.width, this.height, this.radius = 12});

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: const Color(0xFFE6EBE2), borderRadius: BorderRadius.circular(radius)),
  );
}

/// Placeholder in the shape of a product card.
class CardBone extends StatelessWidget {
  final double width;
  const CardBone({super.key, required this.width});

  @override
  Widget build(BuildContext context) {
    final img = width - 16;
    return Container(
      width: width,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Bone(width: img, height: img, radius: 18),
          const SizedBox(height: 10),
          Bone(width: img * 0.9, height: 12),
          const SizedBox(height: 6),
          Bone(width: img * 0.6, height: 12),
          const SizedBox(height: 10),
          Bone(width: img * 0.45, height: 10),
          const SizedBox(height: 14),
          Row(
            children: [
              Bone(width: img * 0.4, height: 18),
              const Spacer(),
              const Bone(width: 36, height: 36, radius: 18),
            ],
          ),
        ],
      ),
    );
  }
}

/// Home while the feed loads: category chips and two product rails.
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    Widget rail() => SizedBox(
      height: 330,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [for (var i = 0; i < 3; i++) const Padding(padding: EdgeInsets.only(right: 12), child: CardBone(width: 172))],
      ),
    );
    return Shimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 22),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Bone(width: 170, height: 20)),
          const SizedBox(height: 14),
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [for (var i = 0; i < 3; i++) const Padding(padding: EdgeInsets.only(right: 10), child: Bone(width: 150, height: 52, radius: 26))],
            ),
          ),
          for (var s = 0; s < 2; s++) ...[
            const SizedBox(height: 26),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Bone(width: 190, height: 20)),
            const SizedBox(height: 14),
            rail(),
          ],
        ],
      ),
    );
  }
}

/// Placeholder for the hero while the feed loads.
class HeroSkeleton extends StatelessWidget {
  const HeroSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final height = (width * 0.92).clamp(300.0, 420.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 21),
      child: Container(
        height: height,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(32)),
      ),
    );
  }
}

/// 2-column grid of card placeholders, as a sliver.
class GridSkeleton extends StatelessWidget {
  final int count;
  const GridSkeleton({super.key, this.count = 6});

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverLayoutBuilder(
        builder: (context, c) {
          final w = (c.crossAxisExtent - 12) / 2;
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: w - 16 + 168),
            delegate: SliverChildBuilderDelegate(
              (_, _) => Shimmer(child: CardBone(width: w)),
              childCount: count,
            ),
          );
        },
      ),
    );
  }
}

/// Rows of list placeholders (cart, orders, wishlist).
class ListSkeleton extends StatelessWidget {
  final int rows;
  const ListSkeleton({super.key, this.rows = 5});

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        itemCount: rows,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (_, _) => Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
          child: const Row(
            children: [
              Bone(width: 72, height: 72, radius: 14),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Bone(height: 14), SizedBox(height: 8), Bone(width: 120, height: 12), SizedBox(height: 12), Bone(width: 80, height: 16)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Product page while it loads.
class ProductSkeleton extends StatelessWidget {
  const ProductSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width - 32;
    return Shimmer(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Bone(width: w, height: w, radius: 28),
            const SizedBox(height: 12),
            Row(
              children: [for (var i = 0; i < 4; i++) const Padding(padding: EdgeInsets.only(right: 8), child: Bone(width: 60, height: 60, radius: 14))],
            ),
            const SizedBox(height: 20),
            Bone(width: w * 0.85, height: 22),
            const SizedBox(height: 10),
            Bone(width: w * 0.5, height: 22),
            const SizedBox(height: 18),
            const Bone(width: 140, height: 28),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: Bone(height: 64, radius: 18)),
                const SizedBox(width: 10),
                Expanded(child: Bone(height: 64, radius: 18)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Background colour shown under images while they load.
const skeletonColor = AppColors.soft;
