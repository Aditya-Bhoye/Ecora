import 'package:flutter/widgets.dart';

import '../core/api_client.dart';
import '../core/local_notifications.dart';
import '../models/models.dart';
import 'auth_provider.dart';

/// The buyer's reminder inbox (price drops, back in stock, restock) and the unread badge count.
/// Refreshed on sign-in and whenever the app comes back to the foreground.
class NotificationsProvider extends ChangeNotifier with WidgetsBindingObserver {
  List<AppNotification> items = [];
  int unread = 0;
  bool emailReminders = true;

  /// Offer emails (welcome offer, wishlist nudges, campaigns); separate from the reminder emails.
  bool offerEmails = true;
  bool loaded = false;
  String? _userId;

  /// Inbox ids already seen this session; null until the first load (so old items don't pop up at sign-in).
  Set<int>? _seenIds;

  NotificationsProvider() {
    WidgetsBinding.instance.addObserver(this);
  }

  void updateAuth(AuthProvider auth) {
    final uid = auth.user?.id;
    if (uid == _userId) return;
    _userId = uid;
    items = [];
    unread = 0;
    loaded = false;
    _seenIds = null;
    if (uid == null) {
      notifyListeners();
    } else {
      LocalNotifications.instance.requestPermission().catchError((_) => false);
      refresh().catchError((_) {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _userId != null) refresh().catchError((_) {});
  }

  Future<void> refresh() async {
    if (_userId == null) return;
    final d = await api.rpc('my_notifications', {'p_limit': 60});
    items = (d['notifications'] as List).map((n) => AppNotification.fromJson(n)).toList();
    unread = (d['unread'] as num).toInt();
    emailReminders = d['emailReminders'] != false;
    offerEmails = d['offerEmails'] != false;
    loaded = true;
    _showNewItems();
    notifyListeners();
  }

  /// Phone notification for each unread item that arrived since the last check (app open only).
  void _showNewItems() {
    final seen = _seenIds;
    final current = items.map((n) => n.id).toSet();
    _seenIds = current;
    if (seen == null) return; // first load: just remember what is there
    for (final n in items) {
      if (!n.read && !seen.contains(n.id)) {
        LocalNotifications.instance
            .show(id: n.id, title: n.title, body: n.body)
            .catchError((_) {});
      }
    }
  }

  /// Marks [ids] as read (all when null), updating the badge at once.
  Future<void> markRead([List<int>? ids]) async {
    if (unread == 0) return;
    items = [
      for (final n in items)
        ids == null || ids.contains(n.id)
            ? AppNotification(id: n.id, kind: n.kind, title: n.title, body: n.body, product: n.product, createdAt: n.createdAt, read: true)
            : n,
    ];
    unread = items.where((n) => !n.read).length;
    notifyListeners();
    try {
      final d = await api.rpc('read_notifications', {'p_ids': ids});
      unread = (d['unread'] as num).toInt();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setEmailReminders(bool on) async {
    emailReminders = on;
    notifyListeners();
    try {
      await api.rpc('set_email_reminders', {'p_on': on});
    } catch (_) {
      emailReminders = !on;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setOfferEmails(bool on) async {
    offerEmails = on;
    notifyListeners();
    try {
      await api.rpc('set_offer_emails', {'p_on': on});
    } catch (_) {
      offerEmails = !on;
      notifyListeners();
      rethrow;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
