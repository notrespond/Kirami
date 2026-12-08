import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/comment/comment_cloud_link_parser.dart';
import '../../core/webview/in_app_link_policy.dart';
import '../../core/widgets/pili_toast.dart';
import '../../providers/app_settings_provider.dart';

typedef CloudLinkCopyCallback = Future<void> Function(String text);
typedef CloudLinkOpenCallback = Future<void> Function(Uri uri);

/// Watches [appSettingsProvider] (`commentCloudLinkEnabled`), memoizes parsed
/// cloud-drive links for [text] and [jumpUrls], and renders
/// [CommentCloudLinkCards] when recognized links are present.
class AutoCloudLinkCards extends ConsumerStatefulWidget {
  const AutoCloudLinkCards({
    super.key,
    required this.text,
    this.jumpUrls = const [],
    this.compact = false,
    this.padding = EdgeInsets.zero,
    this.onCopy,
    this.onOpen,
  });

  final String text;
  final List<String> jumpUrls;
  final bool compact;
  final EdgeInsetsGeometry padding;
  final CloudLinkCopyCallback? onCopy;
  final CloudLinkOpenCallback? onOpen;

  @override
  ConsumerState<AutoCloudLinkCards> createState() => _AutoCloudLinkCardsState();
}

class _AutoCloudLinkCardsState extends ConsumerState<AutoCloudLinkCards> {
  String? _cachedText;
  List<String> _cachedJumpUrls = const [];
  List<CommentCloudLink> _cachedLinks = const [];

  List<CommentCloudLink> _resolveLinks() {
    if (_cachedText != widget.text ||
        !_sameStringList(_cachedJumpUrls, widget.jumpUrls)) {
      _cachedText = widget.text;
      _cachedJumpUrls = widget.jumpUrls;
      _cachedLinks = CommentCloudLinkParser.parse(
        widget.text,
        jumpUrls: widget.jumpUrls,
      );
    }
    return _cachedLinks;
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(
      appSettingsProvider.select((s) => s.commentCloudLinkEnabled),
    );
    if (!enabled) return const SizedBox.shrink();
    final links = _resolveLinks();
    if (links.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: widget.padding,
      child: CommentCloudLinkCards(
        links: links,
        compact: widget.compact,
        onCopy: widget.onCopy,
        onOpen: widget.onOpen,
      ),
    );
  }
}

/// Displays recognized cloud-drive share links and extraction codes below a
/// comment message with one-click copy and browser launch.
class CommentCloudLinkCards extends StatelessWidget {
  const CommentCloudLinkCards({
    super.key,
    required this.links,
    this.compact = false,
    this.onCopy,
    this.onOpen,
  });

  final List<CommentCloudLink> links;
  final bool compact;
  final CloudLinkCopyCallback? onCopy;
  final CloudLinkOpenCallback? onOpen;

  Future<void> _copy(BuildContext context, String text, String notice) async {
    final copyFn =
        onCopy ?? (value) => Clipboard.setData(ClipboardData(text: value));
    await copyFn(text);
    if (!context.mounted) return;
    PiliToast.show(context, notice, icon: Icons.check_rounded);
  }

  Future<void> _open(BuildContext context, CommentCloudLink link) async {
    final code = link.code;
    if (code != null && code.isNotEmpty) {
      final copyFn =
          onCopy ?? (value) => Clipboard.setData(ClipboardData(text: value));
      await copyFn(code);
      if (context.mounted) {
        PiliToast.show(
          context,
          '已复制提取码 $code，正在打开链接',
          icon: Icons.open_in_new_rounded,
        );
      }
    }
    final openFn = onOpen ?? launchExternalBrowserUri;
    await openFn(link.uri);
  }

  @override
  Widget build(BuildContext context) {
    if (links.isEmpty) return const SizedBox.shrink();
    return Wrap(
      key: const Key('comment-cloud-link-list'),
      spacing: compact ? 6 : 8,
      runSpacing: compact ? 5 : 6,
      children: [
        for (final link in links)
          _CommentCloudLinkCard(
            link: link,
            compact: compact,
            onCopyLink: () =>
                unawaited(_copy(context, link.uri.toString(), '已复制网盘链接')),
            onCopyCode: link.code == null
                ? null
                : () => unawaited(
                    _copy(
                      context,
                      link.code!,
                      '已复制提取码 ${link.code}',
                    ),
                  ),
            onOpen: () => unawaited(_open(context, link)),
          ),
      ],
    );
  }
}

class _CommentCloudLinkCard extends StatelessWidget {
  const _CommentCloudLinkCard({
    required this.link,
    required this.compact,
    required this.onCopyLink,
    required this.onOpen,
    this.onCopyCode,
  });

  final CommentCloudLink link;
  final bool compact;
  final VoidCallback onCopyLink;
  final VoidCallback onOpen;
  final VoidCallback? onCopyCode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasCode = link.code != null && link.code!.isNotEmpty;
    final dividerColor = cs.outlineVariant.withValues(alpha: 0.35);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.46),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.24)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 8,
          vertical: compact ? 2 : 3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: link.uri.toString(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_outlined,
                    size: 12,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    link.provider.label,
                    style: TextStyle(
                      fontSize: compact ? 11 : 11.5,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.88),
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
            if (hasCode) ...[
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                width: 1,
                height: 11,
                color: dividerColor,
              ),
              _CloudCodePill(
                code: link.code!,
                compact: compact,
                onTap: onCopyCode,
              ),
            ],
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 5),
              width: 1,
              height: 11,
              color: dividerColor,
            ),
            _CloudActionButton(
              tooltip: '复制链接',
              icon: Icons.content_copy_rounded,
              onTap: onCopyLink,
            ),
            const SizedBox(width: 2),
            _CloudOpenPill(onTap: onOpen),
          ],
        ),
      ),
    );
  }
}

class _CloudCodePill extends StatefulWidget {
  const _CloudCodePill({
    required this.code,
    this.compact = false,
    this.onTap,
  });

  final String code;
  final bool compact;
  final VoidCallback? onTap;

  @override
  State<_CloudCodePill> createState() => _CloudCodePillState();
}

class _CloudCodePillState extends State<_CloudCodePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '点击复制提取码',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: _hovered ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '提取码',
                  style: TextStyle(
                    fontSize: widget.compact ? 10 : 10.5,
                    fontWeight: FontWeight.w400,
                    color: cs.onSurfaceVariant,
                    height: 1.15,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  widget.code,
                  style: TextStyle(
                    fontSize: widget.compact ? 11 : 11.5,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                    letterSpacing: 0.3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    height: 1.15,
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  Icons.copy_rounded,
                  size: 10.5,
                  color: cs.primary.withValues(alpha: 0.85),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CloudActionButton extends StatefulWidget {
  const _CloudActionButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_CloudActionButton> createState() => _CloudActionButtonState();
}

class _CloudActionButtonState extends State<_CloudActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered ? cs.surfaceContainerHighest : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(
              widget.icon,
              size: 12.5,
              color: _hovered ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _CloudOpenPill extends StatefulWidget {
  const _CloudOpenPill({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CloudOpenPill> createState() => _CloudOpenPillState();
}

class _CloudOpenPillState extends State<_CloudOpenPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.open_in_new_rounded, size: 11.5, color: cs.primary),
              const SizedBox(width: 3),
              Text(
                '打开',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: cs.primary,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
