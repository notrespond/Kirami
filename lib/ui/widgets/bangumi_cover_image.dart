import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/content/bangumi_image_helper.dart';
import '../../core/storage/image_cache.dart';
import '../../core/widgets/pili_loader.dart';
import '../../providers/app_settings_provider.dart';
import 'bili_network_image.dart';

/// Cover image for the Bangumi.tv metadata chain.
///
/// `lain.bgm.tv` covers are rewritten to the configured reverse proxy and a
/// lossless `/r/<width>/pic/cover/l/...` variant. Bilibili PGC covers (hdslb)
/// and third-party covers are passed through to [BiliNetworkImage] unchanged,
/// so the existing `@480w`/video-cover transforms keep working.
class BangumiCoverImage extends ConsumerStatefulWidget {
  const BangumiCoverImage({
    super.key,
    required this.url,
    this.width = 400,
    this.logicalWidth,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.fallback,
    this.fallbackText,
    this.loadingPlaceholder,
    this.preset = BiliImagePreset.bangumiPoster,
    this.imageBaseUrl,
  });

  final String url;

  /// Target physical width for `/r/<width>/` and the fixed decode width.
  final int width;
  final double? logicalWidth;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? fallback;
  final String? fallbackText;
  final Widget? loadingPlaceholder;
  final BiliImagePreset preset;

  /// Test/override hook; the production path reads the setting instead.
  final String? imageBaseUrl;

  @override
  ConsumerState<BangumiCoverImage> createState() => _BangumiCoverImageState();
}

class _BangumiCoverImageState extends ConsumerState<BangumiCoverImage> {
  bool _fallbackToOriginal = false;

  @override
  Widget build(BuildContext context) {
    final String imageBaseUrl;
    if (widget.imageBaseUrl != null) {
      imageBaseUrl = widget.imageBaseUrl!;
    } else {
      imageBaseUrl = ref.watch(
        appSettingsProvider.select((value) => value.animeBangumiImageBaseUrl),
      );
    }
    final raw = widget.url.trim();
    final shimmer =
        widget.loadingPlaceholder ??
        PiliShimmerBox(
          width: widget.logicalWidth,
          height: widget.height,
          borderRadius: (widget.borderRadius?.topLeft.x ?? 8.0)
              .clamp(0.0, 16.0)
              .toDouble(),
        );
    if (!BangumiImageHelper.isBangumiCover(raw, imageBaseUrl: imageBaseUrl)) {
      return BiliNetworkImage(
        url: raw,
        width: widget.logicalWidth,
        height: widget.height,
        fit: widget.fit,
        memCacheWidth: widget.width,
        borderRadius: widget.borderRadius,
        fallback: widget.fallback,
        fallbackText: widget.fallbackText,
        loadingPlaceholder: shimmer,
        preset: widget.preset,
      );
    }
    final primary = BangumiImageHelper.formatCoverUrl(
      raw,
      width: widget.width,
      imageBaseUrl: imageBaseUrl,
    );
    final original = BangumiImageHelper.formatCoverUrl(
      raw,
      width: 0,
      imageBaseUrl: imageBaseUrl,
      stripResize: true,
    );
    final target = _fallbackToOriginal && original != primary
        ? original
        : primary;
    return BiliNetworkImage(
      url: target,
      width: widget.logicalWidth,
      height: widget.height,
      fit: widget.fit,
      memCacheWidth: widget.width,
      decodeWidth: widget.width,
      cacheManager: bangumiCoverCacheManager,
      fadeInDuration: const Duration(milliseconds: 100),
      fadeOutDuration: Duration.zero,
      borderRadius: widget.borderRadius,
      fallback: widget.fallback,
      fallbackText: widget.fallbackText,
      loadingPlaceholder: shimmer,
      preset: BiliImagePreset.bangumiPoster,
      onError: () {
        if (_fallbackToOriginal || original == primary) return;
        // One silent retry with `/r/<width>/` removed. Schedule the rebuild
        // after the error frame instead of mutating state during build.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _fallbackToOriginal) return;
          setState(() => _fallbackToOriginal = true);
        });
      },
    );
  }
}
