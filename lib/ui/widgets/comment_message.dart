import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/content/bili_emote_parser.dart';
import '../../core/content/comment_image_saver.dart';
import '../../core/webview/in_app_link_policy.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_text_context_menu.dart';
import '../../core/widgets/pili_toast.dart';
import '../../../models/comment_item.dart';
import '../pages/messages/widgets/message_link_opener.dart';
import 'bili_network_image.dart';
import 'external_link_popconfirm.dart';

class CommentMessage extends StatefulWidget {
  const CommentMessage({
    super.key,
    required this.message,
    required this.emotes,
    this.biliJumpUrls = const [],
    this.style,
    this.onSeek,
    this.onOpenLink,
    this.maxLinesBeforeFold = 4,
    this.highlightReplyMention = false,
  });

  final String message;
  final List<CommentEmote> emotes;
  final List<BiliJumpUrlItem> biliJumpUrls;
  final TextStyle? style;
  final ValueChanged<Duration>? onSeek;
  final ValueChanged<String>? onOpenLink;
  final int maxLinesBeforeFold;
  final bool highlightReplyMention;

  @override
  State<CommentMessage> createState() => _CommentMessageState();
}

class _CommentMessageState extends State<CommentMessage> {
  // Memoize the rich TextSpan so parent rebuilds (such as CommentTile hover exit
  // when moving to the context menu, or player position ticks) preserve
  // SelectableText.rich's internal TextEditingController and active selection.
  TextSpan? _cachedRichSpan;
  bool _hasWidgetSpan = false;
  final List<TapGestureRecognizer> _linkRecognizers = [];
  ExternalLinkPopconfirmSession? _linkPopconfirm;
  Color? _lastPrimaryColor;
  bool _expanded = false;
  bool _toggleHovered = false;

  void _disposeLinkRecognizers() {
    for (final recognizer in _linkRecognizers) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
  }

  @override
  void dispose() {
    _linkPopconfirm?.dismiss();
    _linkPopconfirm = null;
    _disposeLinkRecognizers();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final primary = Theme.of(context).colorScheme.primary;
    if (_lastPrimaryColor != primary) {
      _lastPrimaryColor = primary;
      _syncRichSpan(primary);
    }
  }

