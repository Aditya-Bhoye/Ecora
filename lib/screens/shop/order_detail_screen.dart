import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/payments.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../state/cart_provider.dart';
import '../../widgets/common.dart';

const _steps = ['placed', 'confirmed', 'shipped', 'delivered'];
const _next = {'placed': 'confirmed', 'confirmed': 'shipped', 'shipped': 'delivered'};

class OrderDetailScreen extends StatefulWidget {
  final String id;
  const OrderDetailScreen({super.key, required this.id});
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  Order? _order;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('get_order', {'p_id': widget.id});
      if (mounted) setState(() => _order = Order.fromJson(data['order']));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  // Paid online orders must be refunded first, which happens in the cancel-order Edge Function
  Future<dynamic> _refundAware(Future<dynamic> Function() call, Order o) async {
    try {
      return await call();
    } on ApiException catch (e) {
      if (e.message != 'REFUND_REQUIRED') rethrow;
      return api.fn('cancel-order', {'orderId': o.id});
    }
  }

  Future<dynamic> _setStatus(Order o, String next) => _refundAware(() => api.rpc('update_order_status', {'p_id': o.id, 'p_status': next}), o);

  Future<dynamic> _cancel(Order o) => _refundAware(() => api.rpc('cancel_order', {'p_id': o.id}), o);

