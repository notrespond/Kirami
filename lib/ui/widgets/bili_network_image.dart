import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../core/constants/api_constants.dart';
import '../../core/storage/image_cache.dart';
import '../../utils/memory_probe.dart';

enum BiliImagePreset { avatar, videoCover, bangumiPoster, original }

const _avatarSuffix = '@160w_160h_1c.webp';
const _videoCoverSuffix = '@672w_378h_1c.webp';
const _posterSuffix = '@480w_640h_1c.webp';
const _posterHdSuffix = '@600w_800h_1c.webp';

/// Normalizes Bilibili image URLs and appends a CDN resize/crop suffix.
///
/// URLs that already carry an `@` transform or point at a GIF are returned
/// untouched so animated images are not flattened into a static WebP. Only
/// Bilibili image hosts receive the transform suffix.
String biliImageUrl(
  String value, {
  BiliImagePreset preset = BiliImagePreset.videoCover,
  double devicePixelRatio = 1,
}) {
  var url = value.trim();
  if (url.startsWith('//')) {
    url = 'https:$url';
  } else if (url.startsWith('http://')) {
    // Bangumi 图片反代走 IP+HTTP；不要把它升级成 HTTPS（IP 证书不匹配）。
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (host.endsWith('.hdslb.com') ||
        host.endsWith('.biliimg.com') ||
        host.endsWith('.bilibili.com')) {
      url = 'https://${url.substring(7)}';
    }
  }
  if (url.isEmpty) return '';
  if (preset == BiliImagePreset.original) return url;
  final lower = url.toLowerCase();
  if (url.contains('@') || lower.contains('.gif')) return url;
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  if (!host.endsWith('.hdslb.com') && !host.endsWith('.biliimg.com')) {
    return url;
  }
  final suffix = switch (preset) {
    BiliImagePreset.avatar => _avatarSuffix,
    BiliImagePreset.videoCover => _videoCoverSuffix,
    BiliImagePreset.bangumiPoster =>
      devicePixelRatio >= 1.5 ? _posterHdSuffix : _posterSuffix,
    BiliImagePreset.original => '',
  };
  final queryIndex = url.indexOf('?');
  final base = queryIndex < 0 ? url : url.substring(0, queryIndex);
  final query = queryIndex < 0 ? '' : url.substring(queryIndex);
  return '$base$suffix$query';
}

class BiliNetworkImage extends StatelessWidget {
  const BiliNetworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.memCacheWidth,
    this.minDecodeWidth = 0,
    this.borderRadius,
    this.fallback,
    this.fallbackText,
    this.loadingPlaceholder,
    this.preset = BiliImagePreset.videoCover,
    this.cacheManager,
    this.decodeWidth,
    this.fadeInDuration = const Duration(milliseconds: 120),
    this.fadeOutDuration = const Duration(milliseconds: 120),
    this.onError,
    this.headers,
    this.cacheKey,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final AlignmentGeometry alignment;

  /// Logical decode width. When omitted, derives from a finite positive [width]
  /// (clamped to 32..480) or falls back to 360. The actual decode size is
  /// multiplied by the device pixel ratio so Windows display scaling stays sharp.
  final int? memCacheWidth;

  /// Lower bound for the decoded width, applied after the DPR multiplier.
  final int minDecodeWidth;
  final BorderRadius? borderRadius;

  /// Shown only for an empty URL or a decode/network failure.
  final Widget? fallback;

  /// Optional first character used as an avatar fallback.
  final String? fallbackText;

  /// Optional custom placeholder while the first frame is downloading.
  final Widget? loadingPlaceholder;
  final BiliImagePreset preset;

  /// Optional dedicated cache manager (Bangumi covers use their own 2500-entry
  /// store). Defaults to the shared Bilibili image cache.
  final CacheManager? cacheManager;

  /// Fixed decode width in physical pixels. When set, [memCacheWidth] and the
  /// device pixel ratio are ignored; `/r/400/` Bangumi covers are already
  /// exactly 400 px wide.
  final int? decodeWidth;

  final Duration fadeInDuration;

  /// Keep the historical fade-out by default; pass [Duration.zero] for an
  /// instant placeholder-to-image swap.
  final Duration fadeOutDuration;

  /// Called when the image provider reports an error. Bangumi covers use this
  /// to retry once with the original (non-`/r/`) URL.
  final VoidCallback? onError;

  /// Optional request headers (for example a third-party image Referer).
  /// When null, the Bilibili/CDN defaults are used.
  final Map<String, String>? headers;

