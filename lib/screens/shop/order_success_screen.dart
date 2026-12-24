import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/promo.dart';

class OrderSuccessScreen extends StatelessWidget {
  final String id;
  const OrderSuccessScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/');
      },
      child: Scaffold(
        body: ConfettiBurst(
          child: Container(
            color: Colors.white,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 900),
                        curve: Curves.elasticOut,
                        builder: (_, t, child) => Transform.scale(scale: t, child: child),
                        child: Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            color: AppColors.lime,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.ink, width: 4),
                            boxShadow: const [BoxShadow(color: AppColors.ink, offset: Offset(6, 7))],
                          ),
                          child: const Icon(Icons.check_rounded, size: 70, color: AppColors.ink),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    const FadeSlideIn(
                      index: 2,
                      child: Text(
                        'Order placed!',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.6),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Order ${shortId(id)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Thank you for choosing sustainable. 🌍\nEvery eco purchase makes a difference.',
                      textAlign: TextAlign.center,
                      style: TextStyle(height: 1.5),
                    ),
                    const SizedBox(height: 14),
                    Center(
                      child: TextButton.icon(
                        onPressed: () => context.push('/eco-journey'),
                        icon: const Icon(Icons.eco_rounded),
                        label: const Text('See your eco journey'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Word of mouth: a ready-made message the buyer can send to friends
                    Pressable(
                      onTap: () => shareText(
                        'I just shopped plastic-free on Ecora 🌱 Eco-friendly products with free delivery above ${formatPrice(freeShippingAbove)} and cash on delivery.',
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(20)),
                        child: const Row(
                          children: [
                            Icon(Icons.campaign_outlined, color: AppColors.primaryDark, size: 28),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Spread the green word',
                                    style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.w800, fontSize: 15),
                                  ),
                                  Text('Tell your friends about Ecora', style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                                ],
                              ),
                            ),
                            Icon(Icons.share_rounded, color: AppColors.primaryDark),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    GradientButton(
                      onPressed: () {
                        final router = GoRouter.of(context);
                        router.go('/orders');
                        router.push('/order/$id');
                      },
                      child: const Text('View order'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: () => context.go('/'), child: const Text('Continue shopping')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
