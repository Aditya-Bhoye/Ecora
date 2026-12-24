import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/skeleton.dart';

Future<EcoJourney> fetchEcoJourney() async {
  final d = await api.rpc('my_eco_journey');
  return EcoJourney.fromJson(Map<String, dynamic>.from(d['journey']));
}

/// A milestone: icon, name, what it takes, and progress (done / goal) from the real journey.
typedef Milestone = (IconData icon, String name, String goal, int done, int target);

List<Milestone> milestonesFor(EcoJourney j) => [
  (Icons.shopping_bag_rounded, 'First order', 'Place your first order', j.orders, 1),
  (Icons.do_not_disturb_alt_rounded, 'Plastic-free x5', 'Buy 5 plastic-free items', j.plasticFree, 5),
  (Icons.eco_rounded, '10 eco items', 'Buy 10 eco items', j.items, 10),
  (Icons.place_rounded, 'Local hero', 'Buy 5 items made in India', j.locallyMade, 5),
  (Icons.explore_rounded, 'Explorer', 'Shop every category', j.categoriesTried, j.categoriesTotal == 0 ? 1 : j.categoriesTotal),
];

/// The buyer's eco journey, counted from their real orders (paid or cash on delivery, not cancelled).
class EcoJourneyScreen extends StatefulWidget {
  const EcoJourneyScreen({super.key});
  @override
  State<EcoJourneyScreen> createState() => _EcoJourneyScreenState();
}

class _EcoJourneyScreenState extends State<EcoJourneyScreen> {
  EcoJourney? _j;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final j = await fetchEcoJourney();
      if (mounted) setState(() => _j = j);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final j = _j;
    return Scaffold(
      appBar: AppBar(title: const Text('My eco journey')),
      body: j == null
          ? (_error != null
                ? EmptyState(icon: Icons.cloud_off, title: 'Could not load your journey', message: _error, actionLabel: 'Retry', onAction: _load)
                : const ListSkeleton(rows: 3))
          : j.orders == 0
          ? EmptyState(
              icon: Icons.eco_outlined,
              title: 'Your eco journey starts here',
              message: 'Every plastic-free swap you make will show up on this page.',
              actionLabel: 'Start your journey',
              onAction: () => context.go('/'),
            )
          : RefreshIndicator(onRefresh: _load, child: _body(j)),
    );
  }

  Widget _body(EcoJourney j) {
    final since = j.firstOrderAt == null ? null : formatDate(j.firstOrderAt!);
    final milestones = milestonesFor(j);
    final earned = milestones.where((m) => m.$4 >= m.$5).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        FadeSlideIn(
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(gradient: AppGradients.night, borderRadius: BorderRadius.circular(28)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PLASTIC-FREE SWAPS',
                  style: TextStyle(color: AppColors.lime, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1),
                ),
                const SizedBox(height: 4),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: j.plasticFree.toDouble()),
                  duration: const Duration(milliseconds: 1100),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => Text(
                    '${v.round()}',
                    style: const TextStyle(color: Colors.white, fontSize: 52, height: 1, fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${j.items} eco ${j.items == 1 ? 'item' : 'items'} across ${j.orders} ${j.orders == 1 ? 'order' : 'orders'}${since == null ? '' : ' since $since'}',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FadeSlideIn(
          index: 1,
          child: Row(
            children: [
              _Stat(icon: Icons.place_rounded, value: j.locallyMade, label: 'Made in India'),
              const SizedBox(width: 10),
              _Stat(icon: Icons.eco_rounded, value: j.biodegradable, label: 'Biodegradable'),
              const SizedBox(width: 10),
              _Stat(icon: Icons.recycling_rounded, value: j.recyclable, label: 'Recyclable'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        FadeSlideIn(
          index: 2,
          child: SectionCard(
            title: 'Categories explored',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${j.categoriesTried} of ${j.categoriesTotal}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: j.categoriesTotal == 0 ? 0 : j.categoriesTried / j.categoriesTotal),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 8, backgroundColor: AppColors.soft, color: AppColors.primary),
                  ),
                ),
                if (j.carbonKg != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Declared footprint of your picks: ${j.carbonKg!.toStringAsFixed(1)} kg CO₂e',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                  const Text('As stated by the sellers, for the items where it is listed.', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              ],
            ),
          ),
        ),
        FadeSlideIn(
          index: 3,
          child: SectionCard(
            title: 'Milestones',
            trailing: Text(
              '$earned of ${milestones.length}',
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryDark),
            ),
            child: Column(children: [for (final m in milestones) _MilestoneRow(m)]),
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final int value;
  final String label;
  const _Stat({required this.icon, required this.value, required this.label});

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
      child: Column(
        children: [
          Icon(icon, color: AppColors.primary, size: 22),
          const SizedBox(height: 6),
          Text(
            '$value',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.ink),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    ),
  );
}

class _MilestoneRow extends StatelessWidget {
  final Milestone m;
  const _MilestoneRow(this.m);

  @override
  Widget build(BuildContext context) {
    final (icon, name, goal, done, target) = m;
    final earned = done >= target;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: earned ? AppColors.lime : AppColors.soft, shape: BoxShape.circle),
            child: Icon(icon, color: earned ? AppColors.ink : AppColors.muted, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(fontWeight: FontWeight.w800, color: earned ? AppColors.ink : AppColors.muted),
                ),
                Text(earned ? 'Earned' : '$goal · ${target - done} to go', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              ],
            ),
          ),
          if (earned) const Icon(Icons.check_circle_rounded, color: AppColors.primary),
        ],
      ),
    );
  }
}
