import 'package:flutter/material.dart';

import '../../../../core/constants/api_constants.dart';
import '../../../../core/content/vod_cover.dart';
import '../../../widgets/bili_network_image.dart';

/// Third-party VOD cover with URL resolution, a forgiving Referer and a
/// two-step fallback (no-Referer retry, then a same-title official cover).
class VodCoverImage extends StatefulWidget {
  const VodCoverImage({
    super.key,
    required this.rawUrl,
    required this.cacheWidth,
    this.sourceBaseUrl,
    this.fallbackCoverUrl,
    this.borderRadius,
    this.fit = BoxFit.cover,
    this.preset = BiliImagePreset.videoCover,
    this.fallback,
  });

  final String? rawUrl;
  final String? sourceBaseUrl;
  final String? fallbackCoverUrl;

  /// Must be a positive logical pixel width; the provider multiplies by DPR.
  final int cacheWidth;
  final BorderRadius? borderRadius;
  final BoxFit fit;
  final BiliImagePreset preset;
  final Widget? fallback;

  @override
  State<VodCoverImage> createState() => _VodCoverImageState();
}

class _VodCoverImageState extends State<VodCoverImage> {
  bool _withoutReferer = false;
  bool _useFallback = false;
  bool _errorScheduled = false;

  @override
  void didUpdateWidget(covariant VodCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawUrl != widget.rawUrl ||
        oldWidget.sourceBaseUrl != widget.sourceBaseUrl ||
        oldWidget.fallbackCoverUrl != widget.fallbackCoverUrl) {
      _withoutReferer = false;
      _useFallback = false;
      _errorScheduled = false;
    }
  }

  void _onError() {
    if (_errorScheduled) return;
    _errorScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _errorScheduled = false;
      final origin = vodSourceOrigin(widget.sourceBaseUrl);
      if (!_withoutReferer && origin != null) {
        setState(() => _withoutReferer = true);
        return;
      }
      final fallback = widget.fallbackCoverUrl?.trim() ?? '';
      final resolved = resolveVodCoverUrl(widget.rawUrl, widget.sourceBaseUrl);
      if (!_useFallback && fallback.isNotEmpty && fallback != resolved) {
        setState(() => _useFallback = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = widget.fallbackCoverUrl?.trim() ?? '';
    final raw = resolveVodCoverUrl(widget.rawUrl, widget.sourceBaseUrl);
    final useFallback = _useFallback || raw.isEmpty;
    final resolved = useFallback ? fallback : raw;
    final origin = vodSourceOrigin(widget.sourceBaseUrl);
    final headers = resolved.isEmpty || useFallback
        ? null
        : <String, String>{
            'User-Agent': ApiConstants.userAgent,
            if (!_withoutReferer && origin != null) 'Referer': '$origin/',
          };
    return BiliNetworkImage(
      url: resolved,
      fit: widget.fit,
      preset: widget.preset,
      memCacheWidth: widget.cacheWidth.clamp(1, 2048),
      borderRadius: widget.borderRadius,
      headers: headers,
      cacheKey: useFallback || resolved.isEmpty
          ? null
          : '$resolved|${_withoutReferer ? 'noref' : 'ref'}',
      loadingPlaceholder: widget.fallback ?? _placeholder(cs),
      fallback: widget.fallback ?? _placeholder(cs),
      onError: _onError,
    );
  }

  Widget _placeholder(ColorScheme cs) => ColoredBox(
    color: cs.surfaceContainerHigh,
    child: Center(
      child: Icon(
        Icons.movie_outlined,
        size: 22,
        color: cs.onSurfaceVariant.withValues(alpha: 0.52),
      ),
    ),
  );
}
