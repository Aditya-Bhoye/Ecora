import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/cart_provider.dart';
import '../../state/location_provider.dart';
import '../../state/notifications_provider.dart';
import '../../state/personalization_provider.dart';
import '../../state/recently_viewed_provider.dart';
import '../../state/wishlist_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/hero_banners.dart';
import '../../widgets/motion.dart';
import '../../widgets/promo.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/videos.dart';

/// The current hero slide's colours (deep, light), blended while slides change. The page background,
/// section icons, "See all" pills and other accents below the hero follow it.
final _heroTint = ValueNotifier<(Color, Color)>((AppColors.primaryDark, AppColors.primary));

/// Rebuilds [builder] with the hero colours, easing smoothly from one slide's colours to the next.
class _HeroTinted extends StatelessWidget {
  final Widget Function(BuildContext context, Color deep, Color light) builder;
  const _HeroTinted({required this.builder});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<(Color, Color)>(
    valueListenable: _heroTint,
    builder: (context, t, _) => TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: t.$1),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeInOutCubic,
      builder: (context, deep, _) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: t.$2),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeInOutCubic,
        builder: (context, light, _) => builder(context, deep ?? t.$1, light ?? t.$2),
      ),
    ),
  );
}

class _Section {
  final Category category;
  final int total;
  final List<Product> products;
  _Section(this.category, this.total, this.products);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<_Section> _sections = [];
  List<Coupon> _coupons = [];
  List<Product> _restock = [];
  List<DiyVideo> _videos = [];
  bool _loading = true;
  String? _error;

  final _page = ValueNotifier<double>(0);
  List<HeroSlide> _shownSlides = const [];
  final _scroll = ScrollController();
  // Light status bar icons while the tinted top is behind them
  final _overTint = ValueNotifier<bool>(true);

  static const _cacheKey = 'home_feed_v2';
  static const _welcomeKey = 'welcome_offer_seen';

  @override
  void initState() {
    super.initState();
    // One colour change per slide (when the swipe settles past half way), eased by _HeroTinted
    _page.addListener(() {
      if (_shownSlides.isEmpty) return;
      final next = heroTintAt(_shownSlides, _page.value.roundToDouble());
      if (next != _heroTint.value) _heroTint.value = next;
    });
    _scroll.addListener(() => _overTint.value = _scroll.offset < 300);
    _restore().whenComplete(_load);
    _loadCoupons();
    _loadVideos();
    _loadRestock();
  }

  Future<void> _loadVideos() async {
    final videos = await fetchVideos(limit: 10);
    if (mounted) setState(() => _videos = videos);
  }

  /// Everyday things the buyer bought long enough ago that they may be running low (from real orders).
  Future<void> _loadRestock() async {
    try {
      final d = await api.rpc('my_restock');
      final list = (d['products'] as List).map((p) => Product.fromJson(p)).toList();
      if (mounted) setState(() => _restock = list);
    } catch (_) {}
  }

  Future<void> _loadCoupons() async {
    final coupons = await fetchCoupons();
    if (!mounted) return;
    setState(() => _coupons = coupons);
    await _maybeQuiz();
    _maybeWelcome(coupons);
  }

  /// First visit: once we know the buyer has neither answered nor skipped the taste quiz, open it
  /// (before the welcome offer, so the two never stack).
  Future<void> _maybeQuiz() async {
    final taste = context.read<PersonalizationProvider>();
    for (var i = 0; i < 30 && mounted && !taste.preferencesLoaded; i++) {
      await Future.delayed(const Duration(milliseconds: 300));
    }
    if (!mounted || !taste.needsQuiz) return;
    await Future.delayed(const Duration(milliseconds: 600));
    if (mounted && taste.needsQuiz) await context.push('/taste-quiz');
  }

