import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/wishlist_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/product_widgets.dart';

class WishlistScreen extends StatefulWidget {
  const WishlistScreen({super.key});
  @override
  State<WishlistScreen> createState() => _WishlistScreenState();
}

class _WishlistScreenState extends State<WishlistScreen> {
  List<Product>? _products;
  String? _error;
  Set<String> _loadedIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('get_wishlist');
      if (!mounted) return;
      setState(() {
        _products = (data['products'] as List).map((p) => Product.fromJson(p)).toList();
        _loadedIds = {for (final p in _products!) p.id};
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = context.watch<WishlistProvider>().ids;
    // Something was hearted elsewhere (e.g. on a product page): fetch the new list
    if (_products != null && ids.difference(_loadedIds).isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    // Un-hearting here hides the item right away
    final visible = _products?.where((p) => ids.contains(p.id)).toList();
    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async {
          await context.read<WishlistProvider>().refresh();
          await _load();
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, top + 12, 20, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const HomeBackButton(),
                    const SizedBox(width: 10),
                    const Text(
                      'Wishlist',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.5),
                    ),
                    const SizedBox(width: 10),
                    if (visible != null && visible.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '${visible.length} saved',
                          style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600),
                        ),
                      ),
                    const Spacer(),
                    if ((visible?.where((p) => p.mrp > p.price).length ?? 0) > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: AppColors.coralSoft, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          '${visible?.where((p) => p.mrp > p.price).length ?? 0} on sale',
                          style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w800, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (visible == null && _error == null)
              const GridSkeleton(count: 4)
            else if (visible == null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.cloud_off, title: 'Could not load your wishlist', message: _error, actionLabel: 'Retry', onAction: _load),
              )
            else if (visible.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: 'Nothing saved yet',
                  message: 'Tap the ♡ on any product to keep it here for later.',
                  actionLabel: 'Explore products',
                  onAction: () => context.go('/'),
                ),
              )
            else
              ProductGrid(visible),
            const SliverToBoxAdapter(child: SizedBox(height: navClearance)),
          ],
        ),
      ),
    );
  }
}
