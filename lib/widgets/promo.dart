import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';
import 'motion.dart';
import 'scan_beam.dart';

// Marketing building blocks. Every number they show comes from the store: real coupons, MRP cuts,
// stock, ratings and the delivery rules in config.dart. Nothing here invents urgency or social proof.

/// Active coupons with what each saves on [subtotal]; an empty list when they cannot be loaded.
Future<List<Coupon>> fetchCoupons([double subtotal = 0]) async {
  try {
    final d = await api.rpc('list_coupons', {'p_subtotal': subtotal});
    return (d['coupons'] as List).map((c) => Coupon.fromJson(c)).toList();
  } catch (_) {
    return [];
  }
}

/// Opens the share sheet; failures (no share target) are ignored.
Future<void> shareText(String text, {String? subject}) async {
  try {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  } catch (_) {}
}

String productShareText(Product p) {
  final off = discountPct(p.price, p.mrp);
  return [
    '${p.title} on Ecora 🌱',
    off > 0 ? '${formatPrice(p.price)} ($off% off, MRP ${formatPrice(p.mrp)})' : formatPrice(p.price),
    if (p.eco.materials.isNotEmpty) 'Made from ${p.eco.materials}',
    'Free delivery above ${formatPrice(freeShippingAbove)} · Cash on delivery',
  ].join('\n');
}

void copyCode(BuildContext context, String code) {
  Clipboard.setData(ClipboardData(text: code));
  HapticFeedback.lightImpact();
  showSnack(context, 'Code $code copied. Paste it at checkout');
}

// ---------------------------------------------------------------------------------------------
// Offer ticker

/// A slim strip with the store's offers scrolling past, like a shop's LED sign.
class OfferTicker extends StatefulWidget {
  final List<String> messages;
  const OfferTicker({super.key, required this.messages});

  @override
  State<OfferTicker> createState() => _OfferTickerState();
}

