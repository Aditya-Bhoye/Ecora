import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/models.dart';

/// A product's eco features as (icon, short label), in display order.
List<(IconData, String)> ecoPerks(EcoAttributes eco) => [
  if (eco.plasticFree) (Icons.do_not_disturb_alt_rounded, 'Plastic-free'),
  if (eco.biodegradable) (Icons.eco_rounded, 'Biodegradable'),
  if (eco.locallyMade) (Icons.place_rounded, 'Made in India'),
  if (eco.recyclable) (Icons.recycling_rounded, 'Recyclable'),
];

/// Chip colours (text, background): green for eco features, blue for certifications.
(Color, Color) perkColors(String label) => switch (label) {
  'Plastic-free' || 'Biodegradable' || 'Made in India' || 'Recyclable' => (AppColors.primaryDark, AppColors.primaryLight),
  _ => (AppColors.info, AppColors.infoLight),
};

/// "Pack of 4", "Set of 3", "5 pcs", "Pair", "200 pcs" read from the title, or null for a single item.
String? packSize(String title) {
  final m = RegExp(r'\((Pack of \d+|Set of \d+|\d+ pcs|\d+ Sizes|Pair)\)', caseSensitive: false).firstMatch(title);
  return m?.group(1);
}

/// Tiny chip with an icon in the perk's colour, for cards.
class PerkChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const PerkChip(this.icon, this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = perkColors(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: fg),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: fg),
          ),
        ],
      ),
    );
  }
}

class EcoBadges extends StatelessWidget {
  final EcoAttributes eco;
  const EcoBadges(this.eco, {super.key});

  @override
  Widget build(BuildContext context) {
    final flags = ecoPerks(eco);
    if (flags.isEmpty && eco.certifications.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (icon, label) in flags) _badge(icon, label, perkColors(label).$2, perkColors(label).$1),
        for (final c in eco.certifications) _badge(Icons.workspace_premium, c, AppColors.infoLight, AppColors.info),
      ],
    );
  }

  Widget _badge(IconData icon, String label, Color bg, Color fg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: fg),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
        ),
      ],
    ),
  );
}
