import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/personalization_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';

/// Search with a category tab per section: tap a tab or swipe sideways to switch category.
class SearchScreen extends StatefulWidget {
  final String initialQuery, initialSort;
  final String? category, title;

  /// Set by the "Shop by budget" tiles on Home.
  final double? maxPrice;
  const SearchScreen({super.key, this.initialQuery = '', this.initialSort = 'newest', this.category, this.title, this.maxPrice});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> with TickerProviderStateMixin {
  static const _sorts = [('foryou', 'For you'), ('newest', 'Newest'), ('price_asc', 'Price ↑'), ('price_desc', 'Price ↓'), ('rating', 'Rating')];
  // Categories rarely change; keep them for the session so the tabs show at once next time
  static List<Category>? _cachedCategories;

  late final _q = TextEditingController(text: widget.initialQuery);
  final _focus = FocusNode();
  Timer? _rememberTimer;
  late String _query = widget.initialQuery.trim();
  // "For you" is the default once the buyer's bag or wishlist gives us a taste profile
  late String _sort = widget.initialSort != 'newest' && _sorts.any((o) => o.$1 == widget.initialSort)
      ? widget.initialSort
      : (context.read<PersonalizationProvider>().profile.isEmpty ? 'newest' : 'foryou');
  List<Category>? _categories = _cachedCategories;
  TabController? _tabs;
  Timer? _debounce;

  // Smart search: recent searches, suggestions while typing, "did you mean", voice
  static const _recentKey = 'recent_searches_v1';
  List<String> _recent = [];
  List<Map<String, dynamic>> _suggestions = [];
  String? _didYouMean;
  bool _showSuggestions = false;
  Timer? _suggestTimer;
  final _speech = SpeechToText();
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {})); // the history panel follows the focus
    _loadRecent();
    if (_categories != null) _makeTabs();
    api
        .rpc('list_categories')
        .then((d) {
          final list = (d['categories'] as List).map((c) => Category.fromJson(c)).toList();
          _cachedCategories = list;
          if (!mounted || (_categories != null && _categories!.length == list.length)) return;
          setState(() {
            _categories = list;
            _makeTabs();
          });
        })
        .catchError((_) {
          if (mounted && _categories == null) {
            setState(() {
              _categories = const [];
              _makeTabs();
            });
          }
        });
  }

  void _makeTabs() {
    final start = _categories!.indexWhere((c) => c.slug == widget.category || c.id == widget.category);
    _tabs?.dispose();
    _tabs = TabController(length: _categories!.length + 1, vsync: this, initialIndex: start + 1);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _suggestTimer?.cancel();
    _rememberTimer?.cancel();
    _focus.dispose();
    _speech.cancel();
    _tabs?.dispose();
    _q.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    setState(() => _showSuggestions = text.trim().length >= 2); // also shows/hides the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => setState(() => _query = text.trim()));
    // Remember a search once the buyer pauses on it (no need to press Enter)
    _rememberTimer?.cancel();
    if (text.trim().length >= 2) {
      _rememberTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && _q.text.trim() == text.trim()) _remember(text.trim());
      });
    }
    _suggestTimer?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      setState(() {
        _suggestions = [];
        _didYouMean = null;
      });
      return;
    }
    _suggestTimer = Timer(const Duration(milliseconds: 200), () async {
      try {
        final d = await api.rpc('search_suggest', {'p_q': q});
        if (!mounted || _q.text.trim() != q) return;
        setState(() {
          _suggestions = (d['suggestions'] as List).cast<Map<String, dynamic>>();
          _didYouMean = d['didYouMean'];
        });
      } catch (_) {}
    });
  }

  /// Runs a search for [text]: fills the box, remembers it, hides the suggestions.
  void _commit(String text) {
    final t = text.trim();
    _debounce?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    _q.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
    setState(() {
      _query = t;
      _showSuggestions = false;
      _didYouMean = null;
    });
    if (t.isNotEmpty) _remember(t);
  }

  Future<void> _loadRecent() async {
    try {
      final list = (await SharedPreferences.getInstance()).getStringList(_recentKey);
      if (list != null && mounted) setState(() => _recent = list);
    } catch (_) {}
  }

  void _remember(String t) {
    _recent = [t, ..._recent.where((x) => x.toLowerCase() != t.toLowerCase())].take(8).toList();
    SharedPreferences.getInstance().then((p) => p.setStringList(_recentKey, _recent)).catchError((_) => false);
  }

  void _clearRecent() {
    setState(() => _recent = []);
    SharedPreferences.getInstance().then((p) => p.remove(_recentKey)).catchError((_) => false);
  }

  /// Voice search: speak, see the words appear, and the search runs when you stop.
  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) setState(() => _listening = false);
      },
      onError: (_) {
        if (mounted) setState(() => _listening = false);
      },
    );
    if (!ok) {
      if (mounted) showSnack(context, 'Voice search is not available on this phone', error: true);
      return;
    }
    setState(() => _listening = true);
    HapticFeedback.selectionClick();
    await _speech.listen(
      listenOptions: SpeechListenOptions(localeId: 'en_IN', listenFor: const Duration(seconds: 12), pauseFor: const Duration(seconds: 3)),
      onResult: (r) {
        _q.text = r.recognizedWords;
        if (r.finalResult) _commit(r.recognizedWords);
      },
    );
  }

  void _pickSuggestion(Map<String, dynamic> s, List<Category>? cats) {
    switch (s['kind']) {
      case 'product':
        _commit(_q.text);
        context.push('/product/${s['ref']}');
      case 'category':
        final i = cats?.indexWhere((c) => c.slug == s['ref']) ?? -1;
        _commit('');
        if (i >= 0) _tabs?.animateTo(i + 1);
      default:
        _commit(s['text'] as String);
    }
  }

  /// Suggestions while typing, or a spelling fix when nothing matches.
  Widget _suggestPanel(List<Category>? cats) {
    if (!_showSuggestions) return const SizedBox.shrink();
    if (_suggestions.isEmpty) {
      if (_didYouMean == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Material(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _commit(_didYouMean!),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.spellcheck_rounded, size: 18, color: AppColors.primaryDark),
                  const SizedBox(width: 8),
                  Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(text: 'Did you mean '),
                        TextSpan(
                          text: _didYouMean,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const TextSpan(text: '?'),
                      ],
                    ),
                    style: const TextStyle(color: AppColors.primaryDark),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    IconData icon(String k) => switch (k) {
      'category' => Icons.category_outlined,
      'material' => Icons.layers_outlined,
      _ => Icons.search_rounded,
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x14111814), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Column(
        children: [
          for (final s in _suggestions)
            ListTile(
              dense: true,
              leading: Icon(icon(s['kind'] ?? ''), size: 20, color: AppColors.muted),
              title: Text(
                s['text'] ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              trailing: Text(switch (s['kind']) {
                'category' => 'Category',
                'material' => 'Material',
                _ => '',
              }, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
              onTap: () => _pickSuggestion(s, cats),
            ),
        ],
      ),
    );
  }

  void _forget(String t) {
    setState(() => _recent = _recent.where((x) => x != t).toList());
    SharedPreferences.getInstance().then((p) => p.setStringList(_recentKey, _recent)).catchError((_) => false);
  }

  /// Recent searches, shown while the empty search box is focused: tap to search again, the arrow puts it
  /// in the box to edit, swipe or ✕ removes one.
  Widget _historyPanel() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    children: [
      Row(
        children: [
          const Text(
            'Recent searches',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink),
          ),
          const Spacer(),
          TextButton(onPressed: _clearRecent, child: const Text('Clear all')),
        ],
      ),
      const SizedBox(height: 4),
      Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (i, t) in _recent.indexed)
              FadeSlideIn(
                index: i,
                offset: 10,
                child: Dismissible(
                  key: ValueKey('recent-$t'),
                  direction: DismissDirection.endToStart,
                  onDismissed: (_) => _forget(t),
                  background: Container(
                    color: AppColors.coralSoft,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    child: const Icon(Icons.delete_outline_rounded, color: AppColors.coral),
                  ),
                  child: ListTile(
                    leading: const Icon(Icons.history_rounded, color: AppColors.muted),
                    title: Text(
                      t,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    onTap: () => _commit(t),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(Icons.north_west_rounded, size: 18, color: AppColors.muted),
                          onPressed: () {
                            _q.value = TextEditingValue(
                              text: t,
                              selection: TextSelection.collapsed(offset: t.length),
                            );
                            _onChanged(t);
                          },
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.muted),
                          onPressed: () => _forget(t),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      const Text(
        'Try',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.muted),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final label in _suggested) ActionChip(label: Text(label), onPressed: () => _commit(label))],
      ),
    ],
  );

  static const _suggested = ['Bamboo', 'Clay', 'Khadi', 'Coir', 'Soap', 'Coconut', 'Cotton', 'Neem'];

  /// Suggested searches (materials the catalogue really has) as colourful chips; tapping one fills the search box.
  Widget _popular() => SizedBox(
    height: 44,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      children: [
        const Padding(
          padding: EdgeInsets.only(right: 8, top: 7),
          child: Text(
            'Try',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AppColors.muted),
          ),
        ),
        for (final label in _suggested)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Material(
              color: Colors.white,
              shape: const StadiumBorder(side: BorderSide(color: AppColors.border)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () {
                  _q.text = label;
                  setState(() => _query = label);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AppColors.ink),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cats = _categories;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? 'Shop')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: TextField(
              controller: _q,
              focusNode: _focus,
              autofocus: widget.category == null && widget.initialQuery.isEmpty,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: _commit,
              decoration: InputDecoration(
                hintText: 'Search bamboo, clay, cotton…',
                prefixIcon: const Icon(Icons.search_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: const BorderSide(color: AppColors.ink, width: 1.5),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_q.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _q.clear();
                          setState(() {
                            _query = '';
                            _showSuggestions = false;
                            _didYouMean = null;
                          });
                        },
                      ),
                    IconButton(
                      tooltip: 'Search by voice',
                      icon: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded, color: _listening ? AppColors.coral : null),
                      onPressed: _toggleVoice,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
          _suggestPanel(cats),
          if (_focus.hasFocus && _q.text.isEmpty && _recent.isNotEmpty)
            Expanded(child: _historyPanel())
          else ...[
            if (cats == null || _tabs == null)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Shimmer(
                  child: Row(
                    children: [
                      Bone(width: 60, height: 38, radius: 19),
                      SizedBox(width: 8),
                      Bone(width: 110, height: 38, radius: 19),
                      SizedBox(width: 8),
                      Bone(width: 120, height: 38, radius: 19),
                    ],
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  indicator: const BoxDecoration(),
                  splashFactory: NoSplash.splashFactory,
                  overlayColor: WidgetStateProperty.all(Colors.transparent),
                  tabs: [
                    for (var i = 0; i <= cats.length; i++)
                      AnimatedBuilder(
                        animation: _tabs!.animation!,
                        builder: (_, _) {
                          // Follows the swipe: the pill fills in as its page slides into view
                          final t = (1 - (_tabs!.animation!.value - i).abs()).clamp(0.0, 1.0);
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                            decoration: BoxDecoration(
                              color: Color.lerp(Colors.white, AppColors.ink, t),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: Color.lerp(AppColors.border, AppColors.ink, t)!),
                            ),
                            child: Text(
                              i == 0 ? 'All' : cats[i - 1].name,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color.lerp(AppColors.ink, Colors.white, t)),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            if (_query.isEmpty && widget.category == null && widget.maxPrice == null) _popular(),
            FilterChips<String>(options: _sorts, selected: _sort, onSelected: (v) => setState(() => _sort = v)),
            Expanded(
              child: cats == null || _tabs == null
                  ? const CustomScrollView(physics: NeverScrollableScrollPhysics(), slivers: [GridSkeleton()])
                  : TabBarView(
                      controller: _tabs,
                      children: [
                        for (var i = 0; i <= cats.length; i++)
                          _Results(
                            key: ValueKey('${i == 0 ? '' : cats[i - 1].slug}|$_query|$_sort'),
                            category: i == 0 ? null : cats[i - 1].slug,
                            query: _query,
                            sort: _sort,
                            maxPrice: widget.maxPrice,
                          ),
                      ],
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One category's results with paging; kept alive while swiping between tabs.
class _Results extends StatefulWidget {
  final String? category;
  final String query, sort;
  final double? maxPrice;
  const _Results({super.key, required this.category, required this.query, required this.sort, this.maxPrice});

  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> with AutomaticKeepAliveClientMixin {
  final List<Product> _products = [];
  int _total = 0, _page = 1, _pages = 1;
  bool _loading = true, _loadingMore = false;
  bool _fuzzy = false; // nothing matched as typed; these are close spellings
  String? _error;
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _search();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadMore();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<dynamic> _fetch(int page) => api.rpc('list_products', {
    'p_q': widget.query,
    'p_category': widget.category,
    // "For you" fetches newest first and is ranked by taste on the device
    'p_sort': widget.sort == 'foryou' ? 'newest' : widget.sort,
    'p_max_price': widget.maxPrice,
    'p_page': page,
    'p_limit': 20,
  });

  Future<void> _search() async {
    try {
      final data = await _fetch(1);
      if (!mounted) return;
      setState(() {
        _products
          ..clear()
          ..addAll((data['products'] as List).map((p) => Product.fromJson(p)));
        _total = data['total'] ?? 0;
        _fuzzy = data['fuzzy'] == true;
        _pages = data['pages'] ?? 1;
        _page = 1;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _page >= _pages) return;
    _loadingMore = true;
    try {
      final data = await _fetch(_page + 1);
      if (!mounted) return;
      setState(() {
        _products.addAll((data['products'] as List).map((p) => Product.fromJson(p)));
        _page++;
      });
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const CustomScrollView(physics: NeverScrollableScrollPhysics(), slivers: [GridSkeleton()]);
    if (_products.isEmpty) {
      return EmptyState(
        icon: _error != null ? Icons.cloud_off : Icons.search_off,
        title: _error != null ? 'Search failed' : 'No products found',
        message: _error ?? 'Try a different keyword or swipe to another category.',
        actionLabel: _error != null ? 'Retry' : null,
        onAction: _error != null ? _search : null,
      );
    }
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _search,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            sliver: SliverToBoxAdapter(
              child: Text(
                _fuzzy
                    ? 'No exact match for "${widget.query}". Showing $_total close ${_total == 1 ? 'match' : 'matches'}'
                    : '$_total ${_total == 1 ? 'product' : 'products'}',
                style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          ProductGrid(widget.sort == 'foryou' ? context.taste.rank(_products) : _products),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }
}
