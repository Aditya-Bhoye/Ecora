import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/compare_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/eco.dart';
import '../../widgets/motion.dart';

/// Pieces in a pack, read from the title ("Pack of 4", "Set of 3", "200 pcs", "Pair"); 1 for a single item.
int piecesOf(Product p) {
  final pack = packSize(p.title);
  if (pack == null) return 1;
  if (pack.toLowerCase() == 'pair') return 2;
  return int.tryParse(RegExp(r'\d+').firstMatch(pack)?.group(0) ?? '') ?? 1;
}

/// One comparison row: how to show a product's value and, when there is a clear winner, how to score it.
class _Row {
  final String label;
  final String Function(Product) show;
  final double? Function(Product)? score; // higher is better; null = not comparable for this product
  const _Row(this.label, this.show, [this.score]);
}

/// Side by side: price, price per piece, eco score, eco features, size, rating… with the winner of each row marked.
class CompareScreen extends StatelessWidget {
  const CompareScreen({super.key});

  static String _yes(bool v) => v ? 'Yes' : 'No';

  static final _rows = <_Row>[
    _Row('Price', (p) => formatPrice(p.price), (p) => -p.price),
    _Row(
      'Price per piece',
      (p) => piecesOf(p) > 1 ? '${formatPrice(p.price / piecesOf(p))} × ${piecesOf(p)}' : formatPrice(p.price),
      (p) => -(p.price / piecesOf(p)),
    ),
    _Row('Discount', (p) => p.mrp > p.price ? '${discountPct(p.price, p.mrp)}% off' : '—', (p) => discountPct(p.price, p.mrp).toDouble()),
    _Row('Eco score', (p) => p.ecoScore > 0 ? '${p.ecoScore}/100' : '—', (p) => p.ecoScore.toDouble()),
    _Row(
      'Rating',
      (p) => p.ratingCount > 0 ? '★ ${p.ratingAvg.toStringAsFixed(1)} (${p.ratingCount})' : 'No ratings yet',
      (p) => p.ratingCount > 0 ? p.ratingAvg : null,
    ),
    _Row('Plastic-free', (p) => _yes(p.eco.plasticFree), (p) => p.eco.plasticFree ? 1 : 0),
    _Row('Biodegradable', (p) => _yes(p.eco.biodegradable), (p) => p.eco.biodegradable ? 1 : 0),
    _Row('Made in India', (p) => _yes(p.eco.locallyMade), (p) => p.eco.locallyMade ? 1 : 0),
    _Row('Recyclable', (p) => _yes(p.eco.recyclable), (p) => p.eco.recyclable ? 1 : 0),
    _Row('Certifications', (p) => p.eco.certifications.isEmpty ? '—' : p.eco.certifications.join(', '), (p) => p.eco.certifications.length.toDouble()),
    _Row(
      'Carbon footprint',
      (p) => p.eco.carbonFootprintKg == null ? '—' : '${p.eco.carbonFootprintKg} kg CO₂e',
      (p) => p.eco.carbonFootprintKg == null ? null : -p.eco.carbonFootprintKg!,
    ),
    _Row('Materials', (p) => p.eco.materials.isEmpty ? '—' : p.eco.materials),
    _Row('Size', (p) => p.sizeLabel == null ? '—' : '${p.sizeLabel}${p.sizeEstimated ? ' (approx.)' : ''}'),
    _Row('In stock', (p) => p.stock > 0 ? (p.stock < 10 ? 'Only ${p.stock} left' : 'Yes') : 'Sold out', (p) => p.stock > 0 ? 1 : 0),
  ];

  /// Indexes of the best products in a row, or empty when there is no clear winner (all equal / not comparable).
  static Set<int> _best(_Row row, List<Product> items) {
    if (row.score == null) return {};
    final scores = items.map(row.score!).toList();
    final valid = scores.whereType<double>().toList();
    if (valid.length < 2) return {};
    final top = valid.reduce((a, b) => a > b ? a : b);
    if (valid.every((s) => s == top)) return {};
    return {
      for (var i = 0; i < scores.length; i++)
        if (scores[i] == top) i,
    };
  }

  static String _short(String title) {
    final t = title.split(RegExp(r' [–(-] ')).first.trim();
    return t.length > 26 ? '${t.substring(0, 25)}…' : t;
  }

