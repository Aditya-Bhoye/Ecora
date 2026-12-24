import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../widgets/motion.dart';
import '../../state/auth_provider.dart';
import '../../widgets/brand.dart';

/// First screen for anyone who isn't signed in. Google is the only way in.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  String? _error;
  bool _busy = false;

  Future<void> _google() async {
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final user = await context.read<AuthProvider>().signInWithGoogle();
      if (!mounted || user == null) return;
      context.go('/');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 3),
              const Center(child: EcoraLogo(size: 160)),
              const SizedBox(height: 16),
              const FadeSlideIn(
                child: Text(
                  'Shop green,\nlive clean',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 32, height: 1.1, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.8),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Shop sustainably. Live responsibly.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: AppColors.muted),
              ),
              const Spacer(flex: 4),
              _GoogleButton(busy: _busy, onPressed: _google),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.danger),
                  ),
                ),
              const SizedBox(height: 18),
              const Text(
                'New here? Signing in creates your account.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}

/// White, outlined "Continue with Google" button with the colour G, per Google's branding guidelines.
class _GoogleButton extends StatelessWidget {
  final bool busy;
  final VoidCallback onPressed;
  const _GoogleButton({required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      child: OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF1F1F1F),
          disabledForegroundColor: const Color(0xFF1F1F1F),
          side: const BorderSide(color: Color(0xFF747775)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)) : const GoogleLogo(size: 22),
            const SizedBox(width: 12),
            Text(busy ? 'Signing in…' : 'Continue with Google'),
          ],
        ),
      ),
    );
  }
}