class _OfferTickerState extends State<OfferTicker> with SingleTickerProviderStateMixin {
  static const _style = TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.2);
  static const _gap = '      ·      ';
  late final AnimationController _c = AnimationController(vsync: this);
  /// The line is drawn three times over, so sliding it by one copy's width loops seamlessly.
  /// A third of the child's width is exactly one copy, so the slide needs no pixel values.
  late final Animation<Offset> _scroll = Tween(begin: Offset.zero, end: const Offset(-1 / 3, 0)).animate(_c);
  String _line = '', _marquee = '';
  double _width = 1;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(OfferTicker old) {
    super.didUpdateWidget(old);
    if (old.messages.join() != widget.messages.join()) _measure();
  }

  void _measure() {
    _line = widget.messages.join(_gap) + _gap;
    _marquee = _line * 3;
    final tp = TextPainter(
      text: TextSpan(text: _line, style: _style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _width = math.max(tp.width, 1);
    // A steady ~40 px per second whatever the length
    _c.duration = Duration(milliseconds: (_width / 40 * 1000).round());
    _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.messages.isEmpty) return const SizedBox.shrink();
    return Container(
      height: 34,
      decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(999)),
      child: Row(
        children: [
          Container(
            margin: const EdgeInsets.all(4),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
            alignment: Alignment.center,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.local_offer_rounded, size: 13, color: AppColors.ink),
                SizedBox(width: 4),
                Text(
                  'OFFERS',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 0.6),
                ),
              ],
            ),
          ),
          Expanded(
            child: ClipRect(
              // Slides at the render level: the line is measured and laid out once, not every frame
              child: OverflowBox(
                maxWidth: double.infinity,
                alignment: Alignment.centerLeft,
                child: SlideTransition(
                  position: _scroll,
                  child: Text(_marquee, maxLines: 1, softWrap: false, style: _style),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ticker lines from the live coupons plus the delivery and payment promises.
List<String> offerLines(List<Coupon> coupons) => [
  'FREE delivery above ${formatPrice(freeShippingAbove)}',
  for (final c in coupons) 'Use ${c.code}: ${c.title}',
  'Cash on delivery available',
  '100% eco-friendly catalogue',
];

// ---------------------------------------------------------------------------------------------
// Coupons

const _ticketGradients = [AppGradients.night, AppGradients.leaf];

/// A coupon as a ticket: a coloured stub with the code, a perforated edge and the offer.
/// With [onApply] it has an Apply button (checkout); without it, tapping copies the code.
class CouponTicket extends StatelessWidget {
  final Coupon coupon;
  final int index;
  final bool applied;
  final VoidCallback? onApply;
  final double? width;
  const CouponTicket({super.key, required this.coupon, this.index = 0, this.applied = false, this.onApply, this.width});

  @override
  Widget build(BuildContext context) {
    final usable = coupon.usable || onApply == null;
    final g = _ticketGradients[index % _ticketGradients.length];
    final sub = onApply != null
        ? (coupon.usable ? 'Save ${formatPrice(coupon.saving!)} · ${coupon.description}' : (coupon.reason ?? coupon.description))
        : coupon.description;
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: onApply == null ? () => copyCode(context, coupon.code) : null,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: applied ? AppColors.primary : AppColors.border, width: applied ? 1.5 : 1),
            boxShadow: [BoxShadow(color: g.colors.first.withValues(alpha: 0.12), blurRadius: 14, offset: const Offset(0, 6))],
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 70,
                  decoration: BoxDecoration(
                    gradient: usable ? g : null,
                    color: usable ? null : AppColors.border,
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(17)),
                  ),
                  alignment: Alignment.center,
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: Text(
                      coupon.code,
                      style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.2, fontSize: 12.5, color: usable ? Colors.white : AppColors.muted),
                    ),
                  ),
                ),
                const _Perforation(),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 12, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          coupon.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: onApply != null && coupon.usable ? AppColors.primaryDark : AppColors.muted,
                            fontWeight: onApply != null && coupon.usable ? FontWeight.w600 : null,
                          ),
                        ),
                        if (onApply == null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.copy_rounded, size: 13, color: g.colors.first),
                              const SizedBox(width: 4),
                              Text(
                                'Tap to copy',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: g.colors.first),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (onApply != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TextButton(
                        onPressed: coupon.usable && !applied ? onApply : null,
                        child: Text(applied ? 'Applied' : 'Apply', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dotted tear line between a ticket's stub and its body.
class _Perforation extends StatelessWidget {
  const _Perforation();
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 8,
    child: LayoutBuilder(
      builder: (_, c) {
        final n = math.max(1, (c.maxHeight / 8).floor());
        return Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: List.generate(n, (_) => Container(width: 2, height: 4, color: AppColors.border)),
        );
      },
    ),
  );
}

/// Horizontal row of coupons that copy their code on tap.
class CouponRail extends StatelessWidget {
  final List<Coupon> coupons;
  const CouponRail({super.key, required this.coupons});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 104,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: coupons.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (_, i) => LaunchIn(
        index: i,
        child: CouponTicket(coupon: coupons[i], index: i, width: 270),
      ),
    ),
  );
}

/// Bottom sheet listing every active coupon.
Future<void> showCouponsSheet(BuildContext context) async {
  final coupons = await fetchCoupons();
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Offers & coupons',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const Text('Tap a coupon to copy its code', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 14),
            if (coupons.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No offers right now. Check back soon!', textAlign: TextAlign.center),
              )
            else
              for (var i = 0; i < coupons.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: CouponTicket(coupon: coupons[i], index: i),
                ),
          ],
        ),
      ),
    ),
  );
}

/// The first-order offer, shown once to a buyer who has not ordered yet (the server decides eligibility).
Future<void> showWelcomeOffer(BuildContext context, Coupon coupon) => showModalBottomSheet(
  context: context,
  backgroundColor: Colors.transparent,
  builder: (c) => Container(
    margin: const EdgeInsets.all(12),
    padding: EdgeInsets.fromLTRB(22, 26, 22, 18 + MediaQuery.of(c).padding.bottom),
    decoration: BoxDecoration(gradient: AppGradients.night, borderRadius: BorderRadius.circular(30)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: const BoxDecoration(color: AppColors.lime, shape: BoxShape.circle),
          child: const Icon(Icons.redeem_rounded, size: 32, color: AppColors.ink),
        ),
        const SizedBox(height: 8),
        const SizedBox(height: 6),
        const Text(
          'Welcome to Ecora!',
          style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.4),
        ),
        const SizedBox(height: 4),
        Text(
          coupon.title,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        if (coupon.description.isNotEmpty)
          Text(
            coupon.description,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
          ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.lime.withValues(alpha: 0.6), width: 1.5),
          ),
          child: Text(
            coupon.code,
            style: const TextStyle(color: AppColors.lime, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 3),
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.lime, foregroundColor: AppColors.ink),
            onPressed: () {
              Navigator.pop(c);
              copyCode(context, coupon.code);
            },
            child: const Text('Copy code & start shopping'),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text('Maybe later', style: TextStyle(color: Colors.white.withValues(alpha: 0.85))),
        ),
      ],
    ),
  ),
);

