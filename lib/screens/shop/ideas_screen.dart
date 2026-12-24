import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../state/personalization_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_widgets.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/videos.dart';

/// One entry in the mixed feed.
sealed class _Item {}

class _VideoItem extends _Item {
  final DiyVideo video;
  final bool big;
  _VideoItem(this.video, {this.big = false});
}

class _ProductsItem extends _Item {
  final List<Product> products;
  _ProductsItem(this.products);
}

/// The DIY tab: make-it-yourself, reuse and care videos mixed with Ecora products of the same material,
/// filterable by material and by type.
class IdeasScreen extends StatefulWidget {
  final String? tag;
  const IdeasScreen({super.key, this.tag});
  @override
  State<IdeasScreen> createState() => _IdeasScreenState();
}

class _IdeasScreenState extends State<IdeasScreen> {
  late String? _tag = ideaMaterials.any((m) => m.$1 == widget.tag) ? widget.tag : null;
  String? _kind;
  List<DiyVideo>? _videos;
  List<Product> _products = [];
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(IdeasScreen old) {
    super.didUpdateWidget(old);
    // Opened again from a product page with a different material
    if (widget.tag != old.tag && widget.tag != null && widget.tag != _tag) _set(tag: widget.tag, kind: _kind);
  }

  Future<void> _load() async {
    final request = ++_request;
    final results = await Future.wait([fetchVideos(tag: _tag, kind: _kind, limit: 60), _fetchProducts()]);
    // A newer filter was picked while this was loading
    if (!mounted || request != _request) return;
    setState(() {
      _videos = results[0] as List<DiyVideo>;
      _products = results[1] as List<Product>;
    });
  }

  Future<List<Product>> _fetchProducts() async {
    try {
      final d = await api.rpc('list_products', {'p_q': _tag, 'p_sort': _tag == null ? 'rating' : 'newest', 'p_limit': 24});
      return (d['products'] as List).map((p) => Product.fromJson(p)).where((p) => p.stock > 0).toList();
    } catch (_) {
      return [];
    }
  }

  void _set({required String? tag, required String? kind}) {
    if (tag == _tag && kind == _kind) return;
    setState(() {
      _tag = tag;
      _kind = kind;
      _videos = null;
    });
    _load();
  }

  /// Video, video, two products, video, video, two products… so browsing ideas keeps passing things to buy.
  List<_Item> _mix(List<DiyVideo> videos, List<Product> products) {
    final items = <_Item>[];
    var p = 0;
    for (var i = 0; i < videos.length; i++) {
      items.add(_VideoItem(videos[i], big: i == 0));
      if (i.isOdd && p + 1 < products.length) {
        items.add(_ProductsItem(products.sublist(p, p + 2)));
        p += 2;
      }
    }
    // Products left over once the videos run out
    while (p + 1 < products.length) {
      items.add(_ProductsItem(products.sublist(p, p + 2)));
      p += 2;
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final videos = _videos;
    final label = ideaMaterials.where((m) => m.$1 == _tag).firstOrNull?.$2;
    final items = videos == null ? const <_Item>[] : _mix(videos, context.taste.rank(_products));
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: AppColors.primary,
        edgeOffset: top,
        onRefresh: _load,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, top + 12, 20, 2),
                child: const Row(
                  children: [
                    HomeBackButton(),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'DIY & ideas',
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Text('Make it yourself, give things a second life, and shop the materials.', style: TextStyle(color: AppColors.muted, height: 1.4)),
              ),
            ),
            SliverToBoxAdapter(
              child: FilterChips<String?>(
                options: [(null, 'All'), for (final e in DiyVideo.kindLabels.entries) (e.key, e.value)],
                selected: _kind,
                onSelected: (k) => _set(tag: _tag, kind: k),
              ),
            ),
            SliverToBoxAdapter(child: _materials()),
            if (videos == null)
              const SliverToBoxAdapter(child: ListSkeleton(rows: 3))
            else if (videos.isEmpty && _products.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.play_circle_outline_rounded,
                  title: 'Nothing here yet',
                  message: 'Try another material or type.',
                  actionLabel: 'Show everything',
                  onAction: () => _set(tag: null, kind: null),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, navClearance + 70),
                sliver: SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 22),
                      child: LaunchIn(
                        index: i % 4,
                        child: switch (item) {
                          _VideoItem(:final video, :final big) => big ? VideoCard(video) : _VideoRow(video),
                          _ProductsItem(:final products) => _ProductPair(products, label: label),
                        },
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Material filter: plain pills, the selected one filled.
  Widget _materials() => SizedBox(
    height: 46,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      children: [
        for (final (tag, label) in [(null, 'All materials'), ...ideaMaterials])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _Pill(
              label: label,
              selected: tag == _tag,
              onTap: () => _set(tag: tag, kind: _kind),
            ),
          ),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Pill({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? AppColors.primaryDark : Colors.white,
    shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.primaryDark : AppColors.border)),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.ink),
        ),
      ),
    ),
  );
}

/// Compact video entry: thumbnail on the left, title and type on the right.
class _VideoRow extends StatelessWidget {
  final DiyVideo video;
  const _VideoRow(this.video);

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => openVideo(context, video),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 150,
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NetImage(video.thumbnail, radius: 14),
                Center(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, size: 22, color: AppColors.ink),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                video.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
              const SizedBox(height: 3),
              Text(videoMeta(video), style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
              if (video.products.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    'Shop ${video.products.length} ${video.products.length == 1 ? 'item' : 'items'} →',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primaryDark),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Two products side by side between the videos.
class _ProductPair extends StatelessWidget {
  final List<Product> products;
  final String? label;
  const _ProductPair(this.products, {this.label});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label == null ? 'Shop on Ecora' : 'Shop ${label!.toLowerCase()} on Ecora',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.muted, letterSpacing: 0.3),
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth - 12) / 2;
          return SizedBox(
            height: ProductCard.heightFor(w),
            child: Row(
              children: [
                RankSwap(
                  index: 0,
                  child: ProductCard(products[0], key: ValueKey(products[0].id), width: w),
                ),
                const SizedBox(width: 12),
                RankSwap(
                  index: 1,
                  child: ProductCard(products[1], key: ValueKey(products[1].id), width: w),
                ),
              ],
            ),
          );
        },
      ),
    ],
  );
}
