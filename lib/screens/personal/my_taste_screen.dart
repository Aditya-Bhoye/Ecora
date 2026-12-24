import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/personalization_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/videos.dart';

/// "My eco taste": what shapes the buyer's suggestions, in plain words, and the controls to change it.
/// Two sources: the taste quiz (editable) and what was learned from the bag and wishlist (read-only).
class MyTasteScreen extends StatefulWidget {
  const MyTasteScreen({super.key});
  @override
  State<MyTasteScreen> createState() => _MyTasteScreenState();
}

class _MyTasteScreenState extends State<MyTasteScreen> {
  Map<String, String> _names = {}; // category id -> name
  bool _resetting = false;

  @override
  void initState() {
    super.initState();
    api
        .rpc('list_categories')
        .then((d) {
          if (mounted) setState(() => _names = {for (final c in d['categories'] as List) c['_id'].toString(): c['name'].toString()});
        })
        .catchError((_) {});
  }

  String _label(String tag) => ideaMaterials.where((m) => m.$1 == tag).firstOrNull?.$2 ?? capitalize(tag);

  Future<void> _reset() async {
    if (!await confirm(
      context,
      'Clear your quiz answers?',
      message: 'Suggestions will then come only from your bag and wishlist. You can take the quiz again any time.',
      ok: 'Clear',
      danger: true,
    )) {
      return;
    }
    if (!mounted) return;
    final taste = context.read<PersonalizationProvider>();
    setState(() => _resetting = true);
    try {
      await taste.savePreferences();
      if (mounted) showSnack(context, 'Quiz answers cleared');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final taste = context.watch<PersonalizationProvider>();
    final prefs = taste.preferences;
    final profile = taste.profile;
    final learnedMaterials = profile.materials.difference(profile.quizMaterials).toList()..sort();
    final learnedCategories = profile.categories.keys.where((id) => !profile.quizCategories.contains(id)).toList();
    final budget = prefs?.budget;
    final hasQuiz = (prefs?.categories.isNotEmpty ?? false) || (prefs?.materials.isNotEmpty ?? false) || budget != null;

    return Scaffold(
      appBar: AppBar(title: const Text('My eco taste')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          const Text(
            'This is everything that shapes your "For you" suggestions. Nothing else is tracked.',
            style: TextStyle(color: AppColors.muted, height: 1.4),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            child: SectionCard(
              title: 'From your taste quiz',
              trailing: TextButton(onPressed: () => context.push('/taste-quiz?edit=1'), child: Text(hasQuiz ? 'Edit' : 'Take quiz')),
              child: !hasQuiz
                  ? const Text('Answer 3 quick questions so suggestions fit you from the start.', style: TextStyle(color: AppColors.muted))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (prefs!.categories.isNotEmpty) _group('Swapping first', [for (final id in prefs.categories) _names[id] ?? '…']),
                        if (prefs.materials.isNotEmpty) _group('Materials you love', [for (final m in prefs.materials) _label(m)]),
                        _group('Usual budget', [budget == null ? 'No limit' : 'Under ${formatPrice(budget)}']),
                      ],
                    ),
            ),
          ),
          FadeSlideIn(
            index: 1,
            child: SectionCard(
              title: 'Learned from your bag & wishlist',
              child: learnedMaterials.isEmpty && learnedCategories.isEmpty
                  ? const Text('Save or add products and we will pick up what you like.', style: TextStyle(color: AppColors.muted))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (learnedCategories.isNotEmpty) _group('Categories', [for (final id in learnedCategories) _names[id] ?? '…']),
                        if (learnedMaterials.isNotEmpty) _group('Materials', [for (final m in learnedMaterials) _label(m)]),
                        if (profile.priceLow != null && profile.priceHigh != null && learnedCategories.isNotEmpty)
                          _group('Price range you shop in', ['${formatPrice(profile.priceLow)} – ${formatPrice(profile.priceHigh)}']),
                        const SizedBox(height: 4),
                        const Text('Remove items from your bag or wishlist to change this.', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                      ],
                    ),
            ),
          ),
          if (hasQuiz)
            FadeSlideIn(
              index: 2,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: AppColors.border),
                ),
                onPressed: _resetting ? null : _reset,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Clear quiz answers'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _group(String title, List<String> items) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.muted),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final i in items)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  i,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}
