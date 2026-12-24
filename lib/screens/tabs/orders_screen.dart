import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/product_widgets.dart';

class OrdersScreen extends StatefulWidget {
  /// Shown as the "Orders" tab inside the Bag page (no own app bar)
  final bool embedded;
  const OrdersScreen({super.key, this.embedded = false});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  List<Order>? _orders;
  String? _error;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_fetching || context.read<AuthProvider>().user == null) return;
    _fetching = true;
    try {
      final data = await api.rpc('my_orders');
      if (mounted) setState(() => _orders = (data['orders'] as List).map((o) => Order.fromJson(o)).toList());
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _orders ??= [];
        });
      }
    } finally {
      _fetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    Widget body;
    if (user == null) {
      body = const SignInPrompt(message: 'Sign in to see your orders');
    } else if (_orders == null) {
      // User may have just signed in from this tab
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      body = const ListSkeleton(rows: 4);
    } else if (_orders!.isEmpty) {
      body = EmptyState(
        icon: Icons.receipt_long_outlined,
        title: _error != null ? 'Could not load orders' : 'No orders yet',
        message: _error ?? 'Your eco-friendly purchases will show up here.',
        actionLabel: 'Browse products',
        onAction: () => context.go('/'),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, widget.embedded ? navClearance : 16),
          children: [for (final o in _orders!) OrderTile(o, onReturn: _load)],
        ),
      );
    }
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('My Orders')),
      body: body,
    );
  }
}