  Future<void> _act(Future<dynamic> Function() fn, [String? success]) async {
    setState(() => _busy = true);
    try {
      await fn();
      await _load();
      if (success != null && mounted) showSnack(context, success);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pay() async {
    final cart = context.read<CartProvider>();
    setState(() => _busy = true);
    try {
      final outcome = await payForOrder(widget.id);
      await cart.refresh().catchError((_) {});
      await _load();
      if (mounted) {
        showSnack(context, switch (outcome) {
          PaymentOutcome.paid => 'Payment successful!',
          PaymentOutcome.refunded => 'This order had expired, so your payment is being refunded.',
          PaymentOutcome.cancelled => 'Payment cancelled',
        });
      }
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = _order;
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Order details')),
        body: EmptyState(icon: Icons.error_outline, title: 'Order not found', message: _error),
      );
    }
    if (o == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Order details')),
        body: const Loading(),
      );
    }

    final user = context.watch<AuthProvider>().user!;
    final isBuyer = o.buyerId == user.id;
    final isSeller = o.items.any((i) => i.sellerId == user.id);
    final canCancel = (isBuyer || user.isAdmin) && (o.status == 'placed' || o.status == 'confirmed');
    // Cancelled but the online payment is not refunded yet (the refund failed): it can be retried
    final refundPending = o.isCancelled && o.paymentMethod == 'online' && o.paymentStatus == 'paid';
    final next = _next[o.status];
    // A seller can only move an order whose items are all theirs; mixed orders are handled by an admin
    final sharedOrder = isSeller && !isBuyer && !user.isAdmin && o.otherSellers;
    final canAdvance = (isSeller || user.isAdmin) && !sharedOrder && next != null && !o.awaitingPayment;
    final stepIndex = _steps.indexOf(o.status);

    return Scaffold(
      appBar: AppBar(title: const Text('Order details')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (o.gift)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(18)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('🎁', style: TextStyle(fontSize: 24)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isSeller ? 'Gift order: pack without prices or invoice' : 'Sent as a gift: no prices in the parcel',
                            style: const TextStyle(color: AppColors.lime, fontWeight: FontWeight.w800),
                          ),
                          if (o.giftNote != null && o.giftNote!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              isSeller ? 'Add this note: "${o.giftNote}"' : 'Your note: "${o.giftNote}"',
                              style: const TextStyle(color: Colors.white, height: 1.4),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Order ${shortId(o.id)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            Text('Placed ${formatDateTime(o.createdAt)}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                          ],
                        ),
                      ),
                      o.awaitingPayment ? const StatusBadge('pending', label: 'Payment pending') : StatusBadge(o.status),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (o.isCancelled)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.dangerLight, borderRadius: BorderRadius.circular(10)),
                      child: Row(
                        children: [
                          const Icon(Icons.cancel, color: AppColors.danger, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            'Cancelled ${o.timeOf('cancelled') != null ? formatDateTime(o.timeOf('cancelled')!) : ''}',
                            style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    )
                  else
                    for (var i = 0; i < _steps.length; i++)
                      _TimelineStep(
                        label: capitalize(_steps[i]),
                        at: o.timeOf(_steps[i]),
                        done: i <= stepIndex,
                        last: i == _steps.length - 1,
                        lineDone: i < stepIndex,
                      ),
                ],
              ),
            ),
            if (o.awaitingPayment && isBuyer)
              SectionCard(
                color: AppColors.warningLight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Payment not completed. Complete it to confirm your order.',
                      style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(style: accentButton, onPressed: _busy ? null : _pay, child: Text('Pay ${formatPrice(o.total)} now')),
                  ],
                ),
              ),
            SectionCard(
              title: 'Items',
              child: Column(
                children: [
                  for (final i in o.items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          GestureDetector(onTap: () => context.push('/product/${i.productId}'), child: NetImage(i.image, width: 56, height: 56, radius: 6)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  i.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                                Text('${i.qty} × ${formatPrice(i.price)}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                                if (isBuyer && o.status == 'delivered')
                                  GestureDetector(
                                    onTap: () => _review(i),
                                    child: const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'Write a review',
                                        style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(formatPrice(i.price * i.qty), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            SectionCard(
              title: 'Delivery address',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(o.address.fullName, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(o.address.oneLine, style: const TextStyle(color: AppColors.muted)),
                  Text('📞 ${o.address.phone}', style: const TextStyle(color: AppColors.muted)),
                ],
              ),
            ),
            SectionCard(
              title: 'Payment',
              child: Column(
                children: [
                  _kv('Method', o.paymentMethod == 'cod' ? 'Cash on delivery' : 'Online (Cashfree)'),
                  _kv('Status', capitalize(o.paymentStatus)),
                  if (o.paymentId != null) _kv('Payment ID', o.paymentId!),
                  const Divider(),
                  _kv('Subtotal', formatPrice(o.subtotal)),
                  if (o.discount > 0) _kv('Coupon${o.coupon != null ? ' (${o.coupon})' : ''}', '− ${formatPrice(o.discount)}'),
                  _kv('Delivery', o.shipping > 0 ? formatPrice(o.shipping) : 'FREE'),
                  _kv('Total', formatPrice(o.total), bold: true),
                ],
              ),
            ),
            if (sharedOrder && next != null)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'This order also has items from other sellers, so Ecora updates its status.',
                  style: TextStyle(color: AppColors.muted, height: 1.4),
                ),
              ),
            if (canAdvance)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          if (await confirm(context, 'Mark as $next?')) _act(() => _setStatus(o, next));
                        },
                  child: Text('Mark as ${capitalize(next)}'),
                ),
              ),
            if (canCancel)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () async {
                        final ok = await confirm(
                          context,
                          'Cancel this order?',
                          message: o.paymentStatus == 'paid' ? 'Your payment will be refunded.' : null,
                          ok: 'Cancel order',
                          danger: true,
                        );
                        if (ok) _act(() => _cancel(o), 'Order cancelled');
                      },
                child: const Text('Cancel order'),
              ),
            if (refundPending) ...[
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'This order is cancelled and its payment is being refunded.',
                  style: TextStyle(color: AppColors.muted, height: 1.4),
                ),
              ),
              if (isBuyer || user.isAdmin)
                OutlinedButton(
                  onPressed: _busy ? null : () => _act(() => api.fn('cancel-order', {'orderId': o.id}), 'Refund issued'),
                  child: const Text('Retry refund'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {bool bold = false}) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.w800, fontSize: 16) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: style ?? const TextStyle(color: AppColors.muted)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: style ?? const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _review(OrderItem item) async {
    var rating = 5;
    final comment = TextEditingController();
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Rate this product', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 14),
              RatingStars(value: rating.toDouble(), size: 36, onChanged: (v) => setSheet(() => rating = v)),
              const SizedBox(height: 14),
              TextField(
                controller: comment,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'Share your experience (optional)'),
              ),
              const SizedBox(height: 14),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Submit review')),
            ],
          ),
        ),
      ),
    );
    if (submitted != true) return;
    try {
      await api.rpc('add_review', {'p_product_id': item.productId, 'p_rating': rating, 'p_comment': comment.text.trim()});
      if (mounted) showSnack(context, 'Thanks! Your review has been posted.');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }
}

class _TimelineStep extends StatelessWidget {
  final String label;
  final DateTime? at;
  final bool done, last, lineDone;
  const _TimelineStep({required this.label, required this.at, required this.done, required this.last, required this.lineDone});

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? AppColors.primary : Colors.white,
                  border: Border.all(color: done ? AppColors.primary : AppColors.border, width: 2),
                ),
                child: done ? const Icon(Icons.check, size: 12, color: Colors.white) : null,
              ),
              if (!last) Expanded(child: Container(width: 2, color: lineDone ? AppColors.primary : AppColors.border)),
            ],
          ),
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontWeight: FontWeight.w700, color: done ? AppColors.text : AppColors.muted),
                ),
                if (at != null) Text(formatDateTime(at!), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
