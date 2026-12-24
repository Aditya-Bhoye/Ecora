import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../models/models.dart';
import 'auth_provider.dart';

class CartProvider extends ChangeNotifier {
  Cart cart = const Cart();
  AuthProvider? _auth;
  String? _userId;

  /// False until the current user's bag has been fetched once (personalisation waits for it).
  bool loaded = true;
  String? get userId => _userId;

  /// Called by ProxyProvider whenever auth changes; reloads or clears the cart.
  void updateAuth(AuthProvider auth) {
    _auth = auth;
    final uid = auth.user?.id;
    if (uid == _userId) return;
    _userId = uid;
    if (uid == null) {
      cart = const Cart();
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
    if (_auth?.user == null) return;
    _set(await api.rpc('get_cart'));
  }

  Future<void> add(String productId, int qty) async => _set(await api.rpc('cart_add', {'p_product_id': productId, 'p_qty': qty}));

  Future<void> setQty(String productId, int qty) async => _set(await api.rpc('cart_set_qty', {'p_product_id': productId, 'p_qty': qty}));

  Future<void> remove(String productId) async => _set(await api.rpc('cart_remove', {'p_product_id': productId}));

  void _set(dynamic data) {
    cart = Cart.fromJson(data['cart']);
    notifyListeners();
  }
}
