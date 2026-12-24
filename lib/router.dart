import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'core/theme.dart';
import 'models/models.dart';
import 'screens/admin/admin_screens.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/become_seller_screen.dart';
import 'screens/auth/location_screen.dart';
import 'screens/personal/eco_journey_screen.dart';
import 'screens/personal/gift_finder_screen.dart';
import 'screens/personal/inbox_screen.dart';
import 'screens/personal/my_taste_screen.dart';
import 'screens/personal/taste_quiz_screen.dart';
import 'screens/seller/product_form_screen.dart';
import 'screens/seller/seller_screens.dart';
import 'screens/shop/address_form_screen.dart';
import 'screens/shop/checkout_screen.dart';
import 'screens/shop/compare_screen.dart';
import 'screens/shop/ideas_screen.dart';
import 'screens/shop/order_detail_screen.dart';
import 'screens/shop/order_success_screen.dart';
import 'screens/shop/product_detail_screen.dart';
import 'screens/shop/search_screen.dart';
import 'screens/tabs/account_screen.dart';
import 'screens/tabs/cart_screen.dart';
import 'screens/tabs/home_screen.dart';
import 'screens/tabs/wishlist_screen.dart';
import 'state/auth_provider.dart';
import 'state/cart_provider.dart';
import 'state/compare_provider.dart';
import 'state/location_provider.dart';
import 'widgets/common.dart';
import 'widgets/glass.dart';
import 'widgets/motion.dart';
import 'widgets/sheet_page.dart';
import 'widgets/videos.dart';

final _rootKey = GlobalKey<NavigatorState>();

const _tabs = ['/', '/ideas', '/account'];

