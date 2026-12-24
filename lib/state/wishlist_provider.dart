import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import 'auth_provider.dart';

/// Product ids the user has hearted, so every heart in the app shows the right state.
class WishlistProvider extends ChangeNotifier {
  Set<String> ids = {};
  String? _userId;

  /// False until the current user's wishlist has been fetched once (personalisation waits for it).
  bool loaded = true;

  bool contains(String productId) => ids.contains(productId);
  int get count => ids.length;

  /// Called by ProxyProvider whenever auth changes; reloads or clears the wishlist.
  void updateAuth(AuthProvider auth) {
    final uid = auth.user?.id;
    if (uid == _userId) return;
    _userId = uid;
    if (uid == null) {
      ids = {};
      loaded = true;
      notifyListeners();
    } else {
      loaded = false;
      refresh().catchError((_) {}).whenComplete(() {
        loaded = true;
        notifyListeners();
      });
    }
  }

  Future<void> refresh() async {
    if (_userId == null) return;
    final data = await api.rpc('wishlist_ids');
    ids = {for (final id in data['ids'] as List) id.toString()};
    notifyListeners();
  }

  /// Adds or removes a product. Updates the heart immediately and rolls back if the server refuses.
  Future<bool> toggle(String productId) async {
    final wasIn = ids.contains(productId);
    ids = {...ids};
    if (wasIn) {
      ids.remove(productId);
    } else {
      ids.add(productId);
    }
    notifyListeners();
    try {
      final data = await api.rpc('wishlist_toggle', {'p_product_id': productId});
      ids = {for (final id in data['ids'] as List) id.toString()};
      notifyListeners();
      return data['wishlisted'] == true;
    } catch (e) {
      if (wasIn) {
        ids.add(productId);
      } else {
        ids.remove(productId);
      }
      notifyListeners();
      rethrow;
    }
  }
}