  @override
  void didUpdateWidget(covariant CommentMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message != oldWidget.message ||
        (widget.onSeek != null) != (oldWidget.onSeek != null) ||
        (widget.onOpenLink != null) != (oldWidget.onOpenLink != null) ||
        widget.highlightReplyMention != oldWidget.highlightReplyMention ||
        widget.style?.fontSize != oldWidget.style?.fontSize ||
        !_sameEmotes(widget.emotes, oldWidget.emotes) ||
        !_sameJumpUrls(widget.biliJumpUrls, oldWidget.biliJumpUrls)) {
      if (widget.message != oldWidget.message) {
        _expanded = false;
      }
      _syncRichSpan(_lastPrimaryColor ?? Theme.of(context).colorScheme.primary);
    }
  }

  void _handleOpenLink(String url, Offset? anchorPosition) {
    final override = widget.onOpenLink;
    if (override != null) {
      override(url);
      return;
    }
    if (!mounted) return;
    final parsed = Uri.tryParse(url);
    if (parsed != null &&
        isSupportedBuiltInWebUri(normalizeBuiltInWebUri(parsed))) {
      unawaited(openMessageLink(context, url));
      return;
    }
    _linkPopconfirm = showExternalLinkPopconfirm(
      context,
      rawUrl: url,
      anchorPosition: anchorPosition,
    );
  }

  void _syncRichSpan(Color primaryColor) {
    _disposeLinkRecognizers();
    if (widget.message.isEmpty ||
        (widget.emotes.isEmpty &&
            widget.biliJumpUrls.isEmpty &&
            widget.onSeek == null &&
            !widget.highlightReplyMention &&
            !BiliEmoteParser.hasLink(widget.message))) {
      _cachedRichSpan = null;
      _hasWidgetSpan = false;
      return;
    }
    final theme = Theme.of(context);
    _cachedRichSpan = BiliEmoteParser.buildRichSpan(
      message: widget.message,
      emotes: widget.emotes,
      jumpUrls: widget.biliJumpUrls,
      primaryColor: primaryColor,
      onSeek: widget.onSeek,
      onTapLink: _handleOpenLink,
      recognizers: _linkRecognizers,
      highlightReplyMention: widget.highlightReplyMention,
      fontSize:
          widget.style?.fontSize ?? theme.textTheme.bodyMedium?.fontSize ?? 14,
    );
    _hasWidgetSpan = _containsWidgetSpan(_cachedRichSpan);
  }

  static bool _sameJumpUrls(
    List<BiliJumpUrlItem> a,
    List<BiliJumpUrlItem> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _containsWidgetSpan(InlineSpan? span) {
    if (span is WidgetSpan) return true;
    if (span is TextSpan && span.children != null) {
      for (final child in span.children!) {
        if (_containsWidgetSpan(child)) return true;
      }
    }
    return false;
  }

  static bool _sameEmotes(List<CommentEmote> a, List<CommentEmote> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final left = a[i];
      final right = b[i];
      if (left.key != right.key ||
          left.url != right.url ||
          left.width != right.width ||
          left.height != right.height) {
        return false;
      }
    }
    return true;
  }

  static const _heightBehavior = TextHeightBehavior(
    applyHeightToFirstAscent: true,
    applyHeightToLastDescent: true,
    leadingDistribution: TextLeadingDistribution.even,
  );

  bool _exceedsMaxLines(
    BuildContext context, {
    required TextStyle effectiveStyle,
    required StrutStyle strutStyle,
    required double maxWidth,
  }) {
    if (widget.maxLinesBeforeFold <= 0 || maxWidth <= 0) return false;
    final fontSize = effectiveStyle.fontSize ?? 14.0;
    final baseSpan =
        _cachedRichSpan ?? TextSpan(text: widget.message, style: effectiveStyle);
    final measureSpan = TextSpan(
      style: effectiveStyle,
      children: baseSpan.children ?? [TextSpan(text: baseSpan.text)],
    );
    final painter = TextPainter(
      text: measureSpan,
      maxLines: widget.maxLinesBeforeFold,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      textHeightBehavior: _heightBehavior,
      strutStyle: strutStyle,
    );
    if (_cachedRichSpan != null) {
      painter.setPlaceholderDimensions(
        BiliEmoteParser.measurePlaceholders(
          _cachedRichSpan!,
          fontSize: fontSize,
        ),
      );
    }
    painter.layout(maxWidth: maxWidth);
    final didExceed = painter.didExceedMaxLines;
    painter.dispose();
    return didExceed;
  }

  Widget _buildSelectableText({
    required TextStyle? effective,
    required StrutStyle strutStyle,
    required bool collapsed,
  }) {
    final richSpan = _cachedRichSpan;
    final maxLines = collapsed ? widget.maxLinesBeforeFold : null;
    final overflow = collapsed ? TextOverflow.ellipsis : TextOverflow.visible;
    return SelectionArea(
      contextMenuBuilder: buildPiliSelectableContextMenu,
      child: richSpan == null
          ? Text(
              widget.message,
              style: effective,
              strutStyle: strutStyle,
              textHeightBehavior: _heightBehavior,
              maxLines: maxLines,
              overflow: overflow,
            )
          : Text.rich(
              richSpan,
              style: effective,
              strutStyle: strutStyle,
              textHeightBehavior: _heightBehavior,
              maxLines: maxLines,
              overflow: overflow,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseStyle = widget.style ?? Theme.of(context).textTheme.bodyMedium;
    final effective = baseStyle?.copyWith(
      leadingDistribution: TextLeadingDistribution.even,
    );
    if (widget.message.isEmpty) {
      return Text(widget.message, style: effective);
    }
    final mergedStyle = DefaultTextStyle.of(context).style.merge(effective);
    final strutStyle = StrutStyle(
      fontFamily: mergedStyle.fontFamily,
      fontFamilyFallback: mergedStyle.fontFamilyFallback,
      fontSize: mergedStyle.fontSize,
      height: mergedStyle.height,
      leadingDistribution: TextLeadingDistribution.even,
      forceStrutHeight: !_hasWidgetSpan,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final overflow =
            constraints.maxWidth.isFinite &&
            _exceedsMaxLines(
              context,
              effectiveStyle: mergedStyle,
              strutStyle: strutStyle,
              maxWidth: constraints.maxWidth,
            );
        if (!overflow) {
          return _buildSelectableText(
            effective: effective,
            strutStyle: strutStyle,
            collapsed: false,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSelectableText(
              effective: effective,
              strutStyle: strutStyle,
              collapsed: !_expanded,
            ),
            const SizedBox(height: 3),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) {
                if (!_toggleHovered) setState(() => _toggleHovered = true);
              },
              onExit: (_) {
                if (_toggleHovered) setState(() => _toggleHovered = false);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    _expanded ? '收起' : '展开更多',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _toggleHovered ? cs.primary : cs.onSurfaceVariant,
                      decoration: _toggleHovered
                          ? TextDecoration.underline
                          : TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> showCommentImage(BuildContext context, String url) async {
  if (url.isEmpty) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _CommentImageLightbox(url: url),
  );
}

class _CommentImageLightbox extends StatefulWidget {
  const _CommentImageLightbox({required this.url});

  final String url;

  @override
  State<_CommentImageLightbox> createState() => _CommentImageLightboxState();
}

class _CommentImageLightboxState extends State<_CommentImageLightbox> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final saved = await saveCommentImage(widget.url);
      if (!mounted) return;
      if (saved != null) {
        PiliToast.show(context, '图片已保存');
      }
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        '保存图片失败：$error',
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 700),
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 4,
                child: BiliNetworkImage(
                  url: widget.url,
                  memCacheWidth: 1600,
                  preset: BiliImagePreset.original,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    key: const Key('comment-image-save-btn'),
                    tooltip: '保存图片',
                    onPressed: _saving ? null : () => unawaited(_save()),
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: PiliLoader.micro(),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const Key('comment-image-close-btn'),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String commentTime(DateTime time) {
  final difference = DateTime.now().difference(time);
  if (difference.inMinutes < 1) return '刚刚';
  if (difference.inHours < 1) return '${difference.inMinutes} 分钟前';
  if (difference.inDays < 1) return '${difference.inHours} 小时前';
  if (difference.inDays < 30) return '${difference.inDays} 天前';
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}
