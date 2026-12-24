import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/compare_provider.dart';
import '../state/personalization_provider.dart';
import 'common.dart';
import 'eco.dart';
import 'motion.dart';
import 'product_widgets.dart';
import 'scan_beam.dart';
import 'videos.dart';
import '../screens/shop/compare_screen.dart';
import 'wishlist_button.dart';

/// Long-press insight, in the spirit of Pinterest's long-press visual search: the product glows, then a
/// sheet explains what it is made of and why it might suit you (from the product's own data), with
/// similar products and DIY ideas for the same material. Tappable chips open a filtered search.
Future<void> showProductInsight(BuildContext context, Product p) {
  final router = GoRouter.of(context);
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => FractionallySizedBox(
      heightFactor: 0.86,
      child: _Insight(
        product: p,
        go: (path) {
          Navigator.pop(sheet);
          router.push(path);
        },
      ),
    ),
  );
}

/// A reason chip: label, icon and, when tappable, where it leads.
typedef _Reason = (IconData icon, String label, String? path);

class _Insight extends StatefulWidget {
  final Product product;
  final void Function(String path) go;
  const _Insight({required this.product, required this.go});

  @override
  State<_Insight> createState() => _InsightState();
}

class _InsightState extends State<_Insight> {
  final _glow = ValueNotifier(true);
  List<Product>? _similar;
  List<DiyVideo> _videos = [];

  Product get p => widget.product;

  @override
  void initState() {
    super.initState();
    // The photo keeps glowing for a moment while the reasons appear
    Future.delayed(const Duration(milliseconds: 1500), () => _glow.value = false);
    api
        .rpc('product_suggestions', {'p_id': p.id, 'p_limit': 12})
        .then((d) {
          final list = [...(d['similar'] as List), ...(d['together'] as List)].map((x) => Product.fromJson(x)).where((x) => x.id != p.id).toList();
          if (mounted) setState(() => _similar = list);
        })
        .catchError((_) {
          if (mounted) setState(() => _similar = []);
        });
    final tag = ideaMaterialFor(p);
    if (tag != null) {
      fetchVideos(tag: tag, limit: 6).then((v) {
        if (mounted) setState(() => _videos = v);
      });
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  String _search(Map<String, String> q) => Uri(path: '/search', queryParameters: q).toString();

  /// Reasons come only from what the product really is: materials, eco features, certifications,
  /// category, eco score, price band and discount.
  List<_Reason> _reasons() {
    final reasons = <_Reason>[];
    final tag = ideaMaterialFor(p);
    for (final m in p.eco.materials.split(RegExp(r'[,;/]'))) {
      final label = m.trim();
      if (label.length < 3 || label.length > 28) continue;
      // Search the plain material ("bamboo") rather than the full phrase ("Moso bamboo")
      final word = tag != null && label.toLowerCase().contains(tag) ? tag : label;
      reasons.add((Icons.layers_outlined, capitalize(label), _search({'q': word, 'title': capitalize(word)})));
    }
    for (final (icon, label) in ecoPerks(p.eco)) {
      reasons.add((icon, label, null));
    }
    for (final c in p.eco.certifications) {
      reasons.add((Icons.workspace_premium_outlined, '$c certified', null));
    }
    if (p.categorySlug.isNotEmpty) {
      reasons.add((Icons.category_outlined, p.categoryName, _search({'category': p.categorySlug, 'title': p.categoryName})));
    }
    if (p.ecoScore > 0) reasons.add((Icons.eco_outlined, 'Eco score ${p.ecoScore}/100', null));
    final cap = [199, 299, 499, 999, 1999].where((c) => p.price <= c).firstOrNull;
    if (cap != null) {
      reasons.add((Icons.sell_outlined, 'Under ${formatPrice(cap)}', _search({'max': '$cap', 'sort': 'price_desc', 'title': 'Under ${formatPrice(cap)}'})));
    }
    final off = discountPct(p.price, p.mrp);
    if (off > 0) reasons.add((Icons.local_offer_outlined, '$off% off today', null));
    return reasons;
  }

  @override
  Widget build(BuildContext context) {
    final reasons = _reasons();
    final taste = context.taste;
    final reason = taste.isForYou(p) ? taste.reasonFor(p) : null;
    final similar = _similar == null ? null : context.taste.rank(_similar!);
    final material = ideaMaterials.where((m) => m.$1 == ideaMaterialFor(p)).firstOrNull?.$2;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: ScanBeam(radius: 20, hold: _glow, child: NetImage(p.image, width: 96, height: 96, radius: 20)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16.5, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Text(
                              formatPrice(p.price),
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink),
                            ),
                            if (p.mrp > p.price) ...[
                              const SizedBox(width: 6),
                              Text(
                                formatPrice(p.mrp),
                                style: const TextStyle(fontSize: 12.5, color: AppColors.muted, decoration: TextDecoration.lineThrough),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  WishlistButton(p.id, size: 40),
                ],
              ),
              // "Why am I seeing this?" for products picked for this buyer
              if (reason != null)
                FadeSlideIn(
                  index: 1,
                  child: Container(
                    margin: const EdgeInsets.only(top: 16),
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(16)),
                    child: Row(
                      children: [
                        const Icon(Icons.auto_awesome_rounded, color: AppColors.lime, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Why you are seeing this',
                                style: TextStyle(color: AppColors.lime, fontSize: 11, fontWeight: FontWeight.w800),
                              ),
                              Text(
                                reason,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => widget.go('/my-taste'),
                          child: const Text('My taste', style: TextStyle(color: AppColors.lime)),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 22),
              const Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: AppColors.primary),
                  SizedBox(width: 6),
                  Text(
                    "Why you'll like it",
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, (icon, label, path)) in reasons.indexed)
                    FadeSlideIn(
                      // Chips appear one by one as the glow settles
                      index: i + 3,
                      child: Material(
                        color: path == null ? AppColors.soft : AppColors.primaryLight,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: path == null ? null : () => widget.go(path),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 15, color: path == null ? AppColors.ink : AppColors.primaryDark),
                                const SizedBox(width: 5),
                                Text(
                                  label,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: path == null ? AppColors.ink : AppColors.primaryDark),
                                ),
                                if (path != null) const Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.primaryDark),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              const Text(
                'More like this',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 12),
              if (similar == null)
                const SizedBox(height: 120, child: Loading())
              else if (similar.isEmpty)
                const Text('No similar products yet.', style: TextStyle(color: AppColors.muted))
              else
                SizedBox(
                  height: RailProductCard.height,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    itemCount: similar.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, i) => LaunchIn(
                      index: i,
                      child: RankSwap(
                        index: i,
                        child: RailProductCard(similar[i], key: ValueKey(similar[i].id)),
                      ),
                    ),
                  ),
                ),
              if (_videos.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  material == null ? 'Make something with it' : 'DIY with $material',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
                const SizedBox(height: 12),
                VideoRail(videos: _videos, padding: EdgeInsets.zero),
              ],
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + MediaQuery.of(context).padding.bottom),
          child: Row(
            children: [
              // Compare: quick action next to the main button
              _SheetAction(
                icon: context.select<CompareProvider, bool>((c) => c.contains(p.id)) ? Icons.check_rounded : Icons.compare_arrows_rounded,
                tooltip: 'Compare',
                onTap: () => toggleCompare(context, p),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GradientButton(onPressed: () => widget.go('/product/${p.id}'), child: const Text('View product')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SheetAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _SheetAction({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: AppColors.soft,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 54, height: 54, child: Icon(icon, color: AppColors.ink)),
      ),
    ),
  );
}
