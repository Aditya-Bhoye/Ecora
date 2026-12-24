import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// What happened when a product was added to or removed from the comparison.
enum CompareResult { added, removed, full, otherCategory }

/// Products picked for side-by-side comparison (up to [max]), kept on the device.
class CompareProvider extends ChangeNotifier {
  static const _key = 'compare_v1';
  static const max = 3;

  List<Product> items = [];

  CompareProvider() {
    _restore();
  }

  Future<void> _restore() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return;
      items = (jsonDecode(raw) as List).map((j) => Product.fromJson(j)).toList();
      notifyListeners();
    } catch (_) {}
  }

  bool contains(String id) => items.any((p) => p.id == id);

  /// The category being compared (products are compared within one category), or null when empty.
  String? get categoryId => items.isEmpty ? null : items.first.categoryId;
  String get categoryName => items.isEmpty ? '' : items.first.categoryName;
  String get categoryRef => items.isEmpty ? '' : (items.first.categorySlug.isNotEmpty ? items.first.categorySlug : items.first.categoryId);

  /// Adds or removes [p]. Products from another category are not added ([CompareResult.otherCategory]).
  CompareResult toggle(Product p) {
    if (contains(p.id)) {
      items = items.where((x) => x.id != p.id).toList();
      _save();
      return CompareResult.removed;
    }
    if (categoryId != null && p.categoryId != categoryId) return CompareResult.otherCategory;
    if (items.length >= max) return CompareResult.full;
    items = [...items, p];
    _save();
    return CompareResult.added;
  }

  /// Starts a new comparison with just [p].
  void restartWith(Product p) {
    items = [p];
    _save();
  }

  void remove(String id) {
    items = items.where((x) => x.id != id).toList();
    _save();
  }

  void clear() {
    items = [];
    _save();
  }

  void _save() {
    notifyListeners();
    final raw = jsonEncode(items.map((p) => p.toJson()).toList());
    SharedPreferences.getInstance().then((p) => p.setString(_key, raw)).catchError((_) => false);
  }
}
