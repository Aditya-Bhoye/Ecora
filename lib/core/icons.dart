import 'package:flutter/material.dart';

/// Category icons are stored server-side as Ionicons names; map them to Material icons.
IconData categoryIcon(String name) {
  switch (name) {
    case 'home':
      return Icons.home_outlined;
    case 'bamboo':
      return Icons.forest_outlined;
    case 'kitchen':
      return Icons.soup_kitchen_outlined;
    case 'cleaning':
      return Icons.cleaning_services_outlined;
    case 'water':
      return Icons.water_drop_outlined;
    case 'shirt':
      return Icons.checkroom_outlined;
    case 'bag-handle':
      return Icons.shopping_bag_outlined;
    case 'pencil':
      return Icons.edit_outlined;
    case 'flower':
      return Icons.local_florist_outlined;
    default:
      return Icons.eco_outlined;
  }
}
