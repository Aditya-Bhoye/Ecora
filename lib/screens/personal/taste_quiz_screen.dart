import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/icons.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/personalization_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/hero_banners.dart';
import '../../widgets/motion.dart';
import '../../widgets/videos.dart';

/// Budget choices for the quiz and the taste page: (limit, label). Null means no limit.
const tasteBudgets = <(double?, String)>[(299, 'Under ₹299'), (499, 'Under ₹499'), (999, 'Under ₹999'), (null, 'No limit')];

/// Three quick questions so personalisation works from the first visit: what to swap from plastic
/// first, favourite materials, and a usual budget. Can be skipped; then it is not asked again.
class TasteQuizScreen extends StatefulWidget {
  /// Opened from "My eco taste" to edit answers (no Skip, saves and goes back).
  final bool editing;
  const TasteQuizScreen({super.key, this.editing = false});

  @override
  State<TasteQuizScreen> createState() => _TasteQuizScreenState();
}

class _TasteQuizScreenState extends State<TasteQuizScreen> {
  static const _titles = ['What do you want to swap\nfrom plastic first?', 'Materials you love', 'Your usual budget\nper item'];
  static const _subs = ['Pick as many as you like', 'We will show more of these', 'So suggestions fit your pocket'];

  int _step = 0;
  List<Category>? _categories;
  late final Set<String> _cats;
  late final Set<String> _mats;
  late double? _budget;
  bool _budgetPicked = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final prefs = context.read<PersonalizationProvider>().preferences;
    _cats = {...?prefs?.categories};
    _mats = {...?prefs?.materials};
    _budget = prefs?.budget;
    _budgetPicked = prefs?.answered ?? false;
    api
        .rpc('list_categories')
        .then((d) {
          if (mounted) setState(() => _categories = (d['categories'] as List).map((c) => Category.fromJson(c)).toList());
        })
        .catchError((_) {
          if (mounted) setState(() => _categories = []);
        });
  }

  bool get _canNext => switch (_step) {
    0 => _cats.isNotEmpty,
    1 => _mats.isNotEmpty,
    _ => _budgetPicked,
  };

  Future<void> _finish({bool skipped = false}) async {
    setState(() => _saving = true);
    final taste = context.read<PersonalizationProvider>();
    try {
      await taste.savePreferences(categories: _cats.toList(), materials: _mats.toList(), budget: _budget, skipped: skipped);
      if (!mounted) return;
      if (!skipped) HapticFeedback.mediumImpact();
      context.canPop() ? context.pop() : context.go('/');
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  void _next() {
    if (_step < 2) {
      setState(() => _step++);
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step--);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(8, top + 8, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: _saving ? null : () => _step > 0 ? setState(() => _step--) : (context.canPop() ? context.pop() : _finish(skipped: true)),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: (_step + 1) / 3),
                        duration: const Duration(milliseconds: 450),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: AppColors.border, color: AppColors.primary),
                      ),
                    ),
                  ),
                  if (!widget.editing)
                    TextButton(onPressed: _saving ? null : () => _finish(skipped: true), child: const Text('Skip'))
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                child: ListView(
                  key: ValueKey(_step),
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                  children: [
                    Text(
                      _titles[_step],
                      style: const TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.5),
                    ),
                    const SizedBox(height: 6),
                    Text(_subs[_step], style: const TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 22),
                    switch (_step) {
                      0 => _categoryStep(),
                      1 => _materialStep(),
                      _ => _budgetStep(),
                    },
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.of(context).padding.bottom),
              child: SizedBox(
                width: double.infinity,
                child: GradientButton(
                  onPressed: _canNext && !_saving ? _next : null,
                  child: _saving
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(_step < 2 ? 'Next' : (widget.editing ? 'Save my taste' : 'Show my picks')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryStep() {
    final cats = _categories;
    if (cats == null) return const SizedBox(height: 200, child: Loading());
    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - 12) / 2;
        final stacked = QuizTile.needsStack(context, w, cats.map((c) => c.name));
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (i, cat) in cats.indexed)
              FadeSlideIn(
                index: i,
                child: QuizTile(
                  width: w,
                  stacked: stacked,
                  selected: _cats.contains(cat.id),
                  tint: categoryTint(cat.slug).$1,
                  icon: categoryIcon(cat.icon),
                  label: cat.name,
                  onTap: () => setState(() => _cats.contains(cat.id) ? _cats.remove(cat.id) : _cats.add(cat.id)),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _materialStep() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (final (i, (tag, label)) in ideaMaterials.indexed)
        FadeSlideIn(
          index: i,
          child: _Chip(label: label, selected: _mats.contains(tag), onTap: () => setState(() => _mats.contains(tag) ? _mats.remove(tag) : _mats.add(tag))),
        ),
    ],
  );

  Widget _budgetStep() => Column(
    children: [
      for (final (i, (limit, label)) in tasteBudgets.indexed)
        FadeSlideIn(
          index: i,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: QuizTile(
              width: double.infinity,
              selected: _budgetPicked && _budget == limit,
              tint: AppColors.primary,
              icon: limit == null ? Icons.all_inclusive_rounded : Icons.sell_outlined,
              label: label,
              onTap: () => setState(() {
                _budget = limit;
                _budgetPicked = true;
              }),
            ),
          ),
        ),
    ],
  );
}

/// A selectable tile with an icon disc; fills dark when chosen (taste quiz, gift finder).
class QuizTile extends StatelessWidget {
  final double width;
  final bool selected;
  final Color tint;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Icon on top and label below; pass the same value to every tile in a grid (see [needsStack]).
  final bool stacked;
  const QuizTile({
    super.key,
    required this.width,
    required this.selected,
    required this.tint,
    required this.icon,
    required this.label,
    required this.onTap,
    this.stacked = false,
  });

  static const _labelStyle = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800);

  /// True when some word in [labels] would not fit beside the icon and tick in a tile of [width],
  /// so the grid stacks instead of breaking words mid-way (narrow phones or large display size).
  static bool needsStack(BuildContext context, double width, Iterable<String> labels) {
    final room = width - 28 - 38 - 10 - 20 - 2;
    final scaler = MediaQuery.textScalerOf(context);
    for (final word in labels.expand((l) => l.split(RegExp(r'\s+')))) {
      final tp = TextPainter(text: TextSpan(text: word, style: _labelStyle), textDirection: TextDirection.ltr, textScaler: scaler)
        ..layout();
      if (tp.width > room) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final style = _labelStyle.copyWith(color: selected ? Colors.white : AppColors.ink);
    final disc = Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: selected ? AppColors.lime : tint, shape: BoxShape.circle),
      child: Icon(icon, size: 19, color: selected ? AppColors.ink : Colors.white),
    );
    final tick = AnimatedScale(
      scale: selected ? 1 : 0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutBack,
      child: const Icon(Icons.check_circle_rounded, color: AppColors.lime, size: 20),
    );
    final text = Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? AppColors.ink : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? AppColors.ink : AppColors.border),
          ),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [disc, const Spacer(), tick]),
                    const SizedBox(height: 10),
                    text,
                  ],
                )
              : Row(
                  children: [
                    disc,
                    const SizedBox(width: 10),
                    Expanded(child: text),
                    tick,
                  ],
                ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: selected ? AppColors.ink : Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: selected ? AppColors.ink : AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(Icons.check_rounded, size: 16, color: AppColors.lime),
            ),
          Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.ink),
          ),
        ],
      ),
    ),
  );
}
