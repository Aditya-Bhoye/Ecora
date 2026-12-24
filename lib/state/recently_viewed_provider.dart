import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// The last products the buyer opened, newest first, kept on the device for the "Recently viewed" rail.
class RecentlyViewedProvider extends ChangeNotifier {
  static const _key = 'recently_viewed_v1';
  static const max = 12;

  List<Product> items = [];

  RecentlyViewedProvider() {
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

  void add(Product p) {
    if (items.isNotEmpty && items.first.id == p.id) return;
    items = [p, ...items.where((x) => x.id != p.id)].take(max).toList();
    notifyListeners();
    final raw = jsonEncode(items.map((x) => x.toJson()).toList());
    SharedPreferences.getInstance().then((prefs) => prefs.setString(_key, raw)).catchError((_) => false);
  }
}