  /// Optional disk/memory cache key. Useful when a retry uses different
  /// request headers but the same URL.
  final String? cacheKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder =
        loadingPlaceholder ?? ColoredBox(color: cs.surfaceContainerHigh);
    final errorFallback =
        fallback ?? _initialFallback(context, cs) ?? _defaultFallback(cs);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final normalized = biliImageUrl(url, preset: preset, devicePixelRatio: dpr);
    if (normalized.isEmpty) return _clipIfNeeded(errorFallback);
    // Decode at the display resolution instead of letting the cache manager
    // re-encode a PNG copy on disk (the old `maxWidth` path), which was the
    // main reason Bangumi covers felt slow on Windows.
    final effectiveMemCacheWidth =
        memCacheWidth ??
        ((width != null && width!.isFinite && width! > 0)
            ? width!.ceil().clamp(32, 480)
            : 360);
    final decodeWidth =
        this.decodeWidth ??
        math.max(minDecodeWidth, (effectiveMemCacheWidth * dpr).round());
    final lower = normalized.toLowerCase();
    final provider = CachedNetworkImageProvider(
      normalized,
      headers: headers ?? _headersFor(normalized),
      cacheKey: cacheKey,
      cacheManager: cacheManager ?? biliImageCacheManager,
    );
    final image = Image(
      // ResizeImage keeps resize at decode time; the cache manager no longer
      // writes a re-encoded PNG copy to disk.
      image: lower.contains('.gif')
          ? provider
          : ResizeImage(provider, width: decodeWidth),
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
      isAntiAlias: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        final visible = frame != null;
        return Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: [
            if (!visible) placeholder,
            AnimatedOpacity(
              opacity: visible ? 1 : 0,
              // Keep AnimatedOpacity mounted during decode so opacity: 0 -> 1
              // interpolates cleanly over the placeholder with zero blank flash.
              duration: fadeInDuration,
              curve: Curves.easeOutCubic,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (context, error, stack) {
        onError?.call();
        if (kDebugMode || MemoryProbe.enabled) {
          debugPrint('[image] 加载失败：$normalized（$error）');
        }
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          builder: (context, value, child) =>
              Opacity(opacity: value.clamp(0.0, 1.0), child: child),
          child: errorFallback,
        );
      },
    );
    return _clipIfNeeded(image);
  }

  /// Bilibili CDNs require a Bilibili referer; Bangumi (including its reverse
  /// proxy) and third-party cover hosts must never receive it.
  static Map<String, String> _headersFor(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final isBili =
        host == 'bilibili.com' ||
        host.endsWith('.bilibili.com') ||
        host.endsWith('.hdslb.com') ||
        host.endsWith('.biliimg.com');
    if (isBili) return ApiConstants.imageHeaders;
    return const {'User-Agent': ApiConstants.userAgent};
  }

  static final LinkedHashSet<String> _prefetchedUrls = LinkedHashSet();

  static Future<void> _prefetchSingleCover(String url) async {
    try {
      final cached = await biliImageCacheManager.getFileFromCache(url);
      if (cached != null) return;
      await biliImageCacheManager.downloadFile(
        url,
        authHeaders: _headersFor(url),
      );
    } catch (_) {
      // Prefetch is best-effort; visible widgets still surface load errors.
    }
  }

  /// Pre-downloads upcoming cover images into [biliImageCacheManager] when
  /// running against a configured cache root so scrolling feels instant.
  static void prefetchCovers(
    Iterable<String> rawUrls, {
    double devicePixelRatio = 1,
    int maxCount = 12,
  }) {
    if (!isBiliImageCacheConfigured || maxCount <= 0) return;
    final candidates = <String>[];
    for (final raw in rawUrls) {
      if (candidates.length >= maxCount) break;
      final normalized = biliImageUrl(
        raw,
        preset: BiliImagePreset.videoCover,
        devicePixelRatio: devicePixelRatio,
      );
      if (normalized.isEmpty || _prefetchedUrls.contains(normalized)) continue;
      _prefetchedUrls.add(normalized);
      if (_prefetchedUrls.length > 400) {
        _prefetchedUrls.remove(_prefetchedUrls.first);
      }
      candidates.add(normalized);
    }
    if (candidates.isEmpty) return;
    for (final url in candidates) {
      unawaited(_prefetchSingleCover(url));
    }
  }

  Widget _clipIfNeeded(Widget child) {
    if (borderRadius == null) return child;
    return ClipRRect(borderRadius: borderRadius!, child: child);
  }

  Widget? _initialFallback(BuildContext context, ColorScheme cs) {
    final label = fallbackText?.trim().characters.firstOrNull;
    if (label == null || label.isEmpty) return null;
    return Container(
      width: width,
      height: height,
      color: cs.surfaceContainerHigh,
      alignment: Alignment.center,
      child: Text(
        label,
        style: TextStyle(
          color: cs.onSurfaceVariant,
          fontSize: ((width ?? 32) * 0.38).clamp(11, 28),
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _defaultFallback(ColorScheme cs) => Container(
    width: width,
    height: height,
    color: cs.surfaceContainerHigh,
    alignment: Alignment.center,
    child: Icon(
      Icons.image_outlined,
      size: ((width ?? 36) * 0.42).clamp(14, 26),
      color: cs.onSurfaceVariant.withValues(alpha: 0.55),
    ),
  );
}
