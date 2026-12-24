import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/models.dart';
import 'cart_provider.dart';
import 'wishlist_provider.dart';

/// What the buyer's bag and wishlist say about their taste (from `my_picks`), used to rank lists locally.
/// The weights match the server: category weight, +2 per shared material word, +1 inside the price band.
class TasteProfile {
  final Map<String, double> categories;
  final Set<String> materials;

  /// What came from the taste quiz (the rest was learned from the bag and wishlist).
  final Set<String> quizCategories, quizMaterials;
  final double? priceLow, priceHigh;
  const TasteProfile({
    this.categories = const {},
    this.materials = const {},
    this.quizCategories = const {},
    this.quizMaterials = const {},
    this.priceLow,
    this.priceHigh,
  });

  bool get isEmpty => categories.isEmpty && materials.isEmpty;

  factory TasteProfile.fromJson(Map<String, dynamic> j) => TasteProfile(
    categories: {for (final c in (j['categories'] as List? ?? const [])) c['id'].toString(): (c['weight'] as num).toDouble()},
    materials: {for (final m in (j['materials'] as List? ?? const [])) m.toString()},
    quizCategories: {for (final c in (j['quizCategories'] as List? ?? const [])) c.toString()},
    quizMaterials: {for (final m in (j['quizMaterials'] as List? ?? const [])) m.toString()},
    priceLow: (j['priceLow'] as num?)?.toDouble(),
    priceHigh: (j['priceHigh'] as num?)?.toDouble(),
  );

  static final _split = RegExp(r'[^a-z]+');

  Set<String> wordsOf(Product p) => p.eco.materials.toLowerCase().split(_split).toSet();

  /// Same category as, or a shared material with, something in the bag or wishlist.
  bool matches(Product p) {
    if ((categories[p.categoryId] ?? 0) > 0) return true;
    if (materials.isEmpty) return false;
    return p.eco.materials.toLowerCase().split(_split).any(materials.contains);
  }

  double score(Product p) {
    var s = categories[p.categoryId] ?? 0;
    if (materials.isNotEmpty) {
      final words = p.eco.materials.toLowerCase().split(_split).toSet();
      s += 2 * words.where(materials.contains).length;
    }
    if (priceLow != null && priceHigh != null && p.price >= priceLow! && p.price <= priceHigh!) s += 1;
    return s;
  }
}

/// Personalisation driven by the bag and wishlist. Whenever their contents change, every product card
/// plays a rainbow scan ([scanning]); afterwards the taste profile and [picks] are refreshed and
/// [version] bumps so ranked lists reshuffle.
class PersonalizationProvider extends ChangeNotifier {
  static const _minScan = Duration(milliseconds: 1600);
  static const _settle = Duration(milliseconds: 1100);

  TasteProfile profile = const TasteProfile();
  List<Product> picks = [];

  /// "Because you liked …" rows: a recently added bag or wishlist item and products like it.
  List<(Product seed, List<Product> products)> because = [];

  /// Taste-quiz answers; [preferencesLoaded] turns true once they have been fetched for this user.
  Preferences? preferences;
  bool preferencesLoaded = false;
  bool scanning = false;
  int version = 0;

  String? _signature, _user;
  Set<String> _seeds = {};
  int _run = 0;
  bool _known = false; // the first signature for each user loads silently
  Timer? _debounce;
  bool _disposed = false;

  /// Called by ProxyProvider whenever the cart or wishlist notifies. Only the set of product ids counts,
  /// so changing a quantity does not trigger a scan.
  void update(CartProvider cart, WishlistProvider wishlist) {
    if (cart.userId != _user) {
      _user = cart.userId;
      _known = false;
      _signature = null;
      preferences = null;
      preferencesLoaded = false;
    }
    // Wait until both have loaded for this user, so the initial load never looks like a change
    if (!cart.loaded || !wishlist.loaded) return;
    final ids = {...cart.cart.items.map((i) => i.product.id), ...wishlist.ids}.toList()..sort();
    _seeds = ids.toSet();
    final sig = ids.join(',');
    if (sig == _signature) return;
    final first = !_known;
    _signature = sig;
    _known = true;
    _debounce?.cancel();
    if (_user == null) {
      // Signed out: back to the default order
      _debounce = Timer(const Duration(milliseconds: 350), () => _refresh(scan: false, empty: true));
    } else {
      // Merge bursts such as "Add all 3" into one scan
      _debounce = Timer(const Duration(milliseconds: 350), () => _refresh(scan: !first));
    }
  }

  /// Ranks [products] by taste, keeping the original order for ties. Unchanged when there is no profile.
  List<Product> rank(List<Product> products) {
    if (profile.isEmpty || products.length < 2) return products;
    final indexed = [for (var i = 0; i < products.length; i++) (i, products[i], profile.score(products[i]))];
    indexed.sort((a, b) => b.$3 != a.$3 ? b.$3.compareTo(a.$3) : a.$1.compareTo(b.$1));
    return [for (final e in indexed) e.$2];
  }

  /// Whether to tag [p] "For you": it matches the buyer's taste and is not already in their bag or wishlist.
  bool isForYou(Product p) => !scanning && !profile.isEmpty && !_seeds.contains(p.id) && profile.matches(p);

