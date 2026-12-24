import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/cart_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';
import 'taste_quiz_screen.dart';

/// Who the gift is for: (label, icon).
const _who = [
  ('Mom', Icons.face_3_rounded),
  ('Dad', Icons.face_6_rounded),
  ('Partner', Icons.favorite_rounded),
  ('Friend', Icons.emoji_people_rounded),
  ('Colleague', Icons.work_rounded),
  ('Kid', Icons.child_care_rounded),
];

/// What they love: (label, icon, category slug).
const _loves = [
  ('Cooking', Icons.soup_kitchen_rounded, 'kitchen'),
  ('Self-care', Icons.spa_rounded, 'personal-care'),
  ('Home & cleaning', Icons.cleaning_services_rounded, 'cleaning'),
  ('Style', Icons.checkroom_rounded, 'fashion'),
  ('Desk & everyday', Icons.forest_rounded, 'bamboo'),
];

const _budgets = [299.0, 499.0, 999.0, 1999.0];

/// A gift set from gift_ideas: 2-3 products from different categories within the budget.
typedef _GiftSet = (List<Product> items, double total);

/// Gift finder: who, what they love, budget -> ready-made gift sets and top gift picks from the real catalogue.
class GiftFinderScreen extends StatefulWidget {
  const GiftFinderScreen({super.key});
  @override
  State<GiftFinderScreen> createState() => _GiftFinderScreenState();
}

class _GiftFinderScreenState extends State<GiftFinderScreen> {
  int _step = 0;
  String? _for;
  final Set<String> _cats = {};
  double? _budget;

  List<Product>? _picks;
  List<_GiftSet> _sets = [];
  String? _error;
  int? _adding; // index of the set being added to the bag

  static const _titles = ['Who is it for?', 'What do they love?', "What's your budget?"];

  bool get _canNext => switch (_step) {
    0 => _for != null,
    1 => _cats.isNotEmpty,
    _ => _budget != null,
  };

  Future<void> _find() async {
    setState(() {
      _step = 3;
      _picks = null;
      _error = null;
    });
    try {
      final d = await api.rpc('gift_ideas', {'p_categories': _cats.toList(), 'p_max_price': _budget, 'p_limit': 12});
      if (!mounted) return;
      setState(() {
        _picks = ((d['products'] as List?) ?? const []).map((p) => Product.fromJson(p)).toList();
        _sets = [
          for (final s in (d['sets'] as List? ?? const [])) ((s['items'] as List).map((p) => Product.fromJson(p)).toList(), (s['total'] as num).toDouble()),
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _addSet(int i) async {
    if (!context.read<AuthProvider>().loggedIn) {
      context.push('/login');
      return;
    }
    setState(() => _adding = i);
    final cart = context.read<CartProvider>();
    try {
      for (final p in _sets[i].$1) {
        await cart.add(p.id, 1);
      }
      HapticFeedback.mediumImpact();
      if (mounted) showSnack(context, 'Gift set added to your bag 🎁. Mark it as a gift at checkout');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _adding = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step = _step == 3 ? 2 : _step - 1);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(title: const Text('Gift finder 🎁')),
        body: _step == 3 ? _results() : _quiz(),
      ),
    );
  }

  Widget _quiz() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: (_step + 1) / 3),
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: AppColors.border, color: AppColors.primary),
          ),
        ),
      ),
      Expanded(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 340),
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(
              position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
              child: c,
            ),
          ),
          child: LayoutBuilder(
            key: ValueKey(_step),
            builder: (context, c) {
              final w = (c.maxWidth - 40 - 12) / 2;
              final stacked = QuizTile.needsStack(context, w, switch (_step) {
                0 => _who.map((e) => e.$1),
                1 => _loves.map((e) => e.$1),
                _ => _budgets.map((b) => 'Under ${formatPrice(b)}'),
              });
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                children: [
                  Text(
                    _titles[_step],
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.5),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      if (_step == 0)
                        for (final (i, (label, icon)) in _who.indexed)
                          FadeSlideIn(
                            index: i,
                            child: QuizTile(
                              width: w,
                              stacked: stacked,
                              selected: _for == label,
                              tint: AppColors.primary,
                              icon: icon,
                              label: label,
                              onTap: () => setState(() {
                                _for = label;
                                if (label == 'Kid' && _cats.isEmpty) _cats.add('bamboo');
                              }),
                            ),
                          ),
                      if (_step == 1)
                        for (final (i, (label, icon, slug)) in _loves.indexed)
                          FadeSlideIn(
                            index: i,
                            child: QuizTile(
                              width: w,
                              stacked: stacked,
                              selected: _cats.contains(slug),
                              tint: AppColors.primary,
                              icon: icon,
                              label: label,
                              onTap: () => setState(() => _cats.contains(slug) ? _cats.remove(slug) : _cats.add(slug)),
                            ),
                          ),
                      if (_step == 2)
                        for (final (i, b) in _budgets.indexed)
                          FadeSlideIn(
                            index: i,
                            child: QuizTile(
                              width: w,
                              stacked: stacked,
                              selected: _budget == b,
                              tint: AppColors.primary,
                              icon: Icons.sell_outlined,
                              label: 'Under ${formatPrice(b)}',
                              onTap: () => setState(() => _budget = b),
                            ),
                          ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.paddingOf(context).bottom),
        child: Row(
          children: [
            if (_step > 0) ...[OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('Back')), const SizedBox(width: 10)],
            Expanded(
              child: GradientButton(
                onPressed: _canNext ? (_step < 2 ? () => setState(() => _step++) : _find) : null,
                child: Text(_step < 2 ? 'Next' : 'Find gifts'),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _results() {
    if (_error != null) {
      return EmptyState(icon: Icons.cloud_off, title: 'Could not find gifts', message: _error, actionLabel: 'Retry', onAction: _find);
    }
    final picks = _picks;
    if (picks == null) return const ListSkeleton(rows: 3);
    if (picks.isEmpty) {
      return EmptyState(
        icon: Icons.card_giftcard_rounded,
        title: 'Nothing fits yet',
        message: 'Try a bigger budget or pick more things they love.',
        actionLabel: 'Change answers',
        onAction: () => setState(() => _step = 1),
      );
    }
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Gifts for ${_for == null ? 'them' : 'your ${_for!.toLowerCase()}'} under ${formatPrice(_budget)}',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
                  ),
                ),
                TextButton(onPressed: () => setState(() => _step = 0), child: const Text('Change')),
              ],
            ),
          ),
        ),
        if (_sets.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Text(
                'Ready-made gift sets',
                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted),
              ),
            ),
          ),
          for (final (i, set) in _sets.indexed)
            SliverToBoxAdapter(
              child: LaunchIn(index: i, child: _setCard(i, set)),
            ),
        ],
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Text(
              'Top gift picks',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted),
            ),
          ),
        ),
        ProductGrid(picks),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }

  Widget _setCard(int i, _GiftSet set) {
    final (items, total) = set;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (final (k, p) in items.indexed) ...[
                if (k > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.add_rounded, size: 16, color: AppColors.muted),
                  ),
                Expanded(
                  child: GestureDetector(
                    onTap: () => context.push('/product/${p.id}', extra: p),
                    child: AspectRatio(aspectRatio: 1, child: NetImage(p.image, radius: 14)),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          for (final p in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                  ),
                  Text(formatPrice(p.price), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Set total ${formatPrice(total)}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
              ),
              GradientButton(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                onPressed: _adding == null ? () => _addSet(i) : null,
                child: _adding == i
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Add set to bag'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
