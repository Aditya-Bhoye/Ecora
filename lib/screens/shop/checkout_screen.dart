import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/payments.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/cart_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/promo.dart';
import '../../widgets/scan_beam.dart';
import '../../widgets/skeleton.dart';

/// Checkout in three steps: delivery address, review the order and apply an offer, then pay.
class CheckoutScreen extends StatefulWidget {
  /// Set for "Buy now"; otherwise the cart is checked out.
  final String? productId;
  final int qty;
  const CheckoutScreen({super.key, this.productId, this.qty = 1});
  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  static const _steps = ['Address', 'Review', 'Payment'];

  Product? _buyNow;
  String? _addressId;
  // Online payment shows up once Cashfree is configured on the server (app_config.onlinePayments)
  String _method = 'cod';
  bool _onlineAvailable = false;
  bool _placing = false;
  int _step = 0;

  List<Coupon> _coupons = [];
  String? _coupon, _couponError;
  double _discount = 0;
  bool _applying = false;
  final _code = TextEditingController();
  // "This is a gift": no prices in the parcel, plus an optional note
  bool _gift = false;
  final _giftNote = TextEditingController();
  double? _couponsFor, _discountFor;
  List<Product> _suggest = [];
  String? _suggestFor;

  @override
  void initState() {
    super.initState();
    if (widget.productId != null) {
      api
          .rpc('get_product', {'p_id': widget.productId})
          .then((d) {
            if (mounted) setState(() => _buyNow = Product.fromJson(d['product']));
          })
          .catchError((e) {
            if (mounted) showSnack(context, e.toString(), error: true);
          });
    }
    context.read<AuthProvider>().refresh().catchError((_) {});
    api
        .rpc('app_config')
        .then((c) {
          if (mounted && c['onlinePayments'] == true) {
            setState(() {
              _onlineAvailable = true;
              _method = 'online';
            });
          }
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _syncAddress(List<Address> addresses) {
    if (addresses.any((a) => a.id == _addressId)) return;
    final def = addresses.where((a) => a.isDefault);
    _addressId = def.isNotEmpty ? def.first.id : (addresses.isEmpty ? null : addresses.last.id);
  }

  /// "People also buy" for the order's first item, leaving out what is already in it.
  void _loadSuggestions(List<CartItem> items) {
    if (items.isEmpty || items.first.product.id == _suggestFor) return;
    _suggestFor = items.first.product.id;
    api
        .rpc('product_suggestions', {'p_id': _suggestFor, 'p_limit': 10})
        .then((d) {
          if (!mounted) return;
          final inOrder = context.read<CartProvider>().cart.items.map((i) => i.product.id).toSet()..addAll(items.map((i) => i.product.id));
          setState(
            () => _suggest = [
              ...(d['together'] as List),
              ...(d['similar'] as List),
            ].map((x) => Product.fromJson(x)).where((p) => p.stock > 0 && !inOrder.contains(p.id)).toList(),
          );
        })
        .catchError((_) {});
  }

  /// Offers with what each saves on this subtotal (loaded once per subtotal). An applied coupon is
  /// checked again when the subtotal changes, e.g. after adding a suggested product.
  void _loadCoupons(double subtotal) {
    if (_coupon != null && _discountFor != null && _discountFor != subtotal && !_applying) {
      _discountFor = subtotal;
      Future.microtask(() => _apply(_coupon!, subtotal));
    }
    if (_couponsFor == subtotal) return;
    _couponsFor = subtotal;
    api
        .rpc('list_coupons', {'p_subtotal': subtotal})
        .then((d) {
          if (mounted) setState(() => _coupons = (d['coupons'] as List).map((c) => Coupon.fromJson(c)).toList());
        })
        .catchError((_) {});
  }

  Future<void> _apply(String code, double subtotal) async {
    if (code.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _applying = true;
      _couponError = null;
    });
    try {
      final d = await api.rpc('apply_coupon', {'p_code': code.trim(), 'p_subtotal': subtotal});
      if (!mounted) return;
      setState(() {
        _coupon = d['code'];
        _discount = (d['discount'] as num).toDouble();
        _discountFor = subtotal;
        _code.text = _coupon!;
      });
    } catch (e) {
      // A coupon that stopped applying (the order got smaller) is taken off
      if (!mounted) return;
      setState(() {
        _couponError = e.toString();
        _coupon = null;
        _discount = 0;
      });
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _removeCoupon() => setState(() {
    _coupon = null;
    _discount = 0;
    _code.clear();
  });

  Future<void> _placeOrder() async {
    if (_addressId == null) return showSnack(context, 'Please add a delivery address', error: true);
    setState(() => _placing = true);
    final router = GoRouter.of(context);
    final cart = context.read<CartProvider>();
    try {
      final data = await api.rpc('place_order', {
        'p_address_id': _addressId,
        'p_payment_method': _method,
        if (widget.productId != null)
          'p_items': [
            {'productId': widget.productId, 'qty': widget.qty},
          ],
        if (_coupon != null) 'p_coupon': _coupon,
        if (_gift) 'p_gift': true,
        if (_gift && _giftNote.text.trim().isNotEmpty) 'p_gift_note': _giftNote.text.trim(),
      });
      final orderId = data['order']['_id'] as String;

      if (_method == 'cod') {
        await cart.refresh().catchError((_) {});
        router.pushReplacement('/order-success/$orderId');
        return;
      }

      try {
        final outcome = await payForOrder(orderId);
        await cart.refresh().catchError((_) {});
        if (outcome == PaymentOutcome.paid) {
          router.pushReplacement('/order-success/$orderId');
        } else {
          if (mounted) {
            showSnack(
              context,
              outcome == PaymentOutcome.refunded
                  ? 'This order had expired, so your payment is being refunded.'
                  : 'Payment cancelled. You can pay later from the order page.',
            );
          }
          router.pushReplacement('/order/$orderId');
        }
      } catch (e) {
        if (mounted) showSnack(context, '$e. Your order is saved; retry from the order page.', error: true);
        router.pushReplacement('/order/$orderId');
      }
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  void _next() {
    if (_step == 0 && _addressId == null) return showSnack(context, 'Please add a delivery address', error: true);
    if (_step < 2) {
      setState(() => _step++);
    } else {
      _placeOrder();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user!;
    final cart = context.watch<CartProvider>().cart;
    _syncAddress(user.addresses);

    final loading = widget.productId != null && _buyNow == null;
    final items = loading ? <CartItem>[] : (widget.productId != null ? [CartItem(_buyNow!, widget.qty)] : cart.items);
    final subtotal = items.fold<double>(0, (s, i) => s + i.product.price * i.qty);
    final mrpTotal = items.fold<double>(0, (s, i) => s + (i.product.mrp > i.product.price ? i.product.mrp : i.product.price) * i.qty);
    final shipping = subtotal >= freeShippingAbove ? 0.0 : shippingFee;
    final total = subtotal - _discount + shipping;
    final saved = (mrpTotal - subtotal) + _discount + (shipping == 0 && subtotal > 0 ? shippingFee : 0);
    if (subtotal > 0) _loadCoupons(subtotal);
    if (widget.productId == null) _loadSuggestions(items);

    final pages = [() => _addressStep(user), () => _reviewStep(items, subtotal), () => _paymentStep(user, subtotal, shipping, total, saved)];

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step--);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          title: const Text('Checkout'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(64),
            child: _StepBar(steps: _steps, current: _step),
          ),
        ),
        body: loading
            ? const ListSkeleton(rows: 3)
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(_step),
                  child: ScanScope(enabled: false, child: pages[_step]()),
                ),
              ),
        bottomNavigationBar: loading
            ? null
            : BottomBar(
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: Text(
                          formatPrice(total),
                          key: ValueKey(total),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                      ),
                      if (_discount > 0)
                        Text(
                          '${formatPrice(_discount)} off with $_coupon',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.coral, fontWeight: FontWeight.w800),
                        )
                      else
                        const Text('incl. delivery', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    ],
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 54,
                      child: GradientButton(
                        onPressed: _placing || items.isEmpty || (_step == 0 && _addressId == null) ? null : _next,
                        child: _placing
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    _step < 2 ? 'Continue' : (_method == 'cod' ? 'Place order' : 'Pay ${formatPrice(total)}'),
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(_step < 2 ? Icons.arrow_forward_rounded : Icons.lock_rounded, size: 18),
                                ],
                              ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ---------- step 1: address ----------
  Widget _addressStep(User user) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const _StepTitle('Where should we deliver?', 'Pick an address or add a new one'),
      RadioGroup<String>(
        groupValue: _addressId,
        onChanged: (v) => setState(() => _addressId = v),
        child: Column(
          children: [
            for (final a in user.addresses)
              _Option(
                selected: _addressId == a.id,
                onTap: () => setState(() => _addressId = a.id),
                leading: Radio<String>(value: a.id),
                title: a.fullName + (a.isDefault ? '  ·  Default' : ''),
                subtitle: '${a.oneLine}\n${a.phone}',
                icon: Icons.home_outlined,
              ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ink,
          side: const BorderSide(color: AppColors.border, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          minimumSize: const Size.fromHeight(56),
        ),
        onPressed: () => context.push('/address/new'),
        icon: const Icon(Icons.add_location_alt_outlined),
        label: Text(user.addresses.isEmpty ? 'Add delivery address' : 'Add a new address'),
      ),
    ],
  );

  /// "This is a gift": the parcel ships without prices, with an optional note.
  Widget _giftCard() => AnimatedContainer(
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
    padding: const EdgeInsets.fromLTRB(14, 6, 8, 12),
    decoration: BoxDecoration(
      color: _gift ? AppColors.primaryLight : Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _gift ? AppColors.primary.withValues(alpha: 0.4) : AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('🎁', style: TextStyle(fontSize: 22)),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This is a gift',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                  ),
                  Text("Prices won't be on the packing slip", style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              ),
            ),
            Switch(value: _gift, onChanged: (v) => setState(() => _gift = v)),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: !_gift
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8, right: 6),
                  child: TextField(
                    controller: _giftNote,
                    maxLength: 200,
                    maxLines: 3,
                    minLines: 2,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(hintText: 'Add a note for them (optional)', counterText: null),
                  ),
                ),
        ),
      ],
    ),
  );