  /// Once per device: if the server says a coupon already applies to an empty bag (the first-order
  /// offer, for a buyer who has not ordered yet), greet them with it.
  Future<void> _maybeWelcome(List<Coupon> coupons) async {
    if (context.read<AuthProvider>().user == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_welcomeKey) == true) return;
      final offer = coupons.where((c) => c.usable && c.minOrder == 0).firstOrNull;
      if (offer == null) return;
      await prefs.setBool(_welcomeKey, true);
      // Let the feed settle first
      await Future.delayed(const Duration(milliseconds: 1200));
      if (mounted) await showWelcomeOffer(context, offer);
    } catch (_) {}
  }

  /// Shows the last feed straight away (it is refreshed right after), so Home never opens empty.
  Future<void> _restore() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw == null || !mounted || _sections.isNotEmpty) return;
      setState(() {
        _sections = _parse(jsonDecode(raw));
        _loading = false;
      });
    } catch (_) {}
  }

  static List<_Section> _parse(dynamic data) => (data['sections'] as List)
      .map((s) => _Section(Category.fromJson(s['category']), (s['total'] as num).toInt(), (s['products'] as List).map((p) => Product.fromJson(p)).toList()))
      .toList();

  @override
  void dispose() {
    _page.dispose();
    _scroll.dispose();
    _overTint.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('home_feed');
      final sections = _parse(data);
      SharedPreferences.getInstance().then((p) => p.setString(_cacheKey, jsonEncode(data))).catchError((_) => false);
      if (!mounted) return;
      setState(() {
        _sections = sections;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openCategory(Category c) => context.push(Uri(path: '/search', queryParameters: {'category': c.slug, 'title': c.name}).toString());

  /// Slides for the categories the store actually has, plus the delivery promise.
  List<HeroSlide> get _slides {
    final ids = {for (final s in _sections) s.category.slug: s.category.id};
    final taste = context.taste;
    final slides = heroSlides.where((s) => s.categorySlug == null || ids.containsKey(s.categorySlug)).toList();
    // Categories the buyer cares about lead the hero; the delivery promise stays last (stable sort)
    double weight(HeroSlide s) => s.categorySlug == null ? -1 : taste.categoryWeight(ids[s.categorySlug]!);
    final indexed = slides.indexed.toList()..sort((a, b) => weight(b.$2) != weight(a.$2) ? weight(b.$2).compareTo(weight(a.$2)) : a.$1.compareTo(b.$1));
    return [for (final e in indexed) e.$2];
  }

  /// The 4th photo of each product is the in-use shot, which makes the best hero background.
  static String? _lifestyle(Product p) => p.images.length >= 4 ? p.images[3] : p.image;

  Map<String?, HeroOffer> get _offers {
    final offers = <String?, HeroOffer>{};
    for (final s in _sections) {
      if (s.products.isEmpty) continue;
      final hero = s.products.firstWhere((p) => p.images.length >= 4, orElse: () => s.products.first);
      offers[s.category.slug] = HeroOffer(
        image: _lifestyle(hero),
        maxOff: s.products.map((p) => discountPct(p.price, p.mrp)).reduce((a, b) => a > b ? a : b),
        fromPrice: s.products.map((p) => p.price).reduce((a, b) => a < b ? a : b),
      );
    }
    // The delivery slide borrows a second in-use photo from the largest section
    final big = _sections.where((s) => s.products.length > 1).fold<_Section?>(null, (a, s) => a == null || s.total > a.total ? s : a);
    offers[null] = HeroOffer(image: big == null ? null : _lifestyle(big.products[1]));
    return offers;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return ValueListenableBuilder<bool>(
      valueListenable: _overTint,
      builder: (context, overTint, child) =>
          AnnotatedRegion<SystemUiOverlayStyle>(value: overTint ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark, child: child!),
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: Stack(
          children: [
            // The hero's colour carries on down the whole page, softly
            Positioned.fill(
              child: _HeroTinted(
                builder: (context, a, b) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color.lerp(b, AppColors.bg, 0.87)!, Color.lerp(a, AppColors.bg, 0.93)!, Color.lerp(b, AppColors.bg, 0.9)!],
                    ),
                  ),
                ),
              ),
            ),
            // No pull-to-refresh and no bounce: the page stops at the top of the hero
            CustomScrollView(
              controller: _scroll,
              physics: const ClampingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _top(top)),
                if (_loading)
                  const SliverToBoxAdapter(child: HomeSkeleton())
                else if (_error != null && _sections.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(icon: Icons.cloud_off, title: 'Could not load products', message: _error, actionLabel: 'Retry', onAction: _load),
                  )
                else if (_sections.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(icon: Icons.eco_outlined, title: 'The shelves are being stocked', message: 'Products will appear here soon.'),
                  )
                else ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                      child: RepaintBoundary(child: OfferTicker(messages: offerLines(_coupons))),
                    ),
                  ),
                  SliverToBoxAdapter(child: _categories()),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                      child: _HeroTinted(builder: (context, deep, _) => TrustStrip(accent: deep)),
                    ),
                  ),
                  ..._promoSlivers(),
                  // The delivery promise as a photo banner before the category sections
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
                      child: FadeSlideIn(
                        child: ArtBanner(slide: heroSlides.last, onTap: () => context.push('/search')),
                      ),
                    ),
                  ),
                  // Categories the buyer cares about (bag & wishlist) come first
                  for (final (i, s) in _ranked(_sections).indexed)
                    SliverToBoxAdapter(
                      child: RankSwap(
                        index: i,
                        child: KeyedSubtree(key: ValueKey(s.category.id), child: _categoryBand(s, i)),
                      ),
                    ),
                  // Room to scroll clear of the floating glass bar
                  const SliverToBoxAdapter(child: SizedBox(height: navClearance)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Header, search and hero over a backdrop that takes the colour of the current slide.
  Widget _top(double top) {
    final slides = _slides;
    if (_shownSlides.length != slides.length || !_shownSlides.indexed.every((e) => identical(e.$2, slides[e.$1]))) {
      _shownSlides = slides;
      WidgetsBinding.instance.addPostFrameCallback((_) => _heroTint.value = heroTintAt(slides, _page.value.roundToDouble()));
    }
    final heroReady = !_loading && _sections.isNotEmpty;
    final content = Column(
      children: [
        Padding(padding: EdgeInsets.fromLTRB(16, top + 10, 16, 0), child: const _Header()),
        const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 0), child: _Greeting()),
        const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 18), child: _SearchPill()),
        if (!heroReady && _loading) const HeroSkeleton(),
        if (heroReady)
          // Bottom room lets the hero's colour melt into the page instead of stopping at an edge
          Padding(
            padding: const EdgeInsets.only(bottom: 34),
            child: RepaintBoundary(
              child: HeroCarousel(
                slides: slides,
                offers: _offers,
                page: _page,
                onTap: (s) => s.categorySlug == null
                    ? context.push('/search')
                    : context.push(Uri(path: '/search', queryParameters: {'category': s.categorySlug!, 'title': s.categoryTitle!}).toString()),
              ),
            ),
          ),
      ],
    );
    return ValueListenableBuilder<double>(
      valueListenable: _page,
      child: content,
      builder: (context, page, child) {
        final (a, b) = heroTintAt(slides, page);
        return Stack(
          children: [
            // Fills the whole top block and eases through several steps into the page colour,
            // so there is no visible seam between the hero and the sections below
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, 0.4, 0.68, 0.86, 1],
                    colors: [a, b, Color.lerp(b, AppColors.bg, 0.55)!, Color.lerp(b, AppColors.bg, 0.8)!, Color.lerp(b, AppColors.bg, 0.87)!],
                  ),
                ),
              ),
            ),
            // Soft light blooms for the glass to catch
            Positioned(top: -90, right: -70, child: _bloom(260, b.withValues(alpha: 0.9))),
            Positioned(top: top + 40, left: -110, child: _bloom(240, Colors.white.withValues(alpha: 0.10))),
            child!,
          ],
        );
      },
    );
  }

  Widget _bloom(double size, Color color) => IgnorePointer(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
      ),
    ),
  );

  Widget _rail(List<Product> products) => SizedBox(
    height: RailProductCard.height,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: products.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      // Cards keep their state across a re-rank, so a running scan finishes over the new order
      itemBuilder: (_, i) => LaunchIn(
        index: i,
        // A re-rank crossfades each spot to its new product, cascading along the rail
        child: RankSwap(
          index: i,
          child: RailProductCard(products[i], key: ValueKey(products[i].id)),
        ),
      ),
    ),
  );

  /// Deal of the day, coupons, budget tiles and the cross-category rails, all from the live feed.
  /// Sections reordered by how much the buyer's bag and wishlist lean towards each category (stable).
  List<_Section> _ranked(List<_Section> sections) {
    final p = context.taste;
    final indexed = sections.indexed.toList()
      ..sort((a, b) {
        final wa = p.categoryWeight(a.$2.category.id), wb = p.categoryWeight(b.$2.category.id);
        return wa != wb ? wb.compareTo(wa) : a.$1.compareTo(b.$1);
      });
    return [for (final e in indexed) e.$2];
  }

  List<Widget> _promoSlivers() {
    final all = {
      for (final s in _sections)
        for (final p in s.products) p.id: p,
    }.values.toList();
    final deal = dealOfTheDay(all);
    final deals = all.where((p) => p.stock > 0 && discountPct(p.price, p.mrp) >= 10).toList()
      ..sort((a, b) => discountPct(b.price, b.mrp).compareTo(discountPct(a.price, a.mrp)));
    final rated = all.where((p) => p.ratingCount > 0).toList()
      ..sort((a, b) => b.ratingAvg != a.ratingAvg ? b.ratingAvg.compareTo(a.ratingAvg) : b.ratingCount.compareTo(a.ratingCount));
    // Things looked at but not yet in the bag
    final inBag = context.select<CartProvider, String>((c) => c.cart.items.map((i) => i.product.id).join(',')).split(',').toSet();
    final recent = context.watch<RecentlyViewedProvider>().items.where((p) => !inBag.contains(p.id)).toList();
    final because = context.taste.because;
    final picks = context.taste.picks;
    return [
      // Grows open (or closes) smoothly when picks arrive or go, instead of popping in
      SliverToBoxAdapter(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 650),
          curve: Curves.easeInOutCubic,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: picks.isEmpty
                ? const SizedBox(key: ValueKey('no-picks'), width: double.infinity)
                : Column(
                    key: const ValueKey('picks'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SectionTitle(title: 'Picked for you', icon: Icons.auto_awesome_rounded, color: AppColors.primary, subtitle: 'From your eco taste'),
                      _rail(picks),
                    ],
                  ),
          ),
        ),
      ),
      for (final (seed, products) in because)
        SliverToBoxAdapter(
          child: FadeSlideIn(
            key: ValueKey('because-${seed.id}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionTitle(
                  title: 'Because you liked',
                  icon: Icons.favorite_rounded,
                  color: AppColors.coral,
                  subtitle: PersonalizationProvider.shortTitle(seed.title),
                ),
                _rail(products),
              ],
            ),
          ),
        ),
      if (_restock.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: _SectionTitle(title: 'Time to restock', icon: Icons.autorenew_rounded, color: AppColors.info, subtitle: 'You may be running low on these'),
        ),
        SliverToBoxAdapter(child: _rail(_restock)),
      ],
      if (deal != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
            child: FadeSlideIn(child: DealOfTheDay(product: deal)),
          ),
        ),
      if (_coupons.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: _SectionTitle(title: 'Offers for you', icon: Icons.local_offer_outlined, subtitle: 'Tap a coupon to copy the code'),
        ),
        SliverToBoxAdapter(child: CouponRail(coupons: _coupons)),
      ],
      const SliverToBoxAdapter(
        child: _SectionTitle(title: 'Shop by budget', icon: Icons.account_balance_wallet_outlined),
      ),
      const SliverToBoxAdapter(child: _BudgetTiles()),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _FeatureBanner(
            icon: Icons.card_giftcard_rounded,
            title: 'Find the perfect eco gift',
            subtitle: 'Tell us who it\'s for and your budget',
            onTap: () => context.push('/gifts'),
          ),
        ),
      ),
      if (deals.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: _SectionTitle(title: 'Top deals', icon: Icons.sell_outlined, subtitle: 'Biggest price cuts right now'),
        ),
        SliverToBoxAdapter(child: _rail(deals.take(12).toList())),
      ],
      if (rated.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: _SectionTitle(title: 'Top rated', icon: Icons.star_outline_rounded, subtitle: 'Loved by Ecora buyers'),
        ),
        SliverToBoxAdapter(child: _rail(rated.take(12).toList())),
      ],
      if (_videos.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: _SectionTitle(
            title: 'DIY & ideas',
            icon: Icons.play_circle_outline_rounded,
            subtitle: 'Make, reuse and care, plastic-free',
            onSeeAll: () => context.go('/ideas'),
          ),
        ),
        SliverToBoxAdapter(child: VideoRail(videos: context.taste.rankVideos(_videos))),
      ],
      if (recent.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: _SectionTitle(title: 'Continue where you left off', icon: Icons.history_rounded, subtitle: 'Products you looked at'),
        ),
        SliverToBoxAdapter(child: _rail(recent)),
      ],
    ];
  }

  /// One category's rail on a soft band of its own colour.
  Widget _categoryBand(_Section s, int i) {
    final (tint, _) = categoryTint(s.category.slug);
    final art = heroSlides.where((h) => h.categorySlug == s.category.slug && h.art != null).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The category's photo banner opens its section
        if (art != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
            child: FadeSlideIn(
              child: ArtBanner(slide: art, onTap: () => _openCategory(s.category)),
            ),
          ),
        _SectionTitle(
          title: s.category.name,
          icon: categoryIcon(s.category.icon),
          color: tint,
          subtitle: '${s.total} eco products',
          seeAllLabel: 'See all ${s.total}',
          onSeeAll: () => _openCategory(s.category),
        ),
        _rail(context.taste.rank(s.products)),
      ],
    );
  }

  Widget _categories() {
    final chips = _ranked(_sections);
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Shop by category',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.2),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 52,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final s = chips[i];
                final (tint, _) = categoryTint(s.category.slug);
                return Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => _openCategory(s.category),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [tint, Color.lerp(tint, Colors.white, 0.45)!]),
                              shape: BoxShape.circle,
                            ),
                            child: ClipOval(
                              child: s.products.isEmpty
                                  ? ColoredBox(
                                      color: tint,
                                      child: Icon(categoryIcon(s.category.icon), color: Colors.white, size: 20),
                                    )
                                  : ColoredBox(color: Colors.white, child: NetImage(s.products.first.image, width: 38, height: 38)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.category.name,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.ink),
                              ),
                              Text('${s.total} products', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// "Good evening, Asha": a greeting for the time of day, and what the feed below is tuned to.
class _Greeting extends StatelessWidget {
  const _Greeting();

  @override
  Widget build(BuildContext context) {
    final name = context.select<AuthProvider, String>((a) => a.user?.name ?? '').trim().split(' ').first;
    final personal = !context.taste.profile.isEmpty;
    final h = DateTime.now().hour;
    final hello = h < 5 ? 'Good night' : (h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening'));
    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name.isEmpty ? '$hello 🌿' : '$hello, $name 🌿',
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4),
          ),
          const SizedBox(height: 2),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            child: Text(
              personal ? "Here's what fits your eco taste" : 'Small swaps, big difference',
              key: ValueKey(personal),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Delivering to" + city with glass buttons, drawn in white over the tinted top.
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final loc = context.watch<LocationProvider>();
    final user = context.watch<AuthProvider>().user;
    final label = loc.busy
        ? 'Finding you…'
        : (loc.place?.label.isNotEmpty ?? false)
        ? loc.place!.label
        : 'Set your location';

    // Always takes a fresh GPS fix, even when a place is already known
    Future<void> refresh() async {
      final place = await loc.request(live: true);
      if (!context.mounted) return;
      if (place != null) showSnack(context, 'Location updated: ${place.label}');
      if (place == null && loc.status == LocationStatus.failed) {
        showSnack(context, 'Could not get your location. Try again outdoors or with GPS on', error: true);
      }
      if (place == null && context.mounted && (loc.status == LocationStatus.deniedForever || loc.status == LocationStatus.serviceOff)) {
        final open = await confirm(
          context,
          loc.status == LocationStatus.serviceOff ? 'Turn on location' : 'Location is blocked',
          message: loc.status == LocationStatus.serviceOff
              ? 'Location services are off on this phone.'
              : 'Allow Ecora to use your location in the app settings.',
          ok: 'Open settings',
        );
        if (open) await loc.openSettings();
      }
    }

    return Row(
      children: [
        loc.busy
            ? const SizedBox(
                width: 44,
                height: 44,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                ),
              )
            : GlassIconButton(icon: Icons.my_location_rounded, onTap: refresh),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: loc.busy ? null : refresh,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Delivering to', style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.75))),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white),
                  ],
                ),
              ],
            ),
          ),
        ),
        GlassIconButton(
          icon: Icons.notifications_none_rounded,
          count: context.select<NotificationsProvider, int>((n) => n.unread),
          onTap: () => context.push('/inbox'),
        ),
        const SizedBox(width: 8),
        GlassIconButton(icon: Icons.favorite_border_rounded, count: context.watch<WishlistProvider>().count, onTap: () => context.go('/wishlist')),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: () => context.go('/account'),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.8), width: 1.5),
            ),
            child: CircleAvatar(
              radius: 19,
              backgroundColor: AppColors.lime,
              foregroundImage: user?.avatarUrl == null ? null : NetworkImage(user!.avatarUrl!),
              child: Text(
                (user?.name.isNotEmpty ?? false) ? user!.name[0].toUpperCase() : '?',
                style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill();

  @override
  Widget build(BuildContext context) {
    return Glass(
      opacity: 0.78,
      blur: 22,
      shadows: const [BoxShadow(color: Color(0x22000000), blurRadius: 24, offset: Offset(0, 10))],
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => context.push('/search'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, color: AppColors.ink),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Search eco products…',
                    style: TextStyle(color: AppColors.muted, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(color: AppColors.ink, shape: BoxShape.circle),
                  child: const Icon(Icons.tune_rounded, size: 20, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle, seeAllLabel;
  final IconData icon;

  /// Icon disc colour: the category's own tint, or (when null) the current hero colour.
  final Color? color;
  final VoidCallback? onSeeAll;
  const _SectionTitle({required this.title, required this.icon, this.color, this.subtitle, this.seeAllLabel, this.onSeeAll});

  @override
  Widget build(BuildContext context) {
    return FadeSlideIn(
      child: _HeroTinted(
        builder: (context, deep, light) {
          final accent = color ?? deep;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 26, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [accent, Color.lerp(accent, light, 0.6)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.2),
                      ),
                      if (subtitle != null) Text(subtitle!, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                    ],
                  ),
                ),
                if (onSeeAll != null)
                  Material(
                    color: Color.lerp(accent, Colors.white, 0.86),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onSeeAll,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Text(
                          seeAllLabel ?? 'See all',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Price-point tiles that open the catalogue filtered to that budget.
class _BudgetTiles extends StatelessWidget {
  const _BudgetTiles();

  static const _prices = [199, 299, 499, 999];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (var i = 0; i < _prices.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: FadeSlideIn(
                index: i,
                child: Pressable(
                  onTap: () => context.push(
                    Uri(
                      path: '/search',
                      queryParameters: {'max': '${_prices[i]}', 'sort': 'price_desc', 'title': 'Under ${formatPrice(_prices[i])}'},
                    ).toString(),
                  ),
                  child: Container(
                    height: 76,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          'UNDER',
                          style: TextStyle(fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w800, color: AppColors.muted),
                        ),
                        FittedBox(
                          child: _HeroTinted(
                            builder: (context, deep, _) => Text(
                              formatPrice(_prices[i]),
                              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: deep),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A dark call-to-action strip (gift finder).
class _FeatureBanner extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  const _FeatureBanner({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: _HeroTinted(
      builder: (context, deep, light) => Container(
        padding: const EdgeInsets.all(14),
        // Takes the hero's colours, deepened so white text stays readable
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [Color.lerp(deep, AppColors.ink, 0.35)!, deep], begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(color: AppColors.lime, shape: BoxShape.circle),
              child: Icon(icon, color: AppColors.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                  Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.lime),
          ],
        ),
      ),
    ),
  );
}
