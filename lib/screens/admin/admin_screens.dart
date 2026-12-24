import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/auth_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';

AppBar _adminBar(String title) => AppBar(title: Text(title), backgroundColor: AppColors.primaryDark);

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});
  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  Map<String, dynamic> _s = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('admin_stats');
      if (mounted) setState(() => _s = Map<String, dynamic>.from(data['stats']));
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _open(String path) async {
    await context.push(path);
    _load();
  }

  String _v(String k) => _s[k]?.toString() ?? '–';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _adminBar('Admin panel'),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Marketplace overview', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.6,
              children: [
                StatTile(icon: Icons.payments, label: 'Revenue (paid)', value: formatPrice(_s['revenue'] as num?)),
                StatTile(icon: Icons.receipt_long, label: 'Orders', value: _v('orders'), tone: AppColors.info),
                StatTile(icon: Icons.people, label: 'Buyers', value: _v('users'), tone: AppColors.info),
                StatTile(icon: Icons.storefront, label: 'Sellers', value: _v('sellers')),
                StatTile(icon: Icons.sell, label: 'Live products', value: _v('products')),
                StatTile(icon: Icons.schedule, label: 'Awaiting approval', value: _v('pendingProducts'), tone: AppColors.warning),
              ],
            ),
            const SizedBox(height: 24),
            const Text('Manage', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            NavTile(
              icon: Icons.fact_check,
              label: 'Product approvals',
              sub: 'Review new and edited listings',
              badge: _s['pendingProducts'] as int?,
              onTap: () => _open('/admin/products'),
            ),
            NavTile(icon: Icons.people, label: 'Users', sub: 'Buyers, sellers, activation', onTap: () => _open('/admin/users')),
            NavTile(icon: Icons.receipt_long, label: 'All orders', sub: 'Track and manage orders', onTap: () => _open('/admin/orders')),
            NavTile(icon: Icons.smart_display_outlined, label: 'DIY videos', sub: 'YouTube ideas shown to buyers', onTap: () => _open('/admin/videos')),
            NavTile(icon: Icons.campaign_outlined, label: 'Send an offer', sub: 'Email a coupon and picks to opted-in buyers', onTap: () => _open('/admin/offers')),
          ],
        ),
      ),
    );
  }
}

class AdminProductsScreen extends StatefulWidget {
  const AdminProductsScreen({super.key});
  @override
  State<AdminProductsScreen> createState() => _AdminProductsScreenState();
}

class _AdminProductsScreenState extends State<AdminProductsScreen> {
  String _filter = 'pending';
  List<Product>? _products;
  String? _busyId;

  static const _reasons = ['Insufficient eco credentials', 'Poor quality images', 'Misleading description'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _products = null);
    try {
      final data = await api.rpc('admin_products', {'p_status': _filter});
      if (mounted) setState(() => _products = (data['products'] as List).map((p) => Product.fromJson(p)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _products = []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  Future<void> _setStatus(Product p, String status, [String? reason]) async {
    setState(() => _busyId = p.id);
    try {
      await api.rpc('admin_set_product_status', {'p_id': p.id, 'p_status': status, 'p_reason': reason});
      setState(() => _products!.removeWhere((x) => x.id == p.id));
      if (mounted) showSnack(context, status == 'approved' ? 'Approved: ${p.title}' : 'Rejected: ${p.title}');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _reject(Product p) async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Choose a reason', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            for (final r in _reasons)
              ListTile(
                title: Text(r),
                leading: const Icon(Icons.block, color: AppColors.danger),
                onTap: () => Navigator.pop(c, r),
              ),
          ],
        ),
      ),
    );
    if (reason != null) _setStatus(p, 'rejected', reason);
  }