  // ---------- step 2: review + offers ----------
  Widget _reviewStep(List<CartItem> items, double subtotal) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      _StepTitle('Review your order', '${items.fold<int>(0, (s, i) => s + i.qty)} items'),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
        child: Column(
          children: [
            for (final i in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    NetImage(i.product.image, width: 56, height: 56, radius: 14),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            i.product.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          Text('${i.qty} × ${formatPrice(i.product.price)}', style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                        ],
                      ),
                    ),
                    Text(formatPrice(i.product.price * i.qty), style: const TextStyle(fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _giftCard(),
      const SizedBox(height: 18),
      const Text(
        'Offers & coupons',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
      ),
      const SizedBox(height: 10),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _coupon != null
            ? Container(
                key: const ValueKey('applied'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: const LinearGradient(colors: [Color(0xFFE6F6E4), Color(0xFFF4FBDF)]),
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.celebration_rounded, color: AppColors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$_coupon applied',
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryDark),
                          ),
                          Text('You save ${formatPrice(_discount)} on this order', style: const TextStyle(fontSize: 12.5, color: AppColors.primaryDark)),
                        ],
                      ),
                    ),
                    TextButton(onPressed: _removeCoupon, child: const Text('Remove')),
                  ],
                ),
              )
            : Column(
                key: const ValueKey('field'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _code,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            hintText: 'Enter coupon code',
                            prefixIcon: const Icon(Icons.local_offer_outlined),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(color: AppColors.border),
                            ),
                          ),
                          onSubmitted: (v) => _apply(v, subtotal),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 52,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.ink,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          onPressed: _applying ? null : () => _apply(_code.text, subtotal),
                          child: _applying
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Apply'),
                        ),
                      ),
                    ],
                  ),
                  if (_couponError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 4),
                      child: Text(
                        _couponError!,
                        style: const TextStyle(color: AppColors.danger, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
      ),
      const SizedBox(height: 12),
      for (var i = 0; i < _coupons.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: CouponTicket(coupon: _coupons[i], index: i, applied: _coupons[i].code == _coupon, onApply: () => _apply(_coupons[i].code, subtotal)),
        ),
      if (_suggest.isNotEmpty) ...[
        const SizedBox(height: 14),
        const Text(
          'People also buy',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink),
        ),
        const Text('Add them now and they ship with this order', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
        const SizedBox(height: 12),
        SizedBox(
          height: RailProductCard.height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: _suggest.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => LaunchIn(index: i, child: RailProductCard(_suggest[i])),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ],
  );

  // ---------- step 3: payment ----------
  Widget _paymentStep(User user, double subtotal, double shipping, double total, double saved) {
    final address = user.addresses.where((a) => a.id == _addressId).firstOrNull;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _StepTitle('How would you like to pay?', 'Your order is confirmed right after this'),
        RadioGroup<String>(
          groupValue: _method,
          onChanged: (v) => setState(() => _method = v!),
          child: Column(
            children: [
              if (_onlineAvailable)
                _Option(
                  selected: _method == 'online',
                  onTap: () => setState(() => _method = 'online'),
                  leading: const Radio<String>(value: 'online'),
                  title: 'Pay online',
                  subtitle: 'UPI, cards, netbanking, wallets (Cashfree)',
                  icon: Icons.credit_card,
                ),
              _Option(
                selected: _method == 'cod',
                onTap: () => setState(() => _method = 'cod'),
                leading: const Radio<String>(value: 'cod'),
                title: 'Cash on delivery',
                subtitle: 'Pay when your order arrives',
                icon: Icons.payments_outlined,
              ),
            ],
          ),
        ),
        if (address != null)
          SectionCard(
            title: 'Delivering to',
            trailing: TextButton(onPressed: () => setState(() => _step = 0), child: const Text('Change')),
            child: Text('${address.fullName}\n${address.oneLine}\n${address.phone}', style: const TextStyle(height: 1.45)),
          ),
        SectionCard(
          title: 'Price details',
          child: Column(
            children: [
              _PriceRow('Subtotal', formatPrice(subtotal)),
              if (_discount > 0) _PriceRow('Coupon ($_coupon)', '− ${formatPrice(_discount)}', color: AppColors.primary),
              _PriceRow('Delivery', shipping > 0 ? formatPrice(shipping) : 'FREE', color: shipping > 0 ? null : AppColors.primary),
              const Divider(),
              _PriceRow('Order total', formatPrice(total), bold: true),
            ],
          ),
        ),
        if (saved > 0) SavingsBanner(amount: saved, detail: 'MRP discounts, coupon and free delivery together'),
      ],
    );
  }
}