  /// True once we know this buyer has neither answered nor skipped the taste quiz.
  bool get needsQuiz => _user != null && preferencesLoaded && !(preferences?.settled ?? false);

  /// Re-reads the taste (after the quiz or an edit), with the scan and reshuffle when [scan] is true.
  Future<void> reload({bool scan = true}) {
    _debounce?.cancel();
    return _refresh(scan: scan);
  }

  /// Saves quiz answers (or a skip) and re-personalises with a scan.
  Future<void> savePreferences({List<String> categories = const [], List<String> materials = const [], double? budget, bool skipped = false}) async {
    final d = await api.rpc('save_preferences', {'p_categories': categories, 'p_materials': materials, 'p_budget': budget, 'p_skipped': skipped});
    preferences = Preferences.fromJson(Map<String, dynamic>.from(d['preferences']));
    preferencesLoaded = true;
    _notify();
    if (!skipped) unawaited(reload());
  }

  /// One plain-language reason [p] is shown "for you", or null when it is not a match.
  String? reasonFor(Product p) {
    for (final (seed, products) in because) {
      if (products.any((x) => x.id == p.id)) return 'Because you saved ${shortTitle(seed.title)}';
    }
    final words = profile.wordsOf(p);
    final quizWord = words.where(profile.quizMaterials.contains).firstOrNull;
    if (quizWord != null) return 'You told us you love ${quizWord[0].toUpperCase()}${quizWord.substring(1)}';
    if (profile.quizCategories.contains(p.categoryId)) return 'From your taste quiz: ${p.categoryName}';
    final learned = words.where(profile.materials.contains).firstOrNull;
    if (learned != null) return 'Matches the $learned things in your bag & wishlist';
    if ((profile.categories[p.categoryId] ?? 0) > 0) return "You've been browsing ${p.categoryName}";
    final lo = profile.priceLow, hi = profile.priceHigh;
    if (lo != null && hi != null && p.price >= lo && p.price <= hi) return 'Within your usual budget';
    return null;
  }

  /// A product title cut to its name, e.g. "Bamboo Cutting Board" from "Bamboo Cutting Board – Large".
  static String shortTitle(String title) {
    final t = title.split(RegExp(r' [–(-] ')).first.trim();
    return t.length > 28 ? '${t.substring(0, 27)}…' : t;
  }

  /// DIY videos ordered by how many of their materials match the buyer's taste (stable).
  List<DiyVideo> rankVideos(List<DiyVideo> videos) {
    if (profile.materials.isEmpty || videos.length < 2) return videos;
    final indexed = [for (var i = 0; i < videos.length; i++) (i, videos[i], videos[i].tags.where(profile.materials.contains).length)];
    indexed.sort((a, b) => b.$3 != a.$3 ? b.$3.compareTo(a.$3) : a.$1.compareTo(b.$1));
    return [for (final e in indexed) e.$2];
  }

  /// Category weight for ordering whole sections (0 when the buyer has shown no interest in it).
  double categoryWeight(String categoryId) => profile.categories[categoryId] ?? 0;

  Future<void> _refresh({required bool scan, bool empty = false}) async {
    // Only the newest refresh may end the scan or apply results: a second like during a scan
    // extends it instead of the first one cutting it short
    final run = ++_run;
    final started = DateTime.now();
    if (scan && !scanning) {
      scanning = true;
      _notify();
    }
    TasteProfile? next;
    List<Product>? nextPicks;
    List<(Product, List<Product>)>? nextBecause;
    if (empty) {
      next = const TasteProfile();
      nextPicks = [];
      nextBecause = [];
    } else {
      try {
        final results = await Future.wait([
          api.rpc('my_picks', {'p_limit': 12}),
          if (!preferencesLoaded) api.rpc('get_preferences'),
        ]);
        final d = results[0];
        next = TasteProfile.fromJson(Map<String, dynamic>.from(d['profile']));
        nextPicks = (d['products'] as List).map((p) => Product.fromJson(p)).toList();
        nextBecause = [
          for (final b in (d['because'] as List? ?? const [])) (Product.fromJson(b['seed']), (b['products'] as List).map((p) => Product.fromJson(p)).toList()),
        ];
        if (results.length > 1) {
          final pj = results[1]['preferences'];
          preferences = pj == null ? null : Preferences.fromJson(Map<String, dynamic>.from(pj));
          preferencesLoaded = true;
        }
      } catch (_) {
        // Keep the previous order if the picks cannot be loaded
      }
    }
    if (_disposed || run != _run) return;
    if (scan) {
      final left = _minScan - DateTime.now().difference(started);
      if (left > Duration.zero) await Future.delayed(left);
      if (_disposed || run != _run) return;
      // End the scan first and let the running waves reach the bottom and fade,
      // then bring in the new order, so the two never fight on screen
      scanning = false;
      _notify();
      await Future.delayed(_settle);
      if (_disposed || run != _run) return;
    }
    if (next != null) {
      profile = next;
      picks = nextPicks ?? picks;
      because = nextBecause ?? because;
      version++;
    }
    scanning = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}

extension TasteContext on BuildContext {
  /// The personalisation state, rebuilding the caller only when the ranking or picks change (not when
  /// a scan starts or stops), so lists stay still while the scan animates over them.
  PersonalizationProvider get taste {
    select<PersonalizationProvider, int>((p) => p.version);
    return read<PersonalizationProvider>();
  }
}
