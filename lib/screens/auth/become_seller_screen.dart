import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../state/auth_provider.dart';

/// Lets a signed-in buyer open a store. Their products still need admin approval to go live.
class BecomeSellerScreen extends StatefulWidget {
  const BecomeSellerScreen({super.key});
  @override
  State<BecomeSellerScreen> createState() => _BecomeSellerScreenState();
}

class _BecomeSellerScreenState extends State<BecomeSellerScreen> {
  final _store = TextEditingController();
  late final _phone = TextEditingController(text: context.read<AuthProvider>().user?.phone ?? '');
  String? _error;
  bool _busy = false;

  Future<void> _submit() async {
    if (_store.text.trim().isEmpty) {
      setState(() => _error = 'Enter your store name');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await context.read<AuthProvider>().becomeSeller(storeName: _store.text.trim(), phone: _phone.text.trim());
      if (!mounted) return;
      context.pushReplacement('/seller');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sell on Ecora')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.storefront_outlined, size: 48, color: AppColors.primary),
          const SizedBox(height: 8),
          const Text(
            'Open your store to list eco-friendly products. Every product is reviewed by our team before it goes live.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _store,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Store name'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone (optional)'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
            ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Open my store'),
          ),
        ],
      ),
    );
  }
}
