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
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/promo.dart';
import '../../widgets/scan_beam.dart';
import 'orders_screen.dart';

/// The Bag page: cart and order history as two tabs.
class CartScreen extends StatefulWidget {
  final int initialTab;
  const CartScreen({super.key, this.initialTab = 0});
  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  String? _busyId;
  // "People also buy" and the best offer, refreshed when the bag changes
  List<Product> _suggest = [];
  String? _suggestFor;
  String? _offer;
  double? _offerFor;

  @override
  void initState() {
    super.initState();
    context.read<CartProvider>().refresh().catchError((_) {});
  }

  void _loadExtras(Cart cart) {
    final first = cart.items.isEmpty ? null : cart.items.first.product.id;
    if (first != null && first != _suggestFor) {
      _suggestFor = first;
      api
          .rpc('product_suggestions', {'p_id': first, 'p_limit': 10})
          .then((d) {
            final inBag = cart.items.map((i) => i.product.id).toSet();
            final list = [
              ...(d['together'] as List),
              ...(d['similar'] as List),
            ].map((x) => Product.fromJson(x)).where((p) => !inBag.contains(p.id) && p.stock > 0).toList();
            if (mounted) setState(() => _suggest = list);
          })
          .catchError((_) {});
    }
    if (cart.subtotal > 0 && cart.subtotal != _offerFor) {
      _offerFor = cart.subtotal;
      api
          .rpc('list_coupons', {'p_subtotal': cart.subtotal})
          .then((d) {
            final coupons = (d['coupons'] as List).cast<Map<String, dynamic>>();
            final usable = coupons.where((c) => c['saving'] != null).toList()..sort((a, b) => (b['saving'] as num).compareTo(a['saving'] as num));
            final next = coupons.where((c) => c['saving'] == null && (c['minOrder'] as num) > cart.subtotal).toList()
              ..sort((a, b) => (a['minOrder'] as num).compareTo(b['minOrder'] as num));
            String? text;
            if (usable.isNotEmpty) {
              text = 'Apply ${usable.first['code']} at checkout to save ${formatPrice(usable.first['saving'] as num)}';
            } else if (next.isNotEmpty) {
              text = 'Add ${formatPrice((next.first['minOrder'] as num) - cart.subtotal)} more to unlock ${next.first['code']}: ${next.first['title']}';
            }
            if (mounted) setState(() => _offer = text);
          })
          .catchError((_) {});
    }
  }

  Future<void> _run(String id, Future<void> Function() fn) async {
    setState(() => _busyId = id);
    try {
      await fn();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final cartP = context.watch<CartProvider>();
    final cart = cartP.cart;

    Widget body;
    if (user == null) {
      body = const SignInPrompt(message: 'Sign in to view your cart');
    } else if (cart.items.isEmpty) {
      body = EmptyState(
        icon: Icons.shopping_cart_outlined,
        title: 'Your cart is empty',
        message: 'Discover sustainable products that are good for you and the planet.',
        actionLabel: 'Start shopping',
        onAction: () => context.go('/'),
      );
    } else {
      _loadExtras(cart);
      final shipping = cart.subtotal >= freeShippingAbove ? 0.0 : shippingFee;
      final savings = cart.items.fold<double>(0, (s, i) => s + (i.product.mrp - i.product.price).clamp(0, double.infinity) * i.qty);
      body = Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: cartP.refresh,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FreeDeliveryProgress(subtotal: cart.subtotal),
                  ),
                  for (final item in cart.items)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              onTap: () => context.push('/product/${item.product.id}'),
                              child: NetImage(item.product.image, width: 88, height: 88, radius: 10),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.product.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Text(
                                        formatPrice(item.product.price),
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.ink),
                                      ),
                                      if (item.product.mrp > item.product.price) ...[
                                        const SizedBox(width: 6),
                                        Text(
                                          formatPrice(item.product.mrp),
                                          style: const TextStyle(fontSize: 12, color: AppColors.muted, decoration: TextDecoration.lineThrough),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${discountPct(item.product.price, item.product.mrp)}% off',
                                          style: const TextStyle(fontSize: 12, color: AppColors.coral, fontWeight: FontWeight.w800),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (item.product.stock < item.qty)
                                    Text('Only ${item.product.stock} left', style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      QtyStepper(
                                        value: item.qty,
                                        max: item.product.stock < 1 ? 1 : item.product.stock,
                                        disabled: _busyId == item.product.id,
                                        onChanged: (q) => _run(item.product.id, () => cartP.setQty(item.product.id, q)),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                                        onPressed: () => _run(item.product.id, () => cartP.remove(item.product.id)),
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
                  if (_offer != null)
                    FadeSlideIn(
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(18)),
                        child: Row(
                          children: [
                            const Icon(Icons.local_offer_rounded, color: AppColors.lime),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _offer!,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_suggest.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 8, 4, 12),
                      child: Text(
                        'People also buy',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink),
                      ),
                    ),
                    SizedBox(
                      height: RailProductCard.height,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        itemCount: _suggest.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, i) => LaunchIn(index: i, child: RailProductCard(_suggest[i])),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  // Summary and checkout come last, after the suggestions, so the buyer browses on the way down
                  SectionCard(
                    child: Column(
                      children: [
                        _Row('Subtotal (${cart.count} items)', formatPrice(cart.subtotal)),
                        _Row('Delivery', shipping > 0 ? formatPrice(shipping) : 'FREE'),
                        if (savings > 0) _Row('MRP discount', '− ${formatPrice(savings)}', color: AppColors.coral),
                        const Divider(),
                        _Row('Total', formatPrice(cart.subtotal + shipping), bold: true),
                      ],
                    ),
                  ),
                  if (savings > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SavingsBanner(amount: savings, detail: 'on MRP. Coupons at checkout can save even more'),
                    ),
                  GradientButton(
                    height: 58,
                    onPressed: () => context.push('/checkout'),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('Checkout · ${formatPrice(cart.subtotal + shipping)}'),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward_rounded),
                      ],
                    ),
                  ),
                  SizedBox(height: 24 + MediaQuery.of(context).padding.bottom),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('My Bag'),
          leading: const HomeBackButton(),
          leadingWidth: 58,
          bottom: TabBar(
            indicatorWeight: 3,
            tabs: [
              Tab(text: cart.count > 0 ? 'Bag (${cart.count})' : 'Bag'),
              const Tab(text: 'Orders'),
            ],
          ),
        ),
        // No personalisation scan on the bag itself
        body: ScanScope(enabled: false, child: TabBarView(children: [body, const OrdersScreen(embedded: true)])),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label, value;
  final bool bold;
  final Color? color;
  const _Row(this.label, this.value, {this.bold = false, this.color});
  @override
  Widget build(BuildContext context) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w800, fontSize: 16) : const TextStyle(color: AppColors.muted);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(
            value,
            style: bold ? style : TextStyle(fontWeight: FontWeight.w600, color: color ?? AppColors.text),
          ),
        ],
      ),
    );
  }
}
