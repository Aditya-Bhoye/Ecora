import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/product_widgets.dart';

const _activeStatuses = ['placed', 'confirmed', 'shipped'];

class SellerDashboardScreen extends StatefulWidget {
  const SellerDashboardScreen({super.key});
  @override
  State<SellerDashboardScreen> createState() => _SellerDashboardScreenState();
}

class _SellerDashboardScreenState extends State<SellerDashboardScreen> {
  List<Product> _products = [];
  List<Order> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([api.rpc('my_products'), api.rpc('seller_orders')]);
      if (!mounted) return;
      setState(() {
        _products = (r[0]['products'] as List).map((p) => Product.fromJson(p)).toList();
        _orders = (r[1]['orders'] as List).map((o) => Order.fromJson(o)).toList();
      });
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _open(String path) async {
    await context.push(path);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user!;
    final live = _products.where((p) => p.status == 'approved').length;
    final pending = _products.where((p) => p.status == 'pending').length;
    final lowStock = _products.where((p) => p.status == 'approved' && p.stock < 5).length;
    final active = _orders.where((o) => _activeStatuses.contains(o.status)).length;
    final sales = _orders.where((o) => !o.isCancelled).fold<double>(0, (s, o) => s + (o.sellerTotal ?? 0));

    return Scaffold(
      appBar: AppBar(title: const Text('Seller dashboard')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(user.storeName ?? user.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const Text("Here's how your store is doing", style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.6,
              children: [
                StatTile(icon: Icons.payments, label: 'Total sales', value: formatPrice(sales)),
                StatTile(icon: Icons.inventory_2, label: 'Active orders', value: '$active', tone: AppColors.info),
                StatTile(icon: Icons.check_circle, label: 'Live products', value: '$live'),
                StatTile(icon: Icons.schedule, label: 'Pending approval', value: '$pending', tone: AppColors.warning),
              ],
            ),
            if (lowStock > 0)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  '⚠️ $lowStock product(s) are low on stock',
                  style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: () => _open('/seller/product-form'), icon: const Icon(Icons.add), label: const Text('Add new product')),
            const SizedBox(height: 16),
            NavTile(icon: Icons.sell, label: 'My products', sub: '${_products.length} listings', onTap: () => _open('/seller/products')),
            NavTile(icon: Icons.receipt_long, label: 'Orders received', sub: 'Confirm, ship & deliver', badge: active, onTap: () => _open('/seller/orders')),
          ],
        ),
      ),
    );
  }
}

class SellerProductsScreen extends StatefulWidget {
  const SellerProductsScreen({super.key});
  @override
  State<SellerProductsScreen> createState() => _SellerProductsScreenState();
}

class _SellerProductsScreenState extends State<SellerProductsScreen> {
  List<Product>? _products;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('my_products');
      if (mounted) setState(() => _products = (data['products'] as List).map((p) => Product.fromJson(p)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _products ??= []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  Future<void> _edit([String? id]) async {
    await context.push(id == null ? '/seller/product-form' : '/seller/product-form?id=$id');
    _load();
  }

  Future<void> _delete(Product p) async {
    if (!await confirm(context, 'Delete product?', message: p.title, ok: 'Delete', danger: true)) return;
    try {
      await api.rpc('delete_product', {'p_id': p.id});
      _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _products;
    int count(String s) => all == null ? 0 : (s == 'all' ? all.length : all.where((p) => p.status == s).length);
    final shown = all == null ? <Product>[] : (_filter == 'all' ? all : all.where((p) => p.status == _filter).toList());

    return Scaffold(
      appBar: AppBar(title: const Text('My products')),
      floatingActionButton: FloatingActionButton(
        onPressed: _edit,
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: all == null
          ? const Loading()
          : Column(
              children: [
                FilterChips<String>(
                  options: [
                    for (final s in ['all', 'approved', 'pending', 'rejected']) (s, '${capitalize(s)} (${count(s)})'),
                  ],
                  selected: _filter,
                  onSelected: (v) => setState(() => _filter = v),
                ),
                Expanded(
                  child: shown.isEmpty
                      ? EmptyState(
                          icon: Icons.sell_outlined,
                          title: 'No products here',
                          message: 'List your first eco-friendly product. It goes live after admin approval.',
                          actionLabel: 'Add product',
                          onAction: _edit,
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
                            children: [
                              for (final p in shown)
                                ProductRow(
                                  p,
                                  onTap: () => _edit(p.id),
                                  actions: [
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 34)),
                                      onPressed: () => _edit(p.id),
                                      child: const Text('Edit'),
                                    ),
                                    TextButton(
                                      onPressed: () => _delete(p),
                                      child: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                                    ),
                                  ],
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

class SellerOrdersScreen extends StatefulWidget {
  const SellerOrdersScreen({super.key});
  @override
  State<SellerOrdersScreen> createState() => _SellerOrdersScreenState();
}

class _SellerOrdersScreenState extends State<SellerOrdersScreen> {
  List<Order>? _orders;
  String _filter = 'active';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('seller_orders');
      if (mounted) setState(() => _orders = (data['orders'] as List).map((o) => Order.fromJson(o)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _orders ??= []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = (_orders ?? []).where((o) {
      if (_filter == 'all') return true;
      if (_filter == 'active') return _activeStatuses.contains(o.status);
      return o.status == _filter;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Orders received')),
      body: _orders == null
          ? const Loading()
          : Column(
              children: [
                FilterChips<String>(
                  options: const [('active', 'To fulfil'), ('delivered', 'Delivered'), ('cancelled', 'Cancelled'), ('all', 'All')],
                  selected: _filter,
                  onSelected: (v) => setState(() => _filter = v),
                ),
                Expanded(
                  child: shown.isEmpty
                      ? const EmptyState(icon: Icons.receipt_long_outlined, title: 'No orders', message: 'Orders for your products appear here.')
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            children: [for (final o in shown) OrderTile(o, amount: o.sellerTotal, subtitle: o.buyerName, onReturn: _load)],
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}
