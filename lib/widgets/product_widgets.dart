import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'add_to_bag.dart';
import 'common.dart';
import 'eco.dart';
import 'glass.dart';
import 'motion.dart';
import 'product_insight.dart';
import 'promo.dart';
import 'scan_beam.dart';
import '../state/personalization_provider.dart';
import 'wishlist_button.dart';

/// Product card used on the Home rails and in grids: photo, title, materials, eco features, price and quick add.
class ProductCard extends StatelessWidget {
  final Product product;
  final double? width;
  const ProductCard(this.product, {super.key, this.width});

  /// Card height for a given card width (the photo is square).
  static double heightFor(double width) => width - 16 + 168;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final off = discountPct(p.price, p.mrp);
    final inStock = p.stock > 0;
    final pack = packSize(p.title);
    final perks = ecoPerks(p.eco);
    final ribbon = productRibbon(p);
    // Matches what the buyer liked or added to the bag (not shown on the bag page itself)
    final forYou = ScanScope.enabledOf(context) && context.select<PersonalizationProvider, bool>((x) => x.isForYou(p));
    return SizedBox(
      width: width,
      child: _HoldGlow(
        builder: (hold) => Pressable(
          onTap: () => context.push('/product/${p.id}', extra: p),
          // Hold (like Pinterest): the card glows, then the "why you'll like it" sheet opens
          onLongPress: () async {
            hold.value = true;
            HapticFeedback.mediumImpact();
            await Future.delayed(const Duration(milliseconds: 850));
            if (context.mounted) await showProductInsight(context, p);
            if (context.mounted) hold.value = false;
          },
          // Liquid glow while the buyer's taste is re-read after a bag or wishlist change, or while held
          child: ScanBeam(
            hold: hold,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: const [BoxShadow(color: Color(0x0A111814), blurRadius: 16, offset: Offset(0, 6))],
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            decoration: BoxDecoration(color: AppColors.soft, borderRadius: BorderRadius.circular(18)),
                          ),
                          NetImage(p.image, radius: 18),
                          if (off > 0)
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(gradient: AppGradients.sale, borderRadius: BorderRadius.circular(999)),
                                child: Text(
                                  '$off% OFF',
                                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900),
                                ),
                              ),
                            ),
                          if (ribbon != null && inStock)
                            Positioned(
                              top: off > 0 ? 34 : 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(999)),
                                child: Text(
                                  ribbon,
                                  style: const TextStyle(color: AppColors.lime, fontSize: 9.5, fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                          if (pack != null)
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: Glass(
                                opacity: 0.7,
                                blur: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                child: Text(
                                  pack,
                                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.ink),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: GestureDetector(
                              // "Why am I seeing this?": the sheet opens with the reason on top
                              onTap: forYou ? () => showProductInsight(context, p) : null,
                              child: AnimatedScale(
                                scale: forYou ? 1 : 0,
                                duration: const Duration(milliseconds: 420),
                                curve: Curves.easeOutBack,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.auto_awesome_rounded, size: 11, color: AppColors.ink),
                                      SizedBox(width: 3),
                                      Text(
                                        'For you',
                                        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: AppColors.ink),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(top: 6, right: 6, child: WishlistButton(p.id, size: 32)),
                          if (!inStock)
                            Container(
                              decoration: BoxDecoration(color: Colors.white70, borderRadius: BorderRadius.circular(18)),
                              alignment: Alignment.center,
                              child: const Text(
                                'Out of stock',
                                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.danger),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 9),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: 34,
                            child: Text(
                              p.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(height: 3),
                          SizedBox(
                            height: 16,
                            child: Row(
                              children: [
                                if (p.ratingCount > 0) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(color: AppColors.soft, borderRadius: BorderRadius.circular(6)),
                                    child: Text(
                                      '★ ${p.ratingAvg.toStringAsFixed(1)} (${p.ratingCount})',
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.ink),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Expanded(
                                  child: Text(
                                    p.eco.materials,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: AppColors.muted),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 7),
                          SizedBox(
                            height: 20,
                            child: ClipRect(child: Wrap(spacing: 4, children: [for (final (icon, label) in perks.take(2)) PerkChip(icon, label)])),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: off > 0 ? formatPrice(p.mrp) : ' ',
                                            style: const TextStyle(color: AppColors.muted, decoration: TextDecoration.lineThrough),
                                          ),
                                          if (off > 0)
                                            TextSpan(
                                              text: '  Save ${formatPrice(p.mrp - p.price)}',
                                              style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w800),
                                            ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    Text(
                                      formatPrice(p.price),
                                      style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.ink),
                                    ),
                                  ],
                                ),
                              ),
                              Material(
                                type: MaterialType.transparency,
                                child: Ink(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(color: inStock ? AppColors.ink : AppColors.border, shape: BoxShape.circle),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: inStock ? () => showAddToBag(context, p, toastBottom: navClearance + 68) : null,
                                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives a card its own "held" flag for the long-press glow.
class _HoldGlow extends StatefulWidget {
  final Widget Function(ValueNotifier<bool> hold) builder;
  const _HoldGlow({required this.builder});

  @override
  State<_HoldGlow> createState() => _HoldGlowState();
}

class _HoldGlowState extends State<_HoldGlow> {
  final _hold = ValueNotifier(false);

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_hold);
}

/// Fixed-width card for the horizontal rails on Home.
class RailProductCard extends StatelessWidget {
  final Product product;
  const RailProductCard(this.product, {super.key});

  static const width = 172.0;
  static final height = ProductCard.heightFor(width);

  @override
  Widget build(BuildContext context) => ProductCard(product, width: width);
}

/// 2-column product grid as a sliver, used by search; the row height follows the card width.
class ProductGrid extends StatelessWidget {
  final List<Product> products;
  const ProductGrid(this.products, {super.key});

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverLayoutBuilder(
        builder: (context, c) => SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: ProductCard.heightFor((c.crossAxisExtent - 12) / 2),
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => LaunchIn(
              index: i % 6,
              child: RankSwap(
                index: i % 6,
                child: ProductCard(products[i], key: ValueKey(products[i].id)),
              ),
            ),
            childCount: products.length,
          ),
        ),
      ),
    );
  }
}

/// List row used in seller and admin product lists.
class ProductRow extends StatelessWidget {
  final Product product;
  final String? subtitle;
  final VoidCallback? onTap;
  final List<Widget> actions;
  const ProductRow(this.product, {super.key, this.subtitle, this.onTap, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NetImage(product.image, width: 72, height: 72, radius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${formatPrice(product.price)} · Stock ${product.stock}${subtitle != null ? ' · $subtitle' : ''}',
                      style: const TextStyle(color: AppColors.muted, fontSize: 12),
                    ),
                    const SizedBox(height: 6),
                    StatusBadge(product.status),
                    if (product.status == 'rejected' && product.rejectionReason != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Reason: ${product.rejectionReason}', style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                      ),
                    if (actions.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(spacing: 8, children: actions),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class OrderTile extends StatelessWidget {
  final Order order;
  final double? amount;
  final String? subtitle;
  final VoidCallback? onReturn;
  const OrderTile(this.order, {super.key, this.amount, this.subtitle, this.onReturn});

  @override
  Widget build(BuildContext context) {
    final first = order.items.isEmpty ? null : order.items.first;
    final more = order.items.length - 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await context.push('/order/${order.id}');
          onReturn?.call();
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              NetImage(first?.image, width: 64, height: 64, radius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${first?.title ?? ''}${more > 0 ? ' +$more more' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${order.gift ? '🎁 ' : ''}${shortId(order.id)} · ${formatDate(order.createdAt)}${subtitle != null ? ' · $subtitle' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(formatPrice(amount ?? order.total), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        order.awaitingPayment ? const StatusBadge('pending', label: 'Payment pending') : StatusBadge(order.status),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