// ---------------------------------------------------------------------------------------------
// Deal of the day

/// Time left until local midnight, ticking every second.
class Countdown extends StatefulWidget {
  final Widget Function(BuildContext, Duration) builder;
  const Countdown({super.key, required this.builder});

  static Duration untilMidnight() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + 1).difference(now);
  }

  static String hms(Duration d) => [d.inHours, d.inMinutes % 60, d.inSeconds % 60].map((v) => v.toString().padLeft(2, '0')).join(':');

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  late final Timer _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  // Ticks every second: its own layer, so only the countdown repaints
  Widget build(BuildContext context) => RepaintBoundary(child: widget.builder(context, Countdown.untilMidnight()));
}

/// Today's pick among the biggest real discounts; it changes at midnight, which is what the timer counts to.
Product? dealOfTheDay(Iterable<Product> products) {
  final pool = products.where((p) => p.stock > 0 && discountPct(p.price, p.mrp) > 0).toList()
    ..sort((a, b) => discountPct(b.price, b.mrp).compareTo(discountPct(a.price, a.mrp)));
  if (pool.isEmpty) return null;
  final top = pool.take(5).toList();
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day).difference(DateTime(2024)).inDays;
  return top[day % top.length];
}

class DealOfTheDay extends StatelessWidget {
  final Product product;
  const DealOfTheDay({super.key, required this.product});

