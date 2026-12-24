import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/promo.dart';
import '../personal/eco_journey_screen.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  Future<void> _removeAddress(BuildContext context, Address a) async {
    if (!await confirm(context, 'Remove address?', ok: 'Remove', danger: true)) return;
    try {
      final data = await api.rpc('remove_address', {'p_address_id': a.id});
      if (!context.mounted) return;
      context.read<AuthProvider>().setAddresses((data['addresses'] as List).map((x) => Address.fromJson(x)).toList());
    } catch (e) {
      if (context.mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Account'), leading: const HomeBackButton(), leadingWidth: 58),
        body: const SignInPrompt(message: 'Sign in to manage your account, addresses and orders'),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Account'), leading: const HomeBackButton(), leadingWidth: 58),
      body: ListView(
        // Room to scroll clear of the floating glass bar
        padding: const EdgeInsets.fromLTRB(16, 8, 16, navClearance),
        children: [
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: const LinearGradient(colors: [AppColors.ink, Color(0xFF1E3A2A)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                boxShadow: const [BoxShadow(color: Color(0x33111814), blurRadius: 24, offset: Offset(0, 10))],
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(color: AppColors.lime, shape: BoxShape.circle),
                    child: CircleAvatar(
                      radius: 30,
                      backgroundColor: AppColors.ink,
                      foregroundImage: user.avatarUrl == null ? null : NetworkImage(user.avatarUrl!),
                      child: Text(
                        user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                        style: const TextStyle(color: AppColors.lime, fontSize: 26, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        Text(user.email, style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
                          child: Text(
                            user.isSeller ? (user.storeName ?? 'Seller') : capitalize(user.role),
                            style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w800, fontSize: 12),
                          ),
                        ),
                        const _JourneyChip(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (user.isSeller)
            NavTile(icon: Icons.storefront, label: 'Seller dashboard', sub: 'Products, orders & sales', highlight: true, onTap: () => context.push('/seller')),
          if (user.isAdmin)
            NavTile(
              icon: Icons.admin_panel_settings,
              label: 'Admin panel',
              sub: 'Approvals, users & orders',
              highlight: true,
              onTap: () => context.push('/admin'),
            ),
          if (!user.isSeller && !user.isAdmin)
            NavTile(icon: Icons.storefront_outlined, label: 'Sell on Ecora', sub: 'Open your own eco store', onTap: () => context.push('/become-seller')),
          NavTile(icon: Icons.card_giftcard_rounded, label: 'Gift finder', sub: 'Eco gifts by person and budget', onTap: () => context.push('/gifts')),
          NavTile(icon: Icons.eco_rounded, label: 'My eco journey', sub: 'Your plastic-free swaps & milestones', onTap: () => context.push('/eco-journey')),
          NavTile(icon: Icons.auto_awesome_rounded, label: 'My eco taste', sub: 'What shapes your suggestions', onTap: () => context.push('/my-taste')),
          NavTile(icon: Icons.local_offer_rounded, label: 'Offers & coupons', sub: 'Codes you can use at checkout', onTap: () => showCouponsSheet(context)),
          NavTile(icon: Icons.receipt_long, label: 'My orders', onTap: () => context.go('/orders')),
          NavTile(icon: Icons.shopping_bag_outlined, label: 'My bag', onTap: () => context.go('/cart')),
          NavTile(icon: Icons.favorite_border_rounded, label: 'Wishlist', sub: 'Products you saved', onTap: () => context.go('/wishlist')),
          NavTile(
            icon: Icons.share_rounded,
            label: 'Share Ecora with friends',
            sub: 'Help more people shop plastic-free',
            onTap: () => shareText('Shop eco-friendly products on Ecora 🌱 Plastic-free essentials, cash on delivery and free delivery on bigger orders.'),
          ),
          const SizedBox(height: 6),
          SectionCard(
            title: 'Saved addresses',
            trailing: TextButton(onPressed: () => context.push('/address/new'), child: const Text('+ Add')),
            child: user.addresses.isEmpty
                ? const Text('No saved addresses yet.', style: TextStyle(color: AppColors.muted))
                : Column(
                    children: [
                      for (final a in user.addresses)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: AppColors.border)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(a.fullName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                        if (a.isDefault)
                                          const Padding(
                                            padding: EdgeInsets.only(left: 8),
                                            child: Text(
                                              'DEFAULT',
                                              style: TextStyle(color: AppColors.primary, fontSize: 11, fontWeight: FontWeight.w800),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(a.oneLine, style: const TextStyle(color: AppColors.muted)),
                                    Text('📞 ${a.phone}', style: const TextStyle(color: AppColors.muted)),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                                onPressed: () => _removeAddress(context, a),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          NavTile(
            icon: Icons.logout,
            label: 'Sign out',
            danger: true,
            onTap: () async {
              if (await confirm(context, 'Sign out?', ok: 'Sign out', danger: true)) auth.logout();
            },
          ),
        ],
      ),
    );
  }
}

/// "12 plastic-free swaps" on the profile card, from the buyer's real orders; tap for the full journey.
class _JourneyChip extends StatefulWidget {
  const _JourneyChip();
  @override
  State<_JourneyChip> createState() => _JourneyChipState();
}

class _JourneyChipState extends State<_JourneyChip> {
  int? _swaps;

  @override
  void initState() {
    super.initState();
    fetchEcoJourney()
        .then((j) {
          if (mounted) setState(() => _swaps = j.plasticFree);
        })
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final swaps = _swaps;
    return AnimatedSize(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
      child: swaps == null || swaps == 0
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 8),
              child: GestureDetector(
                onTap: () => context.push('/eco-journey'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.eco_rounded, size: 15, color: AppColors.lime),
                    const SizedBox(width: 4),
                    Text(
                      '$swaps plastic-free ${swaps == 1 ? 'swap' : 'swaps'}',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 16, color: Colors.white.withValues(alpha: 0.7)),
                  ],
                ),
              ),
            ),
    );
  }
}