/// Address › Review › Payment with an animated progress line.
class _StepBar extends StatelessWidget {
  final List<String> steps;
  final int current;
  const _StepBar({required this.steps, required this.current});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Row(
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 3,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: current >= i ? 1 : 0),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    builder: (_, t, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: t,
                      child: Container(
                        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                  ),
                ),
              ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutBack,
                  width: i == current ? 30 : 26,
                  height: i == current ? 30 : 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < current ? AppColors.ink : (i == current ? AppColors.lime : Colors.white),
                    border: Border.all(color: i <= current ? AppColors.ink : AppColors.border, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: i < current
                      ? const Icon(Icons.check_rounded, size: 16, color: AppColors.lime)
                      : Text(
                          '${i + 1}',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: i <= current ? AppColors.ink : AppColors.muted),
                        ),
                ),
                const SizedBox(height: 4),
                Text(
                  steps[i],
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: i <= current ? AppColors.ink : AppColors.muted),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StepTitle extends StatelessWidget {
  final String title, sub;
  const _StepTitle(this.title, this.sub);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14, left: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
        ),
        const SizedBox(height: 2),
        Text(sub, style: const TextStyle(color: AppColors.muted)),
      ],
    ),
  );
}

class _Option extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Widget leading;
  final String title, subtitle;
  final IconData? icon;
  const _Option({required this.selected, required this.onTap, required this.leading, required this.title, required this.subtitle, this.icon});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.fromLTRB(4, 10, 14, 10),
          decoration: BoxDecoration(
            color: selected ? AppColors.primaryLight : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? AppColors.primary : AppColors.border, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              leading,
              if (icon != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(icon, color: AppColors.ink),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                    ),
                    Text(subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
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

class _PriceRow extends StatelessWidget {
  final String label, value;
  final bool bold;
  final Color? color;
  const _PriceRow(this.label, this.value, {this.bold = false, this.color});
  @override
  Widget build(BuildContext context) {
    const big = TextStyle(fontWeight: FontWeight.w800, fontSize: 16);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: bold ? big : const TextStyle(color: AppColors.muted)),
          ),
          Text(
            value,
            style: bold ? big : TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