  @override
  Widget build(BuildContext context) {
    final list = _products;
    return Scaffold(
      appBar: _adminBar('Product approvals'),
      body: Column(
        children: [
          FilterChips<String>(
            options: const [('pending', 'Pending'), ('approved', 'Approved'), ('rejected', 'Rejected')],
            selected: _filter,
            onSelected: (v) {
              _filter = v;
              _load();
            },
          ),
          Expanded(
            child: list == null
                ? const Loading()
                : list.isEmpty
                ? EmptyState(icon: Icons.task_alt, title: 'No $_filter products', message: _filter == 'pending' ? 'All caught up!' : null)
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        for (final p in list)
                          ProductRow(
                            p,
                            subtitle: p.sellerName,
                            onTap: () => context.push('/product/${p.id}'),
                            actions: [
                              if (p.status != 'approved')
                                FilledButton(
                                  style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
                                  onPressed: _busyId == p.id ? null : () => _setStatus(p, 'approved'),
                                  child: const Text('Approve'),
                                ),
                              if (p.status != 'rejected')
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 34)),
                                  onPressed: _busyId == p.id ? null : () => _reject(p),
                                  child: Text(p.status == 'approved' ? 'Unlist' : 'Reject'),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminUsersScreen extends StatefulWidget {
  const AdminUsersScreen({super.key});
  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  String _role = '';
  List<User>? _users;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('admin_users', {'p_role': _role});
      if (mounted) setState(() => _users = (data['users'] as List).map((u) => User.fromJson(u)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _users ??= []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  Future<void> _update(User u, Map<String, dynamic> patch) async {
    try {
      final data = await api.rpc('admin_update_user', {'p_id': u.id, 'p_is_active': patch['isActive'], 'p_seller_verified': patch['sellerVerified']});
      final updated = User.fromJson(data['user']);
      setState(() => _users = [for (final x in _users!) x.id == u.id ? updated : x]);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthProvider>().user;
    return Scaffold(
      appBar: _adminBar('Users'),
      body: Column(
        children: [
          FilterChips<String>(
            options: const [('', 'All'), ('buyer', 'Buyers'), ('seller', 'Sellers'), ('admin', 'Admins')],
            selected: _role,
            onSelected: (v) {
              setState(() {
                _role = v;
                _users = null;
              });
              _load();
            },
          ),
          Expanded(
            child: _users == null
                ? const Loading()
                : _users!.isEmpty
                ? const EmptyState(icon: Icons.people_outline, title: 'No users')
                : ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final u in _users!)
                        Opacity(
                          opacity: u.isActive ? 1 : 0.6,
                          child: Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: AppColors.primaryLight,
                                    child: Text(
                                      u.name.isEmpty ? '?' : u.name[0].toUpperCase(),
                                      style: const TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(u.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                            ),
                                            if (u.isSeller && u.verified)
                                              const Padding(
                                                padding: EdgeInsets.only(left: 4),
                                                child: Icon(Icons.verified, size: 16, color: AppColors.primary),
                                              ),
                                          ],
                                        ),
                                        Text(u.email, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                                        Text(
                                          '${capitalize(u.role)}${u.storeName != null ? ' · ${u.storeName}' : ''} · Joined ${formatDate(u.createdAt)}',
                                          style: const TextStyle(fontSize: 12, color: AppColors.muted),
                                        ),
                                        if (u.isSeller)
                                          GestureDetector(
                                            onTap: () => _update(u, {'sellerVerified': !u.verified}),
                                            child: Padding(
                                              padding: const EdgeInsets.only(top: 4),
                                              child: Text(
                                                u.verified ? 'Remove verified badge' : 'Mark as verified seller',
                                                style: const TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.w600),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (u.id == me?.id)
                                    const Text('You', style: TextStyle(color: AppColors.muted, fontSize: 12))
                                  else
                                    Column(
                                      children: [
                                        Switch(
                                          value: u.isActive,
                                          activeTrackColor: AppColors.primary,
                                          activeThumbColor: Colors.white,
                                          onChanged: (v) => _update(u, {'isActive': v}),
                                        ),
                                        Text(u.isActive ? 'Active' : 'Blocked', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminOrdersScreen extends StatefulWidget {
  const AdminOrdersScreen({super.key});
  @override
  State<AdminOrdersScreen> createState() => _AdminOrdersScreenState();
}

class _AdminOrdersScreenState extends State<AdminOrdersScreen> {
  String _status = '';
  List<Order>? _orders;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await api.rpc('admin_orders', {'p_status': _status});
      if (mounted) setState(() => _orders = (data['orders'] as List).map((o) => Order.fromJson(o)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _orders ??= []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _adminBar('All orders'),
      body: Column(
        children: [
          FilterChips<String>(
            options: [
              ('', 'All'),
              for (final s in ['placed', 'confirmed', 'shipped', 'delivered', 'cancelled']) (s, capitalize(s)),
            ],
            selected: _status,
            onSelected: (v) {
              setState(() {
                _status = v;
                _orders = null;
              });
              _load();
            },
          ),
          Expanded(
            child: _orders == null
                ? const Loading()
                : _orders!.isEmpty
                ? const EmptyState(icon: Icons.receipt_long_outlined, title: 'No orders')
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [for (final o in _orders!) OrderTile(o, subtitle: o.buyerName, onReturn: _load)],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// DIY & ideas videos: every video the admin has added, live or hidden.
class AdminVideosScreen extends StatefulWidget {
  const AdminVideosScreen({super.key});
  @override
  State<AdminVideosScreen> createState() => _AdminVideosScreenState();
}

class _AdminVideosScreenState extends State<AdminVideosScreen> {
  List<DiyVideo>? _videos;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await api.rpc('admin_videos');
      if (mounted) setState(() => _videos = (d['videos'] as List).map((v) => DiyVideo.fromJson(v)).toList());
    } catch (e) {
      if (mounted) {
        setState(() => _videos ??= []);
        showSnack(context, e.toString(), error: true);
      }
    }
  }

  Future<void> _edit([DiyVideo? v]) async {
    await context.push('/admin/video-form', extra: v);
    _load();
  }

  Future<void> _delete(DiyVideo v) async {
    if (!await confirm(context, 'Delete this video?', message: v.title, ok: 'Delete', danger: true)) return;
    try {
      await api.rpc('admin_delete_video', {'p_id': v.id});
      _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final videos = _videos;
    return Scaffold(
      appBar: _adminBar('DIY videos'),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add video'),
      ),
      body: videos == null
          ? const ListSkeleton(rows: 4)
          : videos.isEmpty
          ? const EmptyState(
              icon: Icons.smart_display_outlined,
              title: 'No videos yet',
              message: 'Add YouTube DIY and how-to videos. Buyers see them on Home, product pages and the Ideas page.',
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                itemCount: videos.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final v = videos[i];
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _edit(v),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: AspectRatio(aspectRatio: 16 / 9, child: NetImage(v.thumbnail, radius: 10)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    [
                                      v.kindLabel,
                                      v.tags.isEmpty ? (v.category?.name ?? 'No material') : v.tags.join(', '),
                                      '${v.products.length} products',
                                    ].join(' · '),
                                    style: const TextStyle(fontSize: 12, color: AppColors.muted),
                                  ),
                                  const SizedBox(height: 4),
                                  StatusBadge(v.active ? 'approved' : 'pending', label: v.active ? 'Live' : 'Hidden'),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                              onPressed: () => _delete(v),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// Add or edit a video: paste a YouTube link, then tag a category and the products it uses.
class AdminVideoFormScreen extends StatefulWidget {
  final DiyVideo? video;
  const AdminVideoFormScreen({super.key, this.video});
  @override
  State<AdminVideoFormScreen> createState() => _AdminVideoFormScreenState();
}

class _AdminVideoFormScreenState extends State<AdminVideoFormScreen> {
  late final _link = TextEditingController(text: widget.video?.watchUrl ?? '');
  late final _title = TextEditingController(text: widget.video?.title ?? '');
  late final _desc = TextEditingController(text: widget.video?.description ?? '');
  final _search = TextEditingController();
  late String? _categoryId = widget.video?.category?.id;
  late bool _active = widget.video?.active ?? true;
  late String _kind = widget.video?.kind ?? 'make';
  late final _tags = TextEditingController(text: widget.video?.tags.join(', ') ?? '');
  late final List<Product> _products = [...?widget.video?.products];
  List<Category> _categories = [];
  List<Product> _results = [];
  bool _saving = false;

  String? get _youtubeId => DiyVideo.parseYoutubeId(_link.text);

  @override
  void initState() {
    super.initState();
    api
        .rpc('list_categories')
        .then((d) {
          if (mounted) setState(() => _categories = (d['categories'] as List).map((c) => Category.fromJson(c)).toList());
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _link.dispose();
    _title.dispose();
    _desc.dispose();
    _search.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _find(String q) async {
    if (q.trim().length < 2) {
      setState(() => _results = []);
      return;
    }
    try {
      final d = await api.rpc('list_products', {'p_q': q.trim(), 'p_limit': 8});
      if (mounted) setState(() => _results = (d['products'] as List).map((p) => Product.fromJson(p)).toList());
    } catch (_) {}
  }

  Future<void> _save() async {
    final id = _youtubeId;
    if (id == null) return showSnack(context, 'Paste a valid YouTube link', error: true);
    setState(() => _saving = true);
    try {
      await api.rpc('admin_save_video', {
        'p_id': widget.video?.id,
        'p_youtube_id': id,
        'p_title': _title.text,
        'p_description': _desc.text,
        'p_category': _categoryId,
        'p_product_ids': _products.map((p) => p.id).toList(),
        'p_active': _active,
        'p_sort': widget.video?.sort ?? 0,
        'p_kind': _kind,
        'p_tags': _tags.text.split(',').map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList(),
      });
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _youtubeId;
    return Scaffold(
      appBar: _adminBar(widget.video == null ? 'Add video' : 'Edit video'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _link,
            decoration: const InputDecoration(labelText: 'YouTube link', hintText: 'https://youtu.be/…', prefixIcon: Icon(Icons.link)),
            onChanged: (_) => setState(() {}),
          ),
          if (id != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AspectRatio(aspectRatio: 16 / 9, child: NetImage('https://i.ytimg.com/vi/$id/hqdefault.jpg', radius: 16)),
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Title', hintText: 'e.g. 5 ways to reuse a coconut-shell bowl'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _desc,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Short description (optional)'),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String?>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              const DropdownMenuItem(value: null, child: Text('No category (Home & Ideas only)')),
              for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.name)),
            ],
            onChanged: (v) => setState(() => _categoryId = v),
          ),
          const SizedBox(height: 18),
          const Text('Type', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [for (final e in DiyVideo.kindLabels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {_kind},
            onSelectionChanged: (v) => setState(() => _kind = v.first),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _tags,
            decoration: const InputDecoration(
              labelText: 'Materials',
              hintText: 'bamboo, coconut',
              helperText: 'Comma-separated. Used by the DIY tab filters: bamboo, clay, coconut, cotton, wood, soap, neem, paper, beeswax, coir',
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 18),
          const Text('Products used in the video', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const Text(
            'Shown under the video as "Shop the materials", and the video appears on these product pages.',
            style: TextStyle(color: AppColors.muted, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in _products)
                InputChip(
                  avatar: CircleAvatar(backgroundImage: p.image == null ? null : NetworkImage(p.image!)),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(p.title, overflow: TextOverflow.ellipsis),
                  ),
                  onDeleted: () => setState(() => _products.removeWhere((x) => x.id == p.id)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _search,
            decoration: const InputDecoration(labelText: 'Search products to add', prefixIcon: Icon(Icons.search)),
            onChanged: _find,
          ),
          for (final p in _results.where((r) => !_products.any((x) => x.id == r.id)))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: NetImage(p.image, width: 44, height: 44, radius: 10),
              title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(formatPrice(p.price)),
              trailing: const Icon(Icons.add_circle_outline, color: AppColors.primary),
              onTap: () => setState(() {
                _products.add(p);
                _search.clear();
                _results = [];
              }),
            ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Live', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Hidden videos are kept but not shown to buyers'),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(widget.video == null ? 'Add video' : 'Save changes'),
          ),
        ],
      ),
    );
  }
}

/// Sends an offer email (message + optional coupon) to every buyer who has offer emails on.
/// Each buyer's email also gets their own taste picks; a coupon a buyer can't use is left out of their email.
class AdminOffersScreen extends StatefulWidget {
  const AdminOffersScreen({super.key});
  @override
  State<AdminOffersScreen> createState() => _AdminOffersScreenState();
}

class _AdminOffersScreenState extends State<AdminOffersScreen> {
  final _subject = TextEditingController();
  final _message = TextEditingController();
  String? _coupon;
  List<Map<String, dynamic>> _coupons = [];
  List<Map<String, dynamic>>? _campaigns;
  int _audience = 0;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await api.rpc('admin_offer_campaigns');
      if (!mounted) return;
      setState(() {
        _campaigns = (d['campaigns'] as List).cast<Map<String, dynamic>>();
        _coupons = (d['coupons'] as List).cast<Map<String, dynamic>>();
        _audience = (d['audience'] as num).toInt();
      });
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _send() async {
    if (_subject.text.trim().length < 3 || _message.text.trim().length < 3) {
      return showSnack(context, 'Write a subject and a short message', error: true);
    }
    final ok = await confirm(context, 'Send this offer?', message: 'It goes to $_audience opted-in buyers, each with their own picks.', ok: 'Send');
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    try {
      final d = await api.rpc('admin_send_offer', {'p_subject': _subject.text.trim(), 'p_message': _message.text.trim(), 'p_coupon': _coupon});
      if (!mounted) return;
      showSnack(context, 'Offer queued for ${d['campaign']['recipients']} buyers');
      _subject.clear();
      _message.clear();
      setState(() => _coupon = null);
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _adminBar('Send an offer'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Goes to $_audience buyers who have offer emails on.', style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 16),
          TextField(
            controller: _subject,
            maxLength: 120,
            decoration: const InputDecoration(labelText: 'Subject', hintText: 'Diwali: 15% off natural gifts'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _message,
            maxLength: 600,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(labelText: 'Message', alignLabelWithHint: true),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            initialValue: _coupon,
            decoration: const InputDecoration(labelText: 'Coupon (optional)'),
            items: [
              const DropdownMenuItem(value: null, child: Text('No coupon')),
              for (final c in _coupons) DropdownMenuItem(value: c['code'] as String, child: Text('${c['code']} · ${c['title']}')),
            ],
            onChanged: (v) => setState(() => _coupon = v),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _sending || _audience == 0 ? null : _send,
            icon: const Icon(Icons.send),
            label: Text(_sending ? 'Sending…' : 'Send offer'),
          ),
          const SizedBox(height: 28),
          const Text('Sent offers', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (_campaigns == null)
            const ListSkeleton(rows: 2)
          else if (_campaigns!.isEmpty)
            const Text('No offers sent yet.', style: TextStyle(color: AppColors.muted))
          else
            for (final c in _campaigns!)
              Card(
                child: ListTile(
                  title: Text(c['subject'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${c['coupon'] != null ? '${c['coupon']} · ' : ''}${c['recipients']} buyers · '
                    '${formatDate(DateTime.parse(c['createdAt'] as String).toLocal())}',
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
