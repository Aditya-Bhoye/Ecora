import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';
import 'motion.dart';
import 'product_widgets.dart';
import 'promo.dart';

/// Materials the feed can be filtered by: (video tag, label). Each has videos and products in the catalogue.
const ideaMaterials = [
  ('bamboo', 'Bamboo'),
  ('clay', 'Clay'),
  ('coconut', 'Coconut'),
  ('cotton', 'Cotton'),
  ('wood', 'Wood'),
  ('soap', 'Soap'),
  ('neem', 'Neem'),
  ('paper', 'Paper'),
  ('beeswax', 'Beeswax'),
  ('coir', 'Coir'),
];

/// The first filter material a product is made of (from its materials or title), for "More ideas" links.
String? ideaMaterialFor(Product p) {
  final text = '${p.eco.materials} ${p.title}'.toLowerCase();
  for (final (tag, _) in ideaMaterials) {
    if (text.contains(tag)) return tag;
  }
  return null;
}

/// Active DIY videos; an empty list when they cannot be loaded (the sections then simply hide).
Future<List<DiyVideo>> fetchVideos({String? category, String? productId, String? tag, String? kind, int limit = 30}) async {
  try {
    final d = await api.rpc('list_videos', {'p_category': category, 'p_product': productId, 'p_limit': limit, 'p_tag': tag, 'p_kind': kind});
    return (d['videos'] as List).map((v) => DiyVideo.fromJson(v)).toList();
  } catch (_) {
    return [];
  }
}

/// "Make it · Bamboo, Coconut": the video's type and materials (or its category when it has no tags).
String videoMeta(DiyVideo v) {
  final what = v.tags.isNotEmpty ? v.tags.take(2).map((t) => t[0].toUpperCase() + t.substring(1)).join(', ') : v.category?.name;
  return [v.kindLabel, ?what].join(' · ');
}

/// Opens the in-app player for [video].
void openVideo(BuildContext context, DiyVideo video) => context.push('/video', extra: video);

/// Thumbnail with a play button, the title and (optionally) its category.
class VideoCard extends StatelessWidget {
  final DiyVideo video;
  final double? width;
  const VideoCard(this.video, {super.key, this.width});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: () => openVideo(context, video),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NetImage(video.thumbnail, radius: 18),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x66000000)]),
                    ),
                  ),
                  Center(
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), shape: BoxShape.circle),
                      child: const Icon(Icons.play_arrow_rounded, size: 30, color: AppColors.ink),
                    ),
                  ),
                  if (video.products.isNotEmpty)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          'Shop ${video.products.length} ${video.products.length == 1 ? 'item' : 'items'}',
                          style: const TextStyle(color: AppColors.lime, fontSize: 10, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              video.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                videoMeta(video),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal row of video cards.
class VideoRail extends StatelessWidget {
  final List<DiyVideo> videos;
  final EdgeInsets padding;
  const VideoRail({super.key, required this.videos, this.padding = const EdgeInsets.symmetric(horizontal: 16)});

  static const cardWidth = 250.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    // 16:9 thumbnail + two title lines + category
    height: cardWidth * 9 / 16 + 66,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: padding,
      itemCount: videos.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (_, i) => LaunchIn(
        index: i,
        child: VideoCard(videos[i], width: cardWidth),
      ),
    ),
  );
}

/// Plays a video inside the app, with its description and the products it uses underneath.
class VideoPlayerScreen extends StatefulWidget {
  final DiyVideo video;
  const VideoPlayerScreen({super.key, required this.video});

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final YoutubePlayerController _controller = YoutubePlayerController.fromVideoId(
    videoId: widget.video.youtubeId,
    autoPlay: true,
    params: const YoutubePlayerParams(showFullscreenButton: true, strictRelatedVideos: true),
  );

  @override
  void dispose() {
    _controller.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.video;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('DIY & ideas'),
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: () => shareText('${v.title}\n${v.watchUrl}\n\nFound on Ecora 🌱', subject: v.title),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          YoutubePlayer(controller: _controller),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    videoMeta(v),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
                  ),
                ),
                Text(
                  v.title,
                  style: const TextStyle(fontSize: 20, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
                ),
                if (v.description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(v.description, style: const TextStyle(height: 1.5, color: Color(0xFF4A574A))),
                ],
              ],
            ),
          ),
          if (v.products.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 24, 16, 4),
              child: Text(
                'Shop the materials',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('Everything used in this video, from Ecora', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
            ),
            SizedBox(
              height: RailProductCard.height,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: v.products.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => LaunchIn(index: i, child: RailProductCard(v.products[i])),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
