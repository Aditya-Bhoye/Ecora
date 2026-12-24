import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/cart_provider.dart';
import 'common.dart';

/// Bottom sheet where the shopper picks a quantity, then adds to the bag (or goes straight to checkout).
/// Shows the "Added to bag" notification afterwards. [toastBottom] lifts it above a bottom bar.
Future<void> showAddToBag(BuildContext context, Product product, {bool buyNow = false, double toastBottom = 24}) {
  final router = GoRouter.of(context);
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.4),
    builder: (sheetContext) => _AddSheet(
      product: product,
      buyNow: buyNow,
      onDone: (qty) {
        Navigator.of(sheetContext).pop();
        if (buyNow) {
          router.push('/checkout?productId=${product.id}&qty=$qty');
        } else {
          showBagToast(context, product, qty, bottom: toastBottom);
        }
      },
    ),
  );
}

class _AddSheet extends StatefulWidget {
  final Product product;
  final bool buyNow;
  final void Function(int qty) onDone;
  const _AddSheet({required this.product, required this.buyNow, required this.onDone});

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  int _qty = 1;
  bool _busy = false;

  int get _max => widget.product.stock.clamp(1, 10);

  Future<void> _confirm() async {
    if (widget.buyNow) return widget.onDone(_qty);
    setState(() => _busy = true);
    try {
      await context.read<CartProvider>().add(widget.product.id, _qty);
      widget.onDone(_qty);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final off = discountPct(p.price, p.mrp);
    return Container(
      padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + MediaQuery.of(context).padding.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 5,
            decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              NetImage(p.image, width: 78, height: 78, radius: 18),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.ink),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          formatPrice(p.price),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                        if (off > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            formatPrice(p.mrp),
                            style: const TextStyle(fontSize: 12, color: AppColors.muted, decoration: TextDecoration.lineThrough),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$off% off',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.primary),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Quantity',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.ink),
                    ),
                    Text(p.stock < 10 ? 'Only ${p.stock} left' : 'In stock', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ],
                ),
              ),
              _Stepper(value: _qty, max: _max, onChanged: (q) => setState(() => _qty = q)),
            ],
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 58,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.ink,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
              ),
              onPressed: _busy ? null : _confirm,
              child: _busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(widget.buyNow ? Icons.flash_on_rounded : Icons.shopping_bag_outlined, size: 20),
                        const SizedBox(width: 8),
                        Text(widget.buyNow ? 'Buy now' : 'Add to bag', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(width: 10),
                        Container(
                          width: 4,
                          height: 4,
                          decoration: const BoxDecoration(color: Colors.white54, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        _RollingText(formatPrice(p.price * _qty), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Large − n + stepper; the number rolls up or down as it changes.
class _Stepper extends StatelessWidget {
  final int value, max;
  final ValueChanged<int> onChanged;
  const _Stepper({required this.value, required this.max, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, bool on, VoidCallback tap, {bool filled = false}) => Material(
      color: filled ? (on ? AppColors.ink : AppColors.border) : AppColors.soft,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: on ? tap : null,
        child: SizedBox(width: 44, height: 44, child: Icon(icon, color: filled ? Colors.white : (on ? AppColors.ink : AppColors.border))),
      ),
    );
    return Row(
      children: [
        btn(Icons.remove_rounded, value > 1, () => onChanged(value - 1)),
        SizedBox(
          width: 48,
          child: Center(
            child: _RollingText(
              '$value',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
          ),
        ),
        btn(Icons.add_rounded, value < max, () => onChanged(value + 1), filled: true),
      ],
    );
  }
}

/// Text that slides in from below when its value changes.
class _RollingText extends StatelessWidget {
  final String text;
  final TextStyle style;
  const _RollingText(this.text, {required this.style});

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 260),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, a) => ClipRect(
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(a),
        child: FadeTransition(opacity: a, child: child),
      ),
    ),
    child: Text(text, key: ValueKey(text), style: style),
  );
}

// ---------- "Added to bag" notification ----------
OverlayEntry? _toast;

/// Slides a dark notification up from the bottom with the product, the quantity and a "View bag" button.
void showBagToast(BuildContext context, Product product, int qty, {double bottom = 24}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final router = GoRouter.of(context);
  _toast?.remove();
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _BagToast(
      product: product,
      qty: qty,
      bottom: bottom,
      onView: () => router.go('/cart'),
      onGone: () {
        if (_toast == entry) _toast = null;
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _toast = entry;
  overlay.insert(entry);
}

class _BagToast extends StatefulWidget {
  final Product product;
  final int qty;
  final double bottom;
  final VoidCallback onView, onGone;
  const _BagToast({required this.product, required this.qty, required this.bottom, required this.onView, required this.onGone});

  @override
  State<_BagToast> createState() => _BagToastState();
}

class _BagToastState extends State<_BagToast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 260),
  );
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    Future.delayed(const Duration(milliseconds: 3200), _close);
  }

  Future<void> _close() async {
    if (_closing || !mounted) return;
    _closing = true;
    await _c.reverse();
    widget.onGone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slide = CurvedAnimation(parent: _c, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
    return Positioned(
      left: 16,
      right: 16,
      bottom: widget.bottom + MediaQuery.of(context).padding.bottom,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 1.6), end: Offset.zero).animate(slide),
        child: FadeTransition(
          opacity: _c,
          child: GestureDetector(
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 0) _close();
            },
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(colors: [Color(0xF0111814), Color(0xF0233328)]),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 12))],
                ),
                child: Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        NetImage(widget.product.image, width: 50, height: 50, radius: 16),
                        Positioned(
                          right: -4,
                          bottom: -4,
                          child: ScaleTransition(
                            scale: CurvedAnimation(
                              parent: _c,
                              curve: const Interval(0.4, 1, curve: Curves.elasticOut),
                            ),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: AppColors.lime,
                                shape: BoxShape.circle,
                                border: Border.all(color: AppColors.ink, width: 2),
                              ),
                              child: const Icon(Icons.check_rounded, size: 14, color: AppColors.ink),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Added to bag',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.qty} × ${widget.product.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: AppColors.lime,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          widget.onView();
                          _close();
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          child: Text(
                            'View bag',
                            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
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
