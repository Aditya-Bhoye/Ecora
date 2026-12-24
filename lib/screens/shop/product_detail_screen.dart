import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/cart_provider.dart';
import '../../state/compare_provider.dart';
import '../../state/personalization_provider.dart';
import '../../state/recently_viewed_provider.dart';
import '../../state/wishlist_provider.dart';
import '../../widgets/add_to_bag.dart';
import '../../widgets/common.dart';
import '../../widgets/eco.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../../widgets/promo.dart';
import '../../widgets/scan_beam.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/videos.dart';
import 'compare_screen.dart';
import '../../widgets/wishlist_button.dart';

class ProductDetailScreen extends StatefulWidget {
  final String id;

  /// The product as shown on the card that was tapped, so the page renders at once while it refreshes.
  final Product? initial;
  const ProductDetailScreen({super.key, required this.id, this.initial});
  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  late Product? _product = widget.initial;
  List<Review> _reviews = [];
  List<Product> _together = [], _similar = [];
  List<DiyVideo> _videos = [];
  String? _error;
  int _slide = 0;
  bool _addingAll = false;
  // The coupon that saves the most on one of this product, if any applies
  Coupon? _bestCoupon;
  final _pager = PageController();

  @override
  void initState() {
    super.initState();
    _load();
    _loadSuggestions();
    fetchVideos(productId: widget.id, limit: 8).then((v) {
      if (mounted) setState(() => _videos = v);
    });
    if (widget.initial != null) _seen(widget.initial!);
  }

