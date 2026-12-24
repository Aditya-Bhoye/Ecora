import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/notifications_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/skeleton.dart';

/// Reminders inbox: price drops and back-in-stock for wishlist items, and restock nudges.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  @override
  void initState() {
    super.initState();
    final n = context.read<NotificationsProvider>();
    n.refresh().catchError((_) {});
    // Opening the inbox counts as seeing everything; the highlight stays until the next visit
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) n.markRead();
    });
  }

  static (IconData, Color) _look(String kind) => switch (kind) {
    'price_drop' => (Icons.trending_down_rounded, AppColors.coral),
    'back_in_stock' => (Icons.inventory_2_rounded, AppColors.primary),
    _ => (Icons.autorenew_rounded, AppColors.info),
  };

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t.toLocal());
    if (d.inMinutes < 1) return 'Just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return formatDate(t);
  }

  @override
  Widget build(BuildContext context) {
    final n = context.watch<NotificationsProvider>();
    final today = DateTime.now();
    bool isToday(AppNotification x) {
      final t = x.createdAt.toLocal();
      return t.year == today.year && t.month == today.month && t.day == today.day;
    }

    final fresh = n.items.where(isToday).toList();
    final older = n.items.where((x) => !isToday(x)).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [if (n.unread > 0) TextButton(onPressed: () => n.markRead(), child: const Text('Mark all read'))],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: n.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Email me these too', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Price drops, back in stock and restock reminders', style: TextStyle(fontSize: 12.5)),
                    value: n.emailReminders,
                    onChanged: (v) => n.setEmailReminders(v).catchError((e) {
                      if (context.mounted) showSnack(context, e.toString(), error: true);
                    }),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Offers and coupons by email', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Picks for your taste, wishlist deals and special offers', style: TextStyle(fontSize: 12.5)),
                    value: n.offerEmails,
                    onChanged: (v) => n.setOfferEmails(v).catchError((e) {
                      if (context.mounted) showSnack(context, e.toString(), error: true);
                    }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (!n.loaded)
              const ListSkeleton(rows: 3)
            else if (n.items.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 40),
                child: EmptyState(
                  icon: Icons.notifications_none_rounded,
                  title: 'Nothing yet',
                  message:
                      'Heart a product and we will tell you when its price drops or it is back in stock. '
                      'We also remind you when everyday things like soap or toothbrushes are due again.',
                ),
              )
            else ...[
              if (fresh.isNotEmpty) ...[const _Heading('Today'), for (final (i, x) in fresh.indexed) _tile(x, i)],
              if (older.isNotEmpty) ...[const _Heading('Earlier'), for (final (i, x) in older.indexed) _tile(x, i + fresh.length)],
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(AppNotification x, int i) {
    final (icon, color) = _look(x.kind);
    final p = x.product;
    return FadeSlideIn(
      index: i,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: x.read ? Colors.white : AppColors.primaryLight,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: p == null
                ? null
                : () {
                    context.read<NotificationsProvider>().markRead([x.id]);
                    context.push('/product/${p.id}', extra: p);
                  },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      NetImage(p?.image, width: 60, height: 60, radius: 14),
                      Positioned(
                        right: -6,
                        bottom: -6,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: Icon(icon, size: 13, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          x.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(x.body, style: const TextStyle(fontSize: 13, color: AppColors.muted)),
                        const SizedBox(height: 4),
                        Text(_ago(x.createdAt), style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                      ],
                    ),
                  ),
                  if (!x.read)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(top: 6),
                      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.muted, letterSpacing: 0.3),
    ),
  );
}