GoRouter createRouter(AuthProvider auth, LocationProvider location) {
  return GoRouter(
    navigatorKey: _rootKey,
    refreshListenable: Listenable.merge([auth, location]),
    redirect: (context, state) {
      final loc = state.matchedLocation;
      // First launch: ask for location before anything else
      if (!location.askedOnce) return loc == '/location' ? null : '/location';
      if (loc == '/location') return auth.loggedIn ? '/' : '/login';
      // Everything requires a signed-in user; the sign-in screen is the start screen otherwise
      if (!auth.loggedIn) return loc == '/login' ? null : '/login';
      // Orders live inside the Bag page
      if (loc == '/orders') return '/cart?tab=orders';
      if (loc == '/login') return '/';
      if (loc.startsWith('/seller') && !(auth.isSeller || auth.isAdmin)) return '/';
      if (loc.startsWith('/admin') && !auth.isAdmin) return '/';
      if (loc == '/become-seller' && (auth.isSeller || auth.isAdmin)) return '/seller';
      return null;
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) => MainShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/', pageBuilder: (_, s) => _fadeTab(s, const HomeScreen())),
          GoRoute(
            path: '/ideas',
            pageBuilder: (_, s) => _fadeTab(s, IdeasScreen(tag: s.uri.queryParameters['tag'])),
          ),
          GoRoute(path: '/account', pageBuilder: (_, s) => _fadeTab(s, const AccountScreen())),
          GoRoute(path: '/wishlist', pageBuilder: (_, s) => _fadeTab(s, const WishlistScreen())),
          GoRoute(
            path: '/cart',
            pageBuilder: (_, s) =>
                _fadeTab(s, CartScreen(initialTab: s.uri.queryParameters['tab'] == 'orders' ? 1 : 0), key: ValueKey('cart-${s.uri.queryParameters['tab']}')),
          ),
        ],
      ),
      GoRoute(path: '/location', parentNavigatorKey: _rootKey, builder: (_, _) => const LocationScreen()),
      GoRoute(path: '/login', parentNavigatorKey: _rootKey, builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/become-seller', parentNavigatorKey: _rootKey, builder: (_, _) => const BecomeSellerScreen()),
      // Search left the bottom bar; old links land on the full search page
      GoRoute(path: '/discover', parentNavigatorKey: _rootKey, redirect: (_, _) => '/search'),
      // Product pages open as a bottom-up sheet that becomes a full page as you scroll
      GoRoute(
        path: '/product/:id',
        parentNavigatorKey: _rootKey,
        pageBuilder: (_, s) => SheetPage(
          key: s.pageKey,
          child: ProductDetailScreen(id: s.pathParameters['id']!, initial: s.extra is Product ? s.extra as Product : null),
        ),
      ),
      GoRoute(
        path: '/search',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => SearchScreen(
          initialQuery: s.uri.queryParameters['q'] ?? '',
          category: s.uri.queryParameters['category'],
          title: s.uri.queryParameters['title'],
          initialSort: s.uri.queryParameters['sort'] ?? 'newest',
          maxPrice: double.tryParse(s.uri.queryParameters['max'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/checkout',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => CheckoutScreen(productId: s.uri.queryParameters['productId'], qty: int.tryParse(s.uri.queryParameters['qty'] ?? '') ?? 1),
      ),
      GoRoute(path: '/address/new', parentNavigatorKey: _rootKey, builder: (_, _) => const AddressFormScreen()),
      GoRoute(
        path: '/order/:id',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => OrderDetailScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/order-success/:id',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => OrderSuccessScreen(id: s.pathParameters['id']!),
      ),
      GoRoute(path: '/seller', parentNavigatorKey: _rootKey, builder: (_, _) => const SellerDashboardScreen()),
      GoRoute(path: '/seller/products', parentNavigatorKey: _rootKey, builder: (_, _) => const SellerProductsScreen()),
      GoRoute(
        path: '/seller/product-form',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => ProductFormScreen(id: s.uri.queryParameters['id']),
      ),
      GoRoute(path: '/seller/orders', parentNavigatorKey: _rootKey, builder: (_, _) => const SellerOrdersScreen()),
      GoRoute(path: '/admin', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminDashboardScreen()),
      GoRoute(path: '/admin/products', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminProductsScreen()),
      GoRoute(path: '/admin/users', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminUsersScreen()),
      GoRoute(path: '/admin/orders', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminOrdersScreen()),
      GoRoute(
        path: '/taste-quiz',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => TasteQuizScreen(editing: s.uri.queryParameters['edit'] == '1'),
      ),
      GoRoute(path: '/gifts', parentNavigatorKey: _rootKey, builder: (_, _) => const GiftFinderScreen()),
      GoRoute(path: '/compare', parentNavigatorKey: _rootKey, builder: (_, _) => const CompareScreen()),
      GoRoute(path: '/inbox', parentNavigatorKey: _rootKey, builder: (_, _) => const InboxScreen()),
      GoRoute(path: '/my-taste', parentNavigatorKey: _rootKey, builder: (_, _) => const MyTasteScreen()),
      GoRoute(path: '/eco-journey', parentNavigatorKey: _rootKey, builder: (_, _) => const EcoJourneyScreen()),
      GoRoute(path: '/admin/videos', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminVideosScreen()),
      GoRoute(path: '/admin/offers', parentNavigatorKey: _rootKey, builder: (_, _) => const AdminOffersScreen()),
      GoRoute(
        path: '/admin/video-form',
        parentNavigatorKey: _rootKey,
        builder: (_, s) => AdminVideoFormScreen(video: s.extra is DiyVideo ? s.extra as DiyVideo : null),
      ),
      // The video travels as `extra`; without it (e.g. after a restart) fall back to the Ideas page
      GoRoute(
        path: '/video',
        parentNavigatorKey: _rootKey,
        redirect: (_, s) => s.extra is DiyVideo ? null : '/ideas',
        builder: (_, s) => VideoPlayerScreen(video: s.extra as DiyVideo),
      ),
    ],
  );
}

/// Tabs cross-fade with a slight lift instead of switching abruptly.
CustomTransitionPage<void> _fadeTab(GoRouterState s, Widget child, {LocalKey? key}) => CustomTransitionPage(
  key: key ?? s.pageKey,
  transitionDuration: const Duration(milliseconds: 280),
  reverseTransitionDuration: const Duration(milliseconds: 200),
  child: child,
  transitionsBuilder: (_, a, _, child) {
    final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: c,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(c),
        child: child,
      ),
    );
  },
);