  @override
  Widget build(BuildContext context) {
    final p = product;
    final off = discountPct(p.price, p.mrp);
    return Pressable(
      onTap: () => context.push('/product/${p.id}', extra: p),
      child: ScanBeam(
        radius: 26,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: AppGradients.deal,
            borderRadius: BorderRadius.circular(26),
            boxShadow: const [BoxShadow(color: Color(0x33111814), blurRadius: 22, offset: Offset(0, 10))],
          ),
          child: Row(
            children: [
              Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
                    child: NetImage(p.image, width: 118, height: 118, radius: 18),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(gradient: AppGradients.sale, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        '$off% OFF',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(999)),
                      child: const Text(
                        'DEAL OF THE DAY',
                        style: TextStyle(color: AppColors.ink, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 0.6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      p.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          formatPrice(p.price),
                          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: Colors.white),
                        ),
                        const SizedBox(width: 6),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            formatPrice(p.mrp),
                            style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.5), decoration: TextDecoration.lineThrough),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Countdown(
                      builder: (_, left) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.timer_outlined, size: 14, color: AppColors.lime),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Next deal in ${Countdown.hms(left)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Trust, savings and delivery

/// Four promises the store keeps, in one quiet white card.
class TrustStrip extends StatelessWidget {
  /// Icon colour (Home passes the current hero colour).
  final Color accent;
  const TrustStrip({super.key, this.accent = AppColors.primary});

  static final _items = [
    (Icons.local_shipping_outlined, 'Free delivery', 'above ${formatPrice(freeShippingAbove)}'),
    (Icons.payments_outlined, 'Cash on', 'delivery'),
    (Icons.verified_user_outlined, 'Secure', 'UPI & cards'),
    (Icons.eco_outlined, 'Eco-scored', 'products'),
  ];

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
    child: Row(
      children: [
        for (final (icon, title, sub) in _items)
          Expanded(
            child: Column(
              children: [
                Icon(icon, size: 22, color: accent),
                const SizedBox(height: 5),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.ink),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: AppColors.muted),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// "You're saving ₹X" in a celebratory banner.
class SavingsBanner extends StatelessWidget {
  final double amount;
  final String? detail;
  const SavingsBanner({super.key, required this.amount, this.detail});

  @override
  Widget build(BuildContext context) {
    if (amount <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          const Icon(Icons.savings_outlined, color: AppColors.primaryDark),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: amount),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) => Text(
                    "You're saving ${formatPrice(v.round())}",
                    style: const TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
                if (detail != null) Text(detail!, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Progress towards free delivery; turns into a celebration once it is unlocked.
class FreeDeliveryProgress extends StatelessWidget {
  final double subtotal;
  const FreeDeliveryProgress({super.key, required this.subtotal});

  @override
  Widget build(BuildContext context) {
    final done = subtotal >= freeShippingAbove;
    final t = (subtotal / freeShippingAbove).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(done ? Icons.celebration_rounded : Icons.local_shipping_rounded, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  done
                      ? const TextSpan(text: 'You have unlocked FREE delivery')
                      : TextSpan(
                          children: [
                            const TextSpan(text: 'Add '),
                            TextSpan(
                              text: formatPrice(freeShippingAbove - subtotal),
                              style: const TextStyle(color: AppColors.primary),
                            ),
                            const TextSpan(text: ' more for FREE delivery'),
                          ],
                        ),
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Container(
              height: 6,
              color: AppColors.soft,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: t),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: v,
                  child: const DecoratedBox(decoration: BoxDecoration(gradient: AppGradients.leaf)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Only N left" with a bar that empties as stock runs out (shown for stock under 10).
class StockMeter extends StatelessWidget {
  final int stock;
  const StockMeter({super.key, required this.stock});

  @override
  Widget build(BuildContext context) {
    if (stock <= 0 || stock >= 10) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Only $stock left in stock',
          style: const TextStyle(color: AppColors.coral, fontWeight: FontWeight.w800, fontSize: 13),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Container(
            height: 6,
            color: AppColors.coralSoft,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: stock / 10,
              child: const DecoratedBox(decoration: BoxDecoration(gradient: AppGradients.sale)),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Product ribbons

/// The one ribbon worth showing on a product card, from its real ratings, stock and eco score.
String? productRibbon(Product p) {
  if (p.ratingCount >= 5 && p.ratingAvg >= 4.5) return '★ Top rated';
  if (p.ratingCount >= 10) return 'Popular';
  if (p.stock > 0 && p.stock < 10) return 'Only ${p.stock} left';
  if (p.ecoScore >= 80) return 'Eco ${p.ecoScore}';
  return null;
}

// ---------------------------------------------------------------------------------------------
// Confetti

/// Plays a burst of confetti over [child] once, when it first appears.
class ConfettiBurst extends StatefulWidget {
  final Widget child;
  const ConfettiBurst({super.key, required this.child});
  @override
  State<ConfettiBurst> createState() => _ConfettiBurstState();
}

class _ConfettiBurstState extends State<ConfettiBurst> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800))..forward();
  late final List<_Piece> _pieces = () {
    final r = math.Random();
    const colors = [AppColors.primary, AppColors.lime, AppColors.leaf, AppColors.sun, AppColors.ink];
    return List.generate(90, (_) {
      final angle = -math.pi / 2 + (r.nextDouble() - 0.5) * math.pi * 0.9;
      final speed = 0.6 + r.nextDouble() * 0.9;
      return _Piece(
        dx: math.cos(angle) * speed,
        dy: math.sin(angle) * speed,
        spin: (r.nextDouble() - 0.5) * 14,
        size: 6 + r.nextDouble() * 6,
        color: colors[r.nextInt(colors.length)],
        round: r.nextBool(),
      );
    });
  }();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) => CustomPaint(painter: _ConfettiPainter(_pieces, _c.value)),
          ),
        ),
      ),
    ],
  );
}

class _Piece {
  final double dx, dy, spin, size;
  final Color color;
  final bool round;
  const _Piece({required this.dx, required this.dy, required this.spin, required this.size, required this.color, required this.round});
}

class _ConfettiPainter extends CustomPainter {
  final List<_Piece> pieces;
  final double t;
  _ConfettiPainter(this.pieces, this.t);

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final origin = Offset(size.width / 2, size.height * 0.38);
    final scale = size.height * 0.9;
    final fade = t < 0.7 ? 1.0 : (1 - t) / 0.3;
    for (final p in pieces) {
      // Thrown outwards, then gravity pulls it down
      final pos = origin + Offset(p.dx * t * scale * 0.6, (p.dy * t + 1.1 * t * t) * scale * 0.6);
      final paint = Paint()..color = p.color.withValues(alpha: fade);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.spin * t);
      if (p.round) {
        canvas.drawCircle(Offset.zero, p.size / 2.4, paint);
      } else {
        canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size * 0.5), paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
