import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import 'motion.dart';
import 'glass.dart';

void showSnack(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? AppColors.coral : AppColors.primaryDark, behavior: SnackBarBehavior.floating));
}

Future<bool> confirm(BuildContext context, String title, {String? message, String ok = 'Yes', bool danger = false}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(
            ok,
            style: TextStyle(color: danger ? AppColors.danger : AppColors.primary, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return res ?? false;
}

class NetImage extends StatelessWidget {
  final String? path;
  final double? width, height;
  final double radius;
  const NetImage(this.path, {super.key, this.width, this.height, this.radius = 0});

  @override
  Widget build(BuildContext context) {
    final url = imageUrl(path);
    final placeholder = Container(width: width, height: height, color: AppColors.soft);
    if (url.isEmpty) {
      final empty = Container(
        width: width,
        height: height,
        color: AppColors.primaryLight,
        alignment: Alignment.center,
        child: const Icon(Icons.eco, color: AppColors.primary),
      );
      return radius == 0 ? empty : ClipRRect(borderRadius: BorderRadius.circular(radius), child: empty);
    }
    return LayoutBuilder(
      builder: (context, c) {
        // Decode at the size it is shown, not the full 900 px photo: far less memory and smoother scrolling
        final shown = width ?? (c.hasBoundedWidth ? c.maxWidth : 600);
        final px = (shown * MediaQuery.devicePixelRatioOf(context)).clamp(64, 1200).round();
        final img = CachedNetworkImage(
          imageUrl: url,
          width: width,
          height: height,
          fit: BoxFit.cover,
          memCacheWidth: px,
          fadeInDuration: const Duration(milliseconds: 260),
          fadeOutDuration: const Duration(milliseconds: 120),
          placeholder: (_, _) => placeholder,
          errorWidget: (_, _, _) => placeholder,
        );
        return radius == 0 ? img : ClipRRect(borderRadius: BorderRadius.circular(radius), child: img);
      },
    );
  }
}

class Loading extends StatelessWidget {
  const Loading({super.key});
  @override
  Widget build(BuildContext context) => const Center(child: CircularProgressIndicator(color: AppColors.primary));
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  const EmptyState({super.key, this.icon = Icons.eco_outlined, required this.title, this.message, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 40,
              backgroundColor: AppColors.primaryLight,
              child: Icon(icon, size: 40, color: AppColors.primary),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted, height: 1.4),
              ),
            ],
            if (actionLabel != null) ...[const SizedBox(height: 20), FilledButton(onPressed: onAction, child: Text(actionLabel!))],
          ],
        ),
      ),
    );
  }
}

class SignInPrompt extends StatelessWidget {
  final String message;
  const SignInPrompt({super.key, this.message = 'Sign in to continue'});
  @override
  Widget build(BuildContext context) =>
      EmptyState(icon: Icons.person_outline, title: "You're not signed in", message: message, actionLabel: 'Sign in', onAction: () => context.push('/login'));
}

class SectionCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final Color? color;
  const SectionCard({super.key, this.title, this.trailing, required this.child, this.color});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title!,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.2),
                      ),
                    ),
                    ?trailing,
                  ],
                ),
              ),
            child,
          ],
        ),
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  final String status;
  final String? label;
  const StatusBadge(this.status, {super.key, this.label});

  static const _tones = {
    'approved': [AppColors.primaryLight, AppColors.primaryDark],
    'delivered': [AppColors.primaryLight, AppColors.primaryDark],
    'paid': [AppColors.primaryLight, AppColors.primaryDark],
    'confirmed': [AppColors.infoLight, AppColors.info],
    'shipped': [AppColors.infoLight, AppColors.info],
    'placed': [AppColors.warningLight, AppColors.warning],
    'pending': [AppColors.warningLight, AppColors.warning],
    'rejected': [AppColors.dangerLight, AppColors.danger],
    'cancelled': [AppColors.dangerLight, AppColors.danger],
    'failed': [AppColors.dangerLight, AppColors.danger],
    'refunded': [Color(0xFFF3E5F5), Color(0xFF6A1B9A)],
  };

  @override
  Widget build(BuildContext context) {
    final t = _tones[status] ?? [AppColors.border, AppColors.text];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: t[0], borderRadius: BorderRadius.circular(999)),
      child: Text(
        label ?? capitalize(status),
        style: TextStyle(color: t[1], fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class RatingStars extends StatelessWidget {
  final double value;
  final int? count;
  final double size;
  final ValueChanged<int>? onChanged;
  const RatingStars({super.key, required this.value, this.count, this.size = 14, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          GestureDetector(
            onTap: onChanged == null ? null : () => onChanged!(i),
            child: Icon(value >= i ? Icons.star : (value >= i - 0.5 ? Icons.star_half : Icons.star_border), size: size, color: AppColors.accent),
          ),
        if (count != null)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text('($count)', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ),
      ],
    );
  }
}

class QtyStepper extends StatelessWidget {
  final int value, min, max;
  final ValueChanged<int> onChanged;
  final bool disabled;
  const QtyStepper({super.key, required this.value, required this.onChanged, this.min = 1, this.max = 99, this.disabled = false});

  @override
  Widget build(BuildContext context) {
    final canDec = !disabled && value > min;
    final canInc = !disabled && value < max;
    return Container(
      decoration: BoxDecoration(color: AppColors.soft, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.remove_rounded, color: canDec ? AppColors.ink : AppColors.border),
            onPressed: canDec ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 24,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.add_rounded, color: canInc ? AppColors.ink : AppColors.border),
            onPressed: canInc ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }
}

class FilterChips<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;
  const FilterChips({super.key, required this.options, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          for (final (value, label) in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(label, style: TextStyle(color: value == selected ? Colors.white : AppColors.text)),
                selected: value == selected,
                onSelected: (_) => onSelected(value),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom action bar used by cart, checkout and product screens.
class BottomBar extends StatelessWidget {
  final List<Widget> children;
  const BottomBar({super.key, required this.children});
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [BoxShadow(color: Color(0x14111814), blurRadius: 24, offset: Offset(0, -6))],
      ),
      padding: EdgeInsets.fromLTRB(18, 14, 18, 14 + MediaQuery.of(context).padding.bottom),
      child: Row(children: children),
    );
  }
}

class StatTile extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final Color tone;
  const StatTile({super.key, required this.icon, required this.label, required this.value, this.tone = AppColors.primary});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tone, size: 20),
            const SizedBox(height: 4),
            FittedBox(
              child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            ),
            Text(
              label,
              style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class NavTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback onTap;
  final int? badge;
  final bool highlight, danger;

  /// Icon colour; the icon sits on a soft wash of it.
  final Color? tone;
  const NavTile({
    super.key,
    required this.icon,
    required this.label,
    this.sub,
    required this.onTap,
    this.badge,
    this.highlight = false,
    this.danger = false,
    this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.danger : (tone ?? AppColors.primary);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: highlight ? const BorderSide(color: AppColors.primary, width: 1.5) : BorderSide.none,
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: danger ? AppColors.dangerLight : color.withValues(alpha: 0.13),
          child: Icon(icon, color: color),
        ),
        title: Text(
          label,
          style: TextStyle(fontWeight: FontWeight.w700, color: danger ? AppColors.danger : AppColors.text),
        ),
        subtitle: sub == null ? null : Text(sub!, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (badge != null && badge! > 0) Badge(label: Text('$badge'), backgroundColor: AppColors.accent, textColor: AppColors.text),
            const Icon(Icons.chevron_right, color: AppColors.muted),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

/// Pill button filled with a gradient and a matching glow, for the main call to action on a screen.
class GradientButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final Gradient gradient;
  final double height;
  final EdgeInsetsGeometry padding;
  const GradientButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.gradient = AppGradients.cta,
    this.height = 54,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
  });

  @override
  State<GradientButton> createState() => _GradientButtonState();
}

class _GradientButtonState extends State<GradientButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed, gradient = widget.gradient, height = widget.height, padding = widget.padding, child = widget.child;
    final enabled = onPressed != null;
    final glow = gradient is LinearGradient ? gradient.colors.last : AppColors.primary;
    // Sinks a touch while pressed and springs back: a tactile feel on every main button
    return Listener(
      onPointerDown: enabled ? (_) => setState(() => _down = true) : null,
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: Duration(milliseconds: _down ? 90 : 320),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.45,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: gradient,
              borderRadius: BorderRadius.circular(999),
              boxShadow: enabled ? [BoxShadow(color: glow.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 8))] : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onPressed,
                child: Container(
                  height: height,
                  padding: padding,
                  alignment: Alignment.center,
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                    child: IconTheme.merge(
                      data: const IconThemeData(color: Colors.white, size: 19),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round back arrow that always lands on Home, for the tab pages (Bag, Account, Wishlist).
class HomeBackButton extends StatelessWidget {
  const HomeBackButton({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Center(
      child: Pressable(onTap: () => context.go('/'), scale: 0.9, child: const GlassIconBadge(Icons.arrow_back_rounded, size: 42)),
    ),
  );
}