  void _seen(Product p) {
    context.read<RecentlyViewedProvider>().add(p);
    fetchCoupons(p.price).then((list) {
      final usable = list.where((c) => c.usable).toList()..sort((a, b) => b.saving!.compareTo(a.saving!));
      if (mounted) setState(() => _bestCoupon = usable.firstOrNull);
    });
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        api.rpc('get_product', {'p_id': widget.id}),
        api.rpc('list_reviews', {'p_product_id': widget.id}),
      ]);
      if (!mounted) return;
      final fresh = Product.fromJson(r[0]['product']);
      if (widget.initial == null) _seen(fresh);
      setState(() {
        _product = fresh;
        _reviews = (r[1]['reviews'] as List).map((x) => Review.fromJson(x)).toList();
      });
    } catch (e) {
      if (mounted && _product == null) setState(() => _error = e.toString());
    }
  }

  /// "Frequently bought together" and "You may also like"; the page works without them.
  Future<void> _loadSuggestions() async {
    try {
      final d = await api.rpc('product_suggestions', {'p_id': widget.id});
      if (!mounted) return;
      setState(() {
        _together = (d['together'] as List).map((x) => Product.fromJson(x)).toList();
        _similar = (d['similar'] as List).map((x) => Product.fromJson(x)).toList();
      });
    } catch (_) {}
  }

  bool _requireLogin() {
    if (context.read<AuthProvider>().loggedIn) return true;
    context.push('/login');
    return false;
  }

  /// Adds this product and its bought-together picks, one of each.
  Future<void> _addBundle(List<Product> bundle) async {
    if (!_requireLogin()) return;
    setState(() => _addingAll = true);
    final cart = context.read<CartProvider>();
    try {
      for (final p in bundle) {
        await cart.add(p.id, 1);
      }
      if (mounted) showBagToast(context, bundle.first, 1, bottom: 96);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _addingAll = false);
    }
  }

  /// Bottom-up sheet: opens at ~88% height and becomes a full page as you scroll up; drag down to close.
  @override
  Widget build(BuildContext context) {
    final p = _product;
    final buyable = p != null && p.stock > 0 && p.status == 'approved';
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 1,
      snap: true,
      snapSizes: const [0.88],
      builder: (context, controller) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        // A Scaffold inside the sheet so snackbars appear above it
        child: Scaffold(backgroundColor: Colors.white, body: _content(context, controller), bottomNavigationBar: buyable ? _buyBar(p) : null),
      ),
    );
  }

  Widget _handle() => Center(
    child: Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      width: 44,
      height: 5,
      decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(3)),
    ),
  );

  Widget _content(BuildContext context, ScrollController controller) {
    if (_error != null) {
      return ListView(
        controller: controller,
        children: [
          _handle(),
          const SizedBox(height: 24),
          EmptyState(icon: Icons.error_outline, title: 'Product unavailable', message: _error, actionLabel: 'Close', onAction: () => context.pop()),
        ],
      );
    }
    final p = _product;
    if (p == null) return ListView(controller: controller, children: [_handle(), const ProductSkeleton()]);

    final width = MediaQuery.of(context).size.width;
    final off = discountPct(p.price, p.mrp);
    final inStock = p.stock > 0;
    final buyable = inStock && p.status == 'approved';
    final images = p.images.isEmpty ? <String?>[null] : p.images;
    final cartCount = context.watch<CartProvider>().cart.count;
    final pack = packSize(p.title);
    final freeDelivery = p.price >= freeShippingAbove;
    // "You may also like", led by what matches the buyer's bag and wishlist
    final similar = context.taste.rank(_similar);

    return ListView(
      controller: controller,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _handle(),
        // Top bar: close + cart
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              _RoundButton(icon: Icons.close_rounded, onTap: () => context.canPop() ? context.pop() : context.go('/')),
              Expanded(
                child: Text(
                  p.categoryName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
              ),
              _RoundButton(
                icon: Icons.share_rounded,
                onTap: () => shareText(productShareText(p), subject: p.title),
              ),
              const SizedBox(width: 8),
              WishlistButton(p.id, size: 44),
              const SizedBox(width: 8),
              Badge(
                isLabelVisible: cartCount > 0,
                label: Text('$cartCount'),
                backgroundColor: AppColors.primary,
                child: _RoundButton(icon: Icons.shopping_bag_outlined, onTap: () => context.go('/cart')),
              ),
            ],
          ),
        ),
        // Image card with price pill
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          // Scans along with the cards when this product is liked or added to the bag
          child: ScanBeam(
            radius: 28,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Container(
                color: AppColors.soft,
                height: width - 32,
                child: Stack(
                  children: [
                    PageView.builder(
                      controller: _pager,
                      itemCount: images.length,
                      onPageChanged: (i) => setState(() => _slide = i),
                      itemBuilder: (_, i) => NetImage(images[i], width: width - 32, height: width - 32),
                    ),
                    Positioned(
                      left: 14,
                      bottom: 14,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          formatPrice(p.price),
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    if (images.length > 1)
                      Positioned(
                        right: 16,
                        bottom: 24,
                        child: Row(
                          children: [
                            for (var i = 0; i < images.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                margin: const EdgeInsets.only(left: 4),
                                width: i == _slide ? 18 : 6,
                                height: 6,
                                decoration: BoxDecoration(color: i == _slide ? AppColors.ink : Colors.white, borderRadius: BorderRadius.circular(3)),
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
        if (images.length > 1)
          SizedBox(
            height: 74,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              itemCount: images.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => _pager.animateToPage(i, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  width: 64,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: i == _slide ? AppColors.ink : Colors.transparent, width: 2),
                  ),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 250),
                    opacity: i == _slide ? 1 : 0.6,
                    child: NetImage(images[i], width: 56, height: 56, radius: 12),
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (p.status != 'approved')
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: StatusBadge(p.status, label: 'Listing ${p.status}'),
                ),
              Text(
                p.title,
                style: const TextStyle(fontSize: 22, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    freeDelivery ? 'Free delivery' : 'Free delivery over ${formatPrice(freeShippingAbove)}',
                    style: const TextStyle(color: AppColors.primary, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  if (p.ecoScore > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        'Eco score ${p.ecoScore}/100',
                        style: const TextStyle(color: AppColors.primaryDark, fontSize: 11.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                  if (p.sellerName.isNotEmpty) Text('by ${p.sellerName}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                  _CompareChip(p),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    formatPrice(p.price),
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  if (off > 0) ...[
                    const SizedBox(width: 8),
                    Text(
                      formatPrice(p.mrp),
                      style: const TextStyle(fontSize: 15, color: AppColors.muted, decoration: TextDecoration.lineThrough),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: AppColors.coral, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        '$off% OFF',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (p.ratingCount > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: AppColors.soft, borderRadius: BorderRadius.circular(999)),
                      child: Row(
                        children: [
                          const Icon(Icons.star_rounded, color: AppColors.accent, size: 18),
                          const SizedBox(width: 2),
                          Text(
                            '${p.ratingAvg.toStringAsFixed(1)} (${p.ratingCount})',
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              if (off > 0)
                Text(
                  'You save ${formatPrice(p.mrp - p.price)} on MRP',
                  style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w800, fontSize: 13),
                ),
              const SizedBox(height: 6),
              if (inStock && p.stock < 10)
                StockMeter(stock: p.stock)
              else
                Text(
                  inStock ? '✓ In stock' : 'Out of stock',
                  style: TextStyle(fontWeight: FontWeight.w700, color: inStock ? AppColors.primary : AppColors.danger),
                ),
              _watchLine(p, inStock),
              if (buyable && _bestCoupon != null) ...[const SizedBox(height: 12), FadeSlideIn(child: _bestPrice(p, _bestCoupon!))],
              const SizedBox(height: 18),
              _Highlights([
                if (p.eco.materials.isNotEmpty) (Icons.layers_outlined, 'Made from', p.eco.materials),
                if (pack != null) (Icons.inventory_2_outlined, 'In the box', pack),
                for (final (icon, label) in ecoPerks(p.eco)) (icon, 'Eco feature', label),
                if (p.eco.carbonFootprintKg != null) (Icons.cloud_outlined, 'Carbon footprint', '${p.eco.carbonFootprintKg} kg CO₂e'),
              ]),
              const SizedBox(height: 20),
              const Text(
                'Description',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 6),
              _ReadMore(p.description.split('\n').where((l) => !l.startsWith('Photo: ')).join('\n').trim()),
              const SizedBox(height: 20),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              SectionCard(
                color: AppColors.bg,
                title: 'Product details',
                child: Column(
                  children: [
                    _row('Category', p.categoryName),
                    if (p.eco.materials.isNotEmpty) _row('Materials', p.eco.materials),
                    _row('Pack size', pack ?? 'Single item'),
                    if (p.sizeLabel != null) _row('Size', p.sizeEstimated ? '${p.sizeLabel} (approx.)' : p.sizeLabel!),
                    if (p.eco.carbonFootprintKg != null) _row('Carbon footprint', '${p.eco.carbonFootprintKg} kg CO₂e per unit'),
                    if (p.eco.certifications.isNotEmpty) _row('Certifications', p.eco.certifications.join(', ')),
                    if (p.sellerName.isNotEmpty) _row('Sold by', p.sellerName),
                    _row('Availability', inStock ? (p.stock < 10 ? 'Only ${p.stock} left' : 'In stock') : 'Out of stock', last: true),
                  ],
                ),
              ),
              SectionCard(
                color: AppColors.bg,
                title: 'Delivery & payment',
                child: Column(
                  children: [
                    _info(
                      Icons.local_shipping_outlined,
                      freeDelivery ? 'Free delivery on this item' : 'Free delivery on orders above ${formatPrice(freeShippingAbove)}',
                      freeDelivery ? null : 'A ${formatPrice(shippingFee)} delivery fee applies below that',
                    ),
                    _info(Icons.payments_outlined, 'Cash on delivery available', 'Pay when your order arrives'),
                    if (ecoPerks(p.eco).any((e) => e.$2 == 'Plastic-free'))
                      _info(Icons.eco_outlined, 'Plastic-free product', 'No plastic in the product itself'),
                  ],
                ),
              ),
              if (buyable && _together.isNotEmpty) _bundle([p, ..._together]),
              if (_videos.isNotEmpty)
                SectionCard(
                  color: AppColors.bg,
                  title: 'Make something with it',
                  trailing: TextButton(
                    onPressed: () => context.go(Uri(path: '/ideas', queryParameters: {'tag': ?ideaMaterialFor(p)}).toString()),
                    child: const Text('More ideas'),
                  ),
                  child: VideoRail(videos: _videos, padding: EdgeInsets.zero),
                ),
              SectionCard(
                color: AppColors.bg,
                title: 'Reviews (${_reviews.length})',
                child: _reviews.isEmpty
                    ? const Text('No reviews yet. Buy it and be the first to review!', style: TextStyle(color: AppColors.muted))
                    : Column(
                        children: [
                          for (final r in _reviews)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: const BoxDecoration(
                                border: Border(top: BorderSide(color: AppColors.border)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(r.userName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                      ),
                                      Text(formatDate(r.createdAt), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                                    ],
                                  ),
                                  RatingStars(value: r.rating.toDouble()),
                                  if (r.comment.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.comment)),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        if (_similar.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: Text(
              'You may also like',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
          ),
          SizedBox(
            height: RailProductCard.height,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _similar.length,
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
        ],
      ],
    );
  }

  /// This product plus its bought-together picks, with the combined price and one "Add all" button.
  Widget _bundle(List<Product> items) {
    final total = items.fold<double>(0, (s, p) => s + p.price);
    final mrp = items.fold<double>(0, (s, p) => s + (p.mrp > p.price ? p.mrp : p.price));
    return SectionCard(
      color: AppColors.bg,
      title: 'Frequently bought together',
      child: Column(
        children: [
          SizedBox(
            height: 92,
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: CircleAvatar(
                        radius: 12,
                        backgroundColor: AppColors.ink,
                        child: Icon(Icons.add_rounded, size: 16, color: Colors.white),
                      ),
                    ),
                  Expanded(
                    child: GestureDetector(
                      onTap: i == 0 ? null : () => context.push('/product/${items[i].id}', extra: items[i]),
                      child: NetImage(items[i].image, height: 92, radius: 18),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          for (final p in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 16, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      p.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                  ),
                  Text(formatPrice(p.price), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total for ${items.length}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                    Row(
                      children: [
                        Text(
                          formatPrice(total),
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                        if (mrp > total) ...[
                          const SizedBox(width: 6),
                          Text(
                            formatPrice(mrp),
                            style: const TextStyle(fontSize: 12, color: AppColors.muted, decoration: TextDecoration.lineThrough),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              GradientButton(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                onPressed: _addingAll ? null : () => _addBundle(items),
                child: _addingAll
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text('Add all ${items.length}'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Wishlisted products are watched for price drops and restocks; sold-out ones offer "Notify me".
  Widget _watchLine(Product p, bool inStock) {
    final watching = context.watch<WishlistProvider>().contains(p.id);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: watching
          ? Padding(
              key: const ValueKey('watching'),
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_rounded, size: 16, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      inStock ? "Watching: we'll tell you if the price drops" : "Watching: we'll tell you when it's back",
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
                    ),
                  ),
                ],
              ),
            )
          : !inStock
          ? Padding(
              key: const ValueKey('notify'),
              padding: const EdgeInsets.only(top: 10),
              child: OutlinedButton.icon(
                onPressed: () async {
                  if (!_requireLogin()) return;
                  try {
                    await context.read<WishlistProvider>().toggle(p.id);
                    if (mounted) showSnack(context, "Saved. We'll let you know when it's back");
                  } catch (e) {
                    if (mounted) showSnack(context, e.toString(), error: true);
                  }
                },
                icon: const Icon(Icons.notifications_none_rounded),
                label: const Text("Notify me when it's back"),
              ),
            )
          : const SizedBox.shrink(key: ValueKey('none')),
    );
  }

  /// "Best price ₹X with CODE": the real saving the server reports for one of this product.
  Widget _bestPrice(Product p, Coupon c) => Pressable(
    onTap: () => copyCode(context, c.code),
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
            child: const Icon(Icons.local_offer_rounded, color: Colors.white, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Best price '),
                      TextSpan(
                        text: formatPrice(p.price - c.saving!),
                        style: const TextStyle(color: AppColors.primaryDark),
                      ),
                      const TextSpan(text: ' with '),
                      TextSpan(
                        text: c.code,
                        style: const TextStyle(color: AppColors.primaryDark),
                      ),
                    ],
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
                Text(c.title, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              ],
            ),
          ),
          const Text(
            'COPY',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: AppColors.primaryDark, letterSpacing: 0.6),
          ),
        ],
      ),
    ),
  );

  Widget _buyBar(Product p) => Container(
    color: Colors.white,
    padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
    child: Row(
      children: [
        SizedBox(
          height: 56,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.ink,
              side: const BorderSide(color: AppColors.ink, width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
              padding: const EdgeInsets.symmetric(horizontal: 20),
            ),
            onPressed: () {
              if (_requireLogin()) showAddToBag(context, p, buyNow: true);
            },
            child: const Text('Buy now'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GradientButton(
            height: 56,
            onPressed: () {
              if (_requireLogin()) showAddToBag(context, p, toastBottom: 96);
            },
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [Icon(Icons.shopping_bag_outlined), SizedBox(width: 8), Text('Add to cart')],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _row(String k, String v, {bool last = false}) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
      border: last ? null : const Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ),
        Expanded(
          child: Text(
            v,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.ink),
          ),
        ),
      ],
    ),
  );

  Widget _info(IconData icon, String title, String? sub) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          child: Icon(icon, size: 20, color: AppColors.primaryDark),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.ink),
              ),
              if (sub != null) Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 2-column grid of fact tiles under the title: what it is made of, what is in the box, eco features.
class _Highlights extends StatelessWidget {
  final List<(IconData, String, String)> items;
  const _Highlights(this.items);

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - 10) / 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (icon, label, value) in items)
              Container(
                width: w,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: const LinearGradient(colors: [Color(0xFFEFF7EA), Color(0xFFF8FBF0)]),
                  border: Border.all(color: const Color(0xFFDDEBD2)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 20, color: AppColors.primaryDark),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                          const SizedBox(height: 2),
                          Text(
                            value,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.ink),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _RoundButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(onTap: onTap, scale: 0.9, child: GlassIconBadge(icon, size: 44));
}

/// Description clipped to 6 lines with a "Read more" toggle.
class _ReadMore extends StatefulWidget {
  final String text;
  const _ReadMore(this.text);
  @override
  State<_ReadMore> createState() => _ReadMoreState();
}

class _ReadMoreState extends State<_ReadMore> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(height: 1.55, color: Color(0xFF4A574A), fontSize: 14);
    return LayoutBuilder(
      builder: (context, c) {
        final tp = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 6,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: c.maxWidth);
        final long = tp.didExceedMaxLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.text, style: style, maxLines: _open ? null : 6, overflow: _open ? null : TextOverflow.ellipsis),
            if (long)
              GestureDetector(
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _open ? 'Show less' : 'Read more',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// "Compare" toggle: adds the product to (or removes it from) the side-by-side comparison.
class _CompareChip extends StatelessWidget {
  final Product product;
  const _CompareChip(this.product);

  @override
  Widget build(BuildContext context) {
    final on = context.select<CompareProvider, bool>((c) => c.contains(product.id));
    return Material(
      color: on ? AppColors.ink : AppColors.soft,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => toggleCompare(context, product),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(on ? Icons.check_rounded : Icons.compare_arrows_rounded, size: 15, color: on ? AppColors.lime : AppColors.ink),
              const SizedBox(width: 4),
              Text(
                on ? 'Comparing' : 'Compare',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: on ? Colors.white : AppColors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
