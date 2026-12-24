import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../state/location_provider.dart';
import '../../widgets/brand.dart';

/// Shown once on first launch: explains why Ecora wants the location, then asks.
class LocationScreen extends StatelessWidget {
  const LocationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = context.watch<LocationProvider>();
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              const Align(alignment: Alignment.centerLeft, child: EcoraLogo(size: 44)),
              const Spacer(flex: 2),
              const _PinIllustration(),
              const SizedBox(height: 36),
              const Text(
                'Ecora delivers to\nyour doorstep',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 28, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 12),
              const Text(
                'Allow location to see delivery to your area and fill in your address in one tap.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.45, color: AppColors.muted),
              ),
              const Spacer(flex: 3),
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.ink,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                  // The router moves on to sign-in once askedOnce flips, whatever the answer was
                  onPressed: loc.busy ? null : () => loc.request(),
                  icon: loc.busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.my_location_rounded),
                  label: Text(loc.busy ? 'Finding you…' : 'Allow location'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: loc.busy ? null : loc.skip,
                child: const Text(
                  'Not now',
                  style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _PinIllustration extends StatelessWidget {
  const _PinIllustration();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 220,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (final (size, opacity) in [(220.0, 0.08), (160.0, 0.14), (104.0, 0.22)])
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.leaf.withValues(alpha: opacity),
              ),
            ),
          Container(
            width: 76,
            height: 76,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [AppColors.lime, AppColors.leaf], begin: Alignment.topLeft, end: Alignment.bottomRight),
              boxShadow: [BoxShadow(color: Color(0x332E8B2E), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: const Icon(Icons.location_on_rounded, color: Colors.white, size: 40),
          ),
          const Positioned(top: 26, right: 58, child: Icon(Icons.eco_rounded, color: AppColors.leaf, size: 28)),
          const Positioned(bottom: 34, left: 52, child: Icon(Icons.local_shipping_rounded, color: AppColors.primaryDark, size: 30)),
        ],
      ),
    );
  }
}