class MainShell extends StatelessWidget {
  final String location;
  final Widget child;
  const MainShell({super.key, required this.location, required this.child});

  static const _items = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.play_circle_outline_rounded, Icons.play_circle_rounded, 'DIY'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Account'),
  ];

  static const _barShadow = [
    BoxShadow(color: Color(0x40111814), blurRadius: 28, offset: Offset(0, 12)),
    BoxShadow(color: Color(0x1A111814), blurRadius: 6, offset: Offset(0, 2)),
  ];

  @override
  Widget build(BuildContext context) {
    final index = _tabs.indexOf(location);
    final cart = context.watch<CartProvider>().cart;
    final comparing = context.watch<CompareProvider>().items;
    // The bag page has its own checkout at the end, so the bar slides away there
    final onBag = location == '/cart';
    // Back on any tab lands on Home first; only Home leaves the app. The listener catches the back
    // gesture and button before anything else, so a tab can never close the app.
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (location == '/' || GoRouter.of(context).canPop()) return false;
        context.go('/');
        return true;
      },
      child: PopScope(
        canPop: location == '/',
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) context.go('/');
        },
        child: Scaffold(
          body: child,
          backgroundColor: AppColors.bg,
          // Content scrolls underneath the floating bar
          extendBody: true,
          bottomNavigationBar: Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 10 + MediaQuery.of(context).padding.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Just above the bar: the bag / compare bubbles (nothing when both are empty).
                // The whole row tucks away on the bag page, where the bar slides away too.
                AnimatedSize(
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: onBag
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          // Keeps the pills' sliding and swapping off the page behind them
                          child: RepaintBoundary(
                            child: _BubbleDock(bag: cart.items, bagCount: cart.count, comparing: comparing),
                          ),
                        ),
                ),
                IgnorePointer(
                  ignoring: onBag,
                  child: AnimatedSlide(
                    offset: onBag ? const Offset(0, 1.8) : Offset.zero,
                    duration: const Duration(milliseconds: 650),
                    curve: onBag ? Curves.easeInOutCubic : Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: onBag ? 0 : 1,
                      duration: const Duration(milliseconds: 650),
                      curve: Curves.easeInOutCubic,
                      child: RepaintBoundary(
                        child: Glass.dark(
                          shadows: _barShadow,
                          child: SizedBox(
                            height: 64,
                            child: Padding(
                              padding: const EdgeInsets.all(7),
                              child: Row(
                                children: [
                                  for (var i = 0; i < _items.length; i++)
                                    _NavItem(
                                      icon: i == index ? _items[i].$2 : _items[i].$1,
                                      label: _items[i].$3,
                                      active: i == index,
                                      onTap: () => context.go(_tabs[i]),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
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

enum _Front { bag, compare }

/// The row just above the nav bar. The bag or the compare pill sits
/// in the middle; when both exist only one is shown and the other tucks into a small cylinder notch at
/// the left edge. Tapping the notch swaps them: the front pill slides back into the notch as the other
/// one slides out of it. Whatever the buyer just added comes to the front by itself.
class _BubbleDock extends StatefulWidget {
  final List<CartItem> bag;
  final int bagCount;
  final List<Product> comparing;
  const _BubbleDock({required this.bag, required this.bagCount, required this.comparing});

  @override
  State<_BubbleDock> createState() => _BubbleDockState();
}

class _BubbleDockState extends State<_BubbleDock> {
  _Front _front = _Front.bag;

  @override
  void didUpdateWidget(_BubbleDock old) {
    super.didUpdateWidget(old);
    if (widget.comparing.length > old.comparing.length) _front = _Front.compare;
    if (widget.bagCount > old.bagCount) _front = _Front.bag;
  }

  @override
  Widget build(BuildContext context) {
    final hasBag = widget.bag.isNotEmpty, hasCompare = widget.comparing.isNotEmpty;
    final front = !hasBag
        ? (hasCompare ? _Front.compare : null)
        : !hasCompare
        ? _Front.bag
        : _front;
    final both = hasBag && hasCompare;
    final tucked = front == _Front.bag ? _Front.compare : _Front.bag;
    if (front == null) return const SizedBox(width: double.infinity);
    return LayoutBuilder(
      builder: (context, c) => SizedBox(
        width: double.infinity,
        height: 64,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            // Front pill, centred; kept clear of the notch
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(120, c.maxWidth - 2 * 74)),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 480),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(-0.9, 0), end: Offset.zero).animate(a),
                    child: ScaleTransition(scale: Tween(begin: 0.55, end: 1.0).animate(a), child: child),
                  ),
                ),
                child: switch (front) {
                  _Front.bag => FittedBox(
                    key: const ValueKey(_Front.bag),
                    fit: BoxFit.scaleDown,
                    child: _BagBubbles(items: widget.bag, count: widget.bagCount),
                  ),
                  _Front.compare => FittedBox(
                    key: const ValueKey(_Front.compare),
                    fit: BoxFit.scaleDown,
                    child: _CompareBubble(items: widget.comparing),
                  ),
                },
              ),
            ),
            // The other pill, tucked into a notch on the screen's left edge
            Positioned(
              left: -18,
              top: 7,
              child: AnimatedSlide(
                offset: both ? Offset.zero : const Offset(-1.2, 0),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                child: IgnorePointer(
                  ignoring: !both,
                  child: _Notch(
                    kind: tucked,
                    product: tucked == _Front.bag ? (widget.bag.isEmpty ? null : widget.bag.first.product) : widget.comparing.firstOrNull,
                    count: tucked == _Front.bag ? widget.bagCount : widget.comparing.length,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _front = tucked);
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Half-cylinder tab on the left edge holding the pill that isn't in front: its first product's photo,
/// a small bag / compare mark and the count.
class _Notch extends StatelessWidget {
  final _Front kind;
  final Product? product;
  final int count;
  final VoidCallback onTap;
  const _Notch({required this.kind, required this.product, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Glass.dark(
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(26)),
        // Tint, not a blur: see _CompareBubble
        blur: 0,
        opacity: 0.74,
        shadows: MainShell._barShadow,
        child: SizedBox(
          width: 64,
          height: 50,
          child: Padding(
            padding: const EdgeInsets.only(left: 18, right: 6),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              transitionBuilder: (c, a) => ScaleTransition(
                scale: a,
                child: FadeTransition(opacity: a, child: c),
              ),
              child: Stack(
                key: ValueKey('$kind${product?.id}'),
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (product != null)
                    _Bubble(product!, size: 36, dim: false)
                  else
                    Icon(kind == _Front.bag ? Icons.shopping_bag_rounded : Icons.compare_arrows_rounded, color: Colors.white, size: 21),
                  Positioned(
                    left: -2,
                    bottom: 2,
                    child: Container(
                      width: 17,
                      height: 17,
                      decoration: BoxDecoration(
                        color: AppColors.ink,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Icon(kind == _Front.bag ? Icons.shopping_bag_rounded : Icons.compare_arrows_rounded, color: Colors.white, size: 10),
                    ),
                  ),
                  Positioned(
                    right: -4,
                    top: 0,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 16),
                      height: 16,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(8)),
                      child: Text(
                        '$count',
                        style: const TextStyle(fontSize: 10, height: 1, fontWeight: FontWeight.w800, color: AppColors.ink),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Black pill for products picked to compare: their photos and "Compare 2 ›" (or "Add 1 more").
class _CompareBubble extends StatelessWidget {
  final List<Product> items;
  const _CompareBubble({required this.items});

  @override
  Widget build(BuildContext context) {
    final ready = items.length >= 2;
    return Pressable(
      onTap: () => ready ? context.push('/compare') : null,
      child: Glass.dark(
        // Floats above the nav bar's own glass: a second backdrop blur here would blur the
        // scrolling page twice over on every frame, so this one tints instead
        blur: 0,
        opacity: 0.74,
        shadows: MainShell._barShadow,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 9, 6, 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, p) in items.indexed) Align(widthFactor: i == items.length - 1 ? 1 : 0.6, child: _Bubble(p, size: 46, dim: false)),
                const SizedBox(width: 8),
                Text(
                  ready ? 'Compare ${items.length}' : 'Add 1 more',
                  style: TextStyle(color: ready ? AppColors.lime : Colors.white70, fontWeight: FontWeight.w800, fontSize: 13),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Clear compare',
                  onPressed: () => context.read<CompareProvider>().clear(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white54, size: 18),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Black pill with the bag's products as overlapping round photos: the first one added in front,
/// later ones tucked behind it. Floats above the nav bar; tap to open the bag.
class _BagBubbles extends StatelessWidget {
  final List<CartItem> items;
  final int count;
  const _BagBubbles({required this.items, required this.count});

  static const _size = 46.0, _step = 20.0, _maxShown = 3;

  @override
  Widget build(BuildContext context) {
    final shown = items.take(_maxShown).toList();
    return Pressable(
      onTap: () => context.go('/cart'),
      child: Glass.dark(
        // Tint, not a blur: see _CompareBubble
        blur: 0,
        opacity: 0.74,
        shadows: MainShell._barShadow,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 9, 14, 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutCubic,
                  width: _size + _step * (shown.length - 1),
                  height: _size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Painted last-to-first so the first product sits on top
                      for (var i = shown.length - 1; i >= 0; i--)
                        AnimatedPositioned(
                          key: ValueKey(shown[i].product.id),
                          duration: const Duration(milliseconds: 380),
                          curve: Curves.easeOutCubic,
                          left: i * _step,
                          top: 0,
                          child: _Bubble(shown[i].product, size: _size, dim: i > 0),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                      child: Text(
                        '$count',
                        key: ValueKey(count),
                        style: const TextStyle(fontSize: 16, height: 1.1, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    ),
                    Text(
                      count == 1 ? 'item' : 'items',
                      style: const TextStyle(fontSize: 10.5, height: 1.1, fontWeight: FontWeight.w700, color: Colors.white60),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One product photo in a white ring; pops in when it first appears.
class _Bubble extends StatelessWidget {
  final Product product;
  final double size;
  final bool dim;
  const _Bubble(this.product, {required this.size, required this.dim});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutBack,
      builder: (_, t, child) => Transform.scale(scale: t, child: child),
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(2.5),
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x29111814), blurRadius: 8, offset: Offset(2, 3))],
        ),
        child: ClipOval(
          child: Stack(
            fit: StackFit.expand,
            children: [
              NetImage(product.image, width: size, height: size),
              if (dim) const ColoredBox(color: Color(0x1A111814)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One tab. The active tab widens into a dark pill with its label; widths, colours and the label
/// animate together, so the pill glides from tab to tab instead of jumping.
class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _NavItem({required this.icon, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: active ? 1 : 0),
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeOutQuart,
      builder: (context, t, _) {
        final fg = Color.lerp(Colors.white.withValues(alpha: 0.65), AppColors.ink, t)!;
        return Expanded(
          // Old and new tab animate in step, so the total width stays constant
          flex: 1000 + (1000 * t).round(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(color: Color.lerp(Colors.transparent, AppColors.lime, t), borderRadius: BorderRadius.circular(999)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 22, color: fg),
                  if (t > 0.01)
                    Flexible(
                      child: ClipRect(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: t,
                          child: Opacity(
                            opacity: t,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                label,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w800, fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
