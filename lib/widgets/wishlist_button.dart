import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../state/wishlist_provider.dart';
import 'common.dart';

/// Round ♡ button that adds/removes a product from the wishlist.
class WishlistButton extends StatefulWidget {
  final String productId;
  final double size;
  const WishlistButton(this.productId, {super.key, this.size = 34});

  @override
  State<WishlistButton> createState() => _WishlistButtonState();
}

class _WishlistButtonState extends State<WishlistButton> with SingleTickerProviderStateMixin {
  late final _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), lowerBound: 0.8, upperBound: 1.15)..value = 1;

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    _pop.forward(from: 0.8).then((_) => _pop.animateTo(1));
    try {
      await context.read<WishlistProvider>().toggle(widget.productId);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = context.select<WishlistProvider, bool>((w) => w.contains(widget.productId));
    return ScaleTransition(
      scale: _pop,
      child: Material(
        color: Colors.white.withValues(alpha: 0.92),
        shape: const CircleBorder(),
        elevation: 1,
        shadowColor: Colors.black26,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _toggle,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Icon(
              saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              size: widget.size * 0.56,
              color: saved ? const Color(0xFFE5484D) : AppColors.ink,
            ),
          ),
        ),
      ),
    );
  }
}