  @override
  Widget build(BuildContext context) {
    final compare = context.watch<CompareProvider>();
    final items = compare.items;
    if (items.length < 2) {
      return Scaffold(
        appBar: AppBar(title: const Text('Compare')),
        body: EmptyState(
          icon: Icons.compare_arrows_rounded,
          title: 'Pick 2 or 3 products',
          message: 'Long-press any product (or open it) and tap "Compare" to add it here.',
          actionLabel: 'Browse products',
          onAction: () => context.go('/'),
        ),
      );
    }

    // Summary: the winner on value, eco score and rating
    String? winner(double? Function(Product) score) {
      Product? best;
      double? top;
      for (final p in items) {
        final s = score(p);
        if (s != null && (top == null || s > top)) {
          top = s;
          best = p;
        }
      }
      return best == null ? null : _short(best.title);
    }

    final summary = [
      ('Best value', winner((p) => -(p.price / piecesOf(p)))),
      ('Most eco', winner((p) => p.ecoScore > 0 ? p.ecoScore.toDouble() : null)),
      ('Top rated', winner((p) => p.ratingCount > 0 ? p.ratingAvg : null)),
    ].where((e) => e.$2 != null).toList();

    final width = MediaQuery.sizeOf(context).width;
    const labelW = 104.0;
    final colW = ((width - 32 - labelW) / items.length).clamp(96.0, 180.0);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Compare'),
        actions: [TextButton(onPressed: () => compare.clear(), child: const Text('Clear'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (summary.isNotEmpty)
            FadeSlideIn(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(gradient: AppGradients.night, borderRadius: BorderRadius.circular(20)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, name) in summary)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 90,
                              child: Text(
                                label,
                                style: const TextStyle(color: AppColors.lime, fontSize: 12.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                name!,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Product headers
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(width: labelW),
                    for (final p in items)
                      SizedBox(
                        width: colW,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                children: [
                                  GestureDetector(
                                    onTap: () => context.push('/product/${p.id}', extra: p),
                                    child: AspectRatio(aspectRatio: 1, child: NetImage(p.image, radius: 14)),
                                  ),
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: Material(
                                      color: Colors.white,
                                      shape: const CircleBorder(),
                                      child: InkWell(
                                        customBorder: const CircleBorder(),
                                        onTap: () => compare.remove(p.id),
                                        child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 16)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                p.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, height: 1.25),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final (i, row) in _rows.indexed) _rowView(row, items, labelW, colW, i.isEven),
              ],
            ),
          ),
          if (items.length < CompareProvider.max) ...[
            const SizedBox(height: 22),
            Text(
              'Add more from ${compare.categoryName}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 10),
            const RelatedComparePicks(),
          ],
        ],
      ),
    );
  }

  Widget _rowView(_Row row, List<Product> items, double labelW, double colW, bool shaded) {
    final best = _best(row, items);
    return Container(
      color: shaded ? Colors.white : Colors.transparent,
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: labelW,
            child: Padding(
              padding: const EdgeInsets.only(left: 6, right: 6),
              child: Text(
                row.label,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.muted),
              ),
            ),
          ),
          for (final (i, p) in items.indexed)
            SizedBox(
              width: colW,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.show(p),
                      style: TextStyle(fontSize: 13, height: 1.3, fontWeight: best.contains(i) ? FontWeight.w800 : FontWeight.w500, color: AppColors.ink),
                    ),
                    if (best.contains(i))
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
                        child: const Text(
                          'Best',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: AppColors.ink),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Adds [p] to the comparison (or removes it), telling the buyer what happened. A product from another
/// category is not mixed in: a sheet explains why, offers to start a new comparison with it, and shows
/// products from the category being compared to pick instead.
Future<void> toggleCompare(BuildContext context, Product p) async {
  final compare = context.read<CompareProvider>();
  switch (compare.toggle(p)) {
    case CompareResult.removed:
      showSnack(context, 'Removed from compare');
    case CompareResult.added:
      showSnack(context, compare.items.length == 1 ? 'Added. Pick another ${p.categoryName} product to compare' : 'Added to compare');
    case CompareResult.full:
      showSnack(context, 'You can compare up to ${CompareProvider.max} products. Remove one first.', error: true);
    case CompareResult.otherCategory:
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => _OtherCategorySheet(product: p),
      );
  }
}

class _OtherCategorySheet extends StatelessWidget {
  final Product product;
  const _OtherCategorySheet({required this.product});

  @override
  Widget build(BuildContext context) {
    final compare = context.read<CompareProvider>();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Compare within one category',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: "You're comparing "),
                  TextSpan(
                    text: compare.categoryName,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const TextSpan(text: ', but this product is in '),
                  TextSpan(
                    text: product.categoryName,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const TextSpan(text: '. Pick one of these instead, or start a new comparison.'),
                ],
              ),
              style: const TextStyle(color: AppColors.muted, height: 1.45),
            ),
            const SizedBox(height: 14),
            Text(
              'More from ${compare.categoryName}',
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 10),
            RelatedComparePicks(onAdded: () => Navigator.pop(context)),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  compare.restartWith(product);
                  Navigator.pop(context);
                  showSnack(context, 'New comparison started. Pick another ${product.categoryName} product');
                },
                icon: const Icon(Icons.restart_alt_rounded),
                label: Text('Start a new comparison with this', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sideways row of products from the category being compared (not yet in the comparison), each with "Add".
class RelatedComparePicks extends StatefulWidget {
  final VoidCallback? onAdded;
  const RelatedComparePicks({super.key, this.onAdded});

  @override
  State<RelatedComparePicks> createState() => _RelatedComparePicksState();
}

class _RelatedComparePicksState extends State<RelatedComparePicks> {
  List<Product>? _products;

  @override
  void initState() {
    super.initState();
    final ref = context.read<CompareProvider>().categoryRef;
    api
        .rpc('list_products', {'p_category': ref, 'p_sort': 'rating', 'p_limit': 12})
        .then((d) {
          if (mounted) setState(() => _products = (d['products'] as List).map((p) => Product.fromJson(p)).toList());
        })
        .catchError((_) {
          if (mounted) setState(() => _products = []);
        });
  }

  @override
  Widget build(BuildContext context) {
    final compare = context.watch<CompareProvider>();
    final picks = _products?.where((p) => !compare.contains(p.id) && p.stock > 0).toList();
    if (picks == null) return const SizedBox(height: 150, child: Loading());
    if (picks.isEmpty) return const Text('No other products in this category yet.', style: TextStyle(color: AppColors.muted));
    return SizedBox(
      height: 170,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: picks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final p = picks[i];
          return LaunchIn(
            index: i,
            child: Container(
              width: 120,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () => context.push('/product/${p.id}', extra: p),
                    child: AspectRatio(aspectRatio: 1.4, child: NetImage(p.image, radius: 10)),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    p.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  Text(formatPrice(p.price), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    height: 28,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 28),
                        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                      onPressed: compare.items.length >= CompareProvider.max
                          ? null
                          : () {
                              if (compare.toggle(p) == CompareResult.added) widget.onAdded?.call();
                            },
                      child: const Text('Add'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
