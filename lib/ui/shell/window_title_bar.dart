import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/player/active_player_registry.dart';
import '../../core/player/player_engine.dart';
import '../../core/window/desktop_window.dart';
import '../../models/account.dart';
import '../../providers/account_anchor_provider.dart';
import '../../providers/account_provider.dart';
import '../../providers/app_providers.dart';
import '../../providers/local_asr_provider.dart';
import '../../core/search/search_direct.dart';
import '../../models/global_search.dart';
import '../../providers/app_settings_provider.dart';
import '../../core/content/content_text.dart';
import '../../providers/download_provider.dart';
import '../../providers/message_provider.dart';
import '../../providers/recent_video_provider.dart';
import '../../providers/watch_later_provider.dart';
import '../widgets/bili_motion.dart';
import '../widgets/download_manager_modal.dart';
import '../widgets/global_omnibox.dart';
import '../widgets/kirami_connected_segment.dart';
import '../widgets/kirami_wordmark.dart';
import '../widgets/morphing_avatar.dart';
import '../widgets/transient_overlays.dart';

/// The connected group's fixed segment height. The capsule radius must be the
/// actual half height: animating from 4 to 999 px collapses into a one-frame
/// jump because every value above 17 renders identically.
const double _toolSegmentHeight = 34;
const Radius _toolSegmentCapsule = Radius.circular(_toolSegmentHeight / 2);

class WindowTitleBar extends ConsumerStatefulWidget {
  const WindowTitleBar({
    super.key,
    required this.compact,
    required this.onSearch,
    required this.onDirect,
    required this.onVodSearch,
    this.onScopeChanged,
    this.watchLaterActive = false,
    this.messagesActive = false,
    this.currentPlayerBvid,
  });

  final bool compact;
  final ValueChanged<String> onSearch;
  final ValueChanged<SearchDirectTarget> onDirect;
  final ValueChanged<String> onVodSearch;
  final ValueChanged<SearchScope>? onScopeChanged;
  final bool watchLaterActive;
  final bool messagesActive;
  final String? currentPlayerBvid;

  @override
  ConsumerState<WindowTitleBar> createState() => _WindowTitleBarState();
}

class _WindowTitleBarState extends ConsumerState<WindowTitleBar> {
  bool _isMaximized = false;
  bool _downloadsOpen = false;
  ListenerId? _windowListener;
  late final DesktopWindow _window;

  void _openDownloads() {
    if (_downloadsOpen) return;
    setState(() => _downloadsOpen = true);
    unawaited(
      showDownloadManager(context).whenComplete(() {
        if (mounted) setState(() => _downloadsOpen = false);
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    _window = ref.read(desktopWindowProvider);
    _isMaximized = _window.isMaximized;
    if (_window.enabled) {
      _windowListener = _window.addWindowListener((event) {
        if (!mounted) return;
        if (event is WindowMaximizedEvent) {
          setState(() => _isMaximized = true);
        } else if (event is WindowRestoredEvent ||
            event is WindowExitedFullScreenEvent) {
          setState(() => _isMaximized = _window.isMaximized);
        }
      });
    }
  }

  @override
  void dispose() {
    final id = _windowListener;
    if (id != null) {
      _window.removeWindowListener(id);
    }
    super.dispose();
  }

  bool _closing = false;

  Future<void> _handleWindowClose(DesktopWindow window) async {
    if (_closing) return;
    _closing = true;
    ActivePlayerRegistry.session?.requestExit(silencePlayer: true);
    final player = PlayerEngine.player;
    final silenceFutures = <Future<void>>[
      if (player != null)
        player.setVolume(0).catchError((Object _) {}),
      if (player != null)
        player.pause().catchError((Object _) {}),
    ];
    ref.read(subtitleTranslatorProvider).cancelPending();
    final stopAsr = ref.read(localAsrControllerProvider).disable().catchError(
      (Object _) {},
    );
    if (silenceFutures.isNotEmpty) {
      await Future.wait([...silenceFutures, stopAsr]).timeout(
        const Duration(milliseconds: 120),
        onTimeout: () => const [],
      );
    } else {
      await stopAsr.timeout(
        const Duration(milliseconds: 120),
        onTimeout: () {},
      );
    }
    window.close();
  }

  void _toggleMaximize() {
    if (_isMaximized) {
      _window.unmaximize();
    } else {
      _window.maximize();
    }
  }

  void _openAccount(Account? account) {
    final anchors = ref.read(accountAnchorProvider.notifier);
    if (account == null) {
      anchors.clear();
    } else {
      anchors.select(AccountAnchor.topBar);
    }
    // The top-right capsule is a navigation entry, not the account popover.
    context.go('/vip');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final window = ref.watch(desktopWindowProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final account =
        ref.watch(accountProvider).asData?.value ??
        ref.read(accountProvider.notifier).lastAccount;
    final watchLaterCount =
        ref.watch(watchLaterProvider).asData?.value.length ?? 0;
    final accountActive =
        ref.watch(accountAnchorProvider) == AccountAnchor.topBar;
    final searchField = GlobalOmnibox(
      compact: widget.compact,
      onSearch: widget.onSearch,
      onDirect: widget.onDirect,
      onVodSearch: widget.onVodSearch,
      onScopeChanged: widget.onScopeChanged,
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 12, widget.compact ? 12 : 8),
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (window.enabled)
                  _WindowDragArea(
                    onDrag: _window.drag,
                    child: const SizedBox.expand(key: Key('titlebar-drag')),
                  ),
                Row(
                  children: [
                    // Hover 需要真实命中测试；外层 Listener 继续把按下事件
                    // 转交给原生拖拽，保持标题栏的拖动行为不变。
                    if (window.enabled)
                      _WindowDragArea(
                        onDrag: _window.drag,
                        child: const KiramiWordmark(height: 24),
                      )
                    else
                      const KiramiWordmark(height: 24),
                    _ReturnPreviousVideoButton(
                      compact: widget.compact,
                      currentPlayerBvid: widget.currentPlayerBvid,
                    ),
                    if (!widget.compact) ...[
                      const SizedBox(width: 24),
                      Expanded(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [searchField],
                        ),
                      ),
                      const SizedBox(width: 16),
                    ] else
                      const Spacer(),
                    _ConnectedToolGroup(
                      compact: widget.compact,
                      isDark: isDark,
                      watchLaterActive: widget.watchLaterActive,
                      messagesActive: widget.messagesActive,
                      downloadsActive: _downloadsOpen,
                      watchLaterCount: watchLaterCount,
                      onWatchLater: () => context.go('/watch-later'),
                      onMessages: () => context.go('/messages'),
                      onDownloads: _openDownloads,
                      onTheme: () => ref
                          .read(appSettingsProvider.notifier)
                          .toggleThemeMode(),
                    ),
                    if (!widget.compact) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        key: const Key('header-account'),
                        onPressed: () => _openAccount(account),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (account == null)
                              const Icon(Icons.person_outline_rounded, size: 19)
                            else
                              MorphingAvatar(
                                account: account,
                                size: 22,
                                active: accountActive,
                              ),
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 96),
                              child: Text(
                                account?.name ?? '登录',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (window.enabled) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.only(left: 8),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: colors.outlineVariant.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _WinBtn(
                              key: const Key('window-minimize'),
                              tooltip: '最小化',
                              onTap: window.minimize,
                              child: Icon(
                                Icons.remove_rounded,
                                size: 16,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 4),
                            _WinBtn(
                              key: const Key('window-maximize'),
                              tooltip: _isMaximized ? '向下还原' : '最大化',
                              onTap: _toggleMaximize,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                switchInCurve: kCurveSpring,
                                transitionBuilder: (child, animation) =>
                                    ScaleTransition(
                                      scale: animation,
                                      child: FadeTransition(
                                        opacity: animation,
                                        child: child,
                                      ),
                                    ),
                                child: CustomPaint(
                                  key: ValueKey<bool>(_isMaximized),
                                  size: const Size(14, 14),
                                  painter: _MaximizeRestorePainter(
                                    isMaximized: _isMaximized,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            _WinBtn(
                              key: const Key('window-close'),
                              tooltip: '关闭',
                              isClose: true,
                              onTap: () => unawaited(_handleWindowClose(window)),
                              child: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (widget.compact) ...[const SizedBox(height: 8), searchField],
        ],
      ),
    );
  }
}

class _WindowDragArea extends StatelessWidget {
  const _WindowDragArea({required this.onDrag, required this.child});

  final VoidCallback onDrag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          // Start the native title-bar move loop while the primary button is
          // still held. Waiting for a pan threshold feels unresponsive and can
          // lose the gesture to competing recognizers.
          if ((event.buttons & kPrimaryMouseButton) != 0) onDrag();
        },
        child: child,
      ),
    );
  }
}

/// M3 Expressive connected tool group: three 34px segments separated by a 2px
/// seam, one shared surface tone, no outline. Outer ends are full capsules,
/// inner ends tighten to 10px while hovered, and the pressed/active segment
/// morphs into a complete capsule.
class _ConnectedToolGroup extends StatelessWidget {
  const _ConnectedToolGroup({
    required this.compact,
    required this.isDark,
    required this.watchLaterActive,
    required this.messagesActive,
    required this.downloadsActive,
    required this.watchLaterCount,
    required this.onWatchLater,
    required this.onMessages,
    required this.onDownloads,
    required this.onTheme,
  });

  final bool compact;
  final bool isDark;
  final bool watchLaterActive;
  final bool messagesActive;
  final bool downloadsActive;
  final int watchLaterCount;
  final VoidCallback onWatchLater;
  final VoidCallback onMessages;
  final VoidCallback onDownloads;
  final VoidCallback onTheme;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final watchLaterAdds = watchLaterCount > 0;
    // One Material owns the whole group; each InkWell only provides focus,
    // tap and semantics. Ink hover/highlight colors stay transparent so the
    // outer AnimatedContainer is the single source of the hover wash.
    return Material(
      type: MaterialType.transparency,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ConnectedToolSegment(
            buttonKey: const Key('top-watch-later'),
            tooltip: '稍后再看',
            position: _ToolSegmentPosition.start,
            active: watchLaterActive,
            label: compact ? null : '稍后再看',
            labelColor: watchLaterAdds ? colors.primary : null,
            badge: watchLaterAdds
                ? Container(
                    key: const Key('watch-later-badge'),
                    constraints: const BoxConstraints(minWidth: 17),
                    height: 17,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(8.5),
                    ),
                    child: Text(
                      '$watchLaterCount',
                      style: TextStyle(
                        color: colors.onSecondaryContainer,
                        fontSize: 9,
                        height: 1,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  )
                : null,
            iconBuilder: (color) =>
                Icon(Icons.watch_later_outlined, size: 15, color: color),
            onPressed: onWatchLater,
          ),
          const SizedBox(width: 2),
          _MessagesToolSegment(
            compact: compact,
            active: messagesActive,
            onPressed: onMessages,
          ),
          const SizedBox(width: 2),
          _ConnectedToolSegment(
            buttonKey: const Key('top-downloads'),
            tooltip: '离线缓存管理',
            position: _ToolSegmentPosition.middle,
            active: downloadsActive,
            // The provider listener lives inside the dot: download progress only
            // rebuilds the indicator, never the animated group shell.
            indicator: const _DownloadIndicator(),
            iconBuilder: (color) =>
                Icon(Icons.download_rounded, size: 16, color: color),
            onPressed: onDownloads,
          ),
          const SizedBox(width: 2),
          _ConnectedToolSegment(
            buttonKey: const Key('theme-toggle'),
            tooltip: '切换深浅色',
            position: _ToolSegmentPosition.end,
            iconBuilder: (color) => AnimatedSwitcher(
              duration: kPopoverIn,
              switchInCurve: kCurveSpring,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) {
                return RotationTransition(
                  turns: Tween<double>(begin: 0.65, end: 1).animate(animation),
                  child: ScaleTransition(
                    scale: animation,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                );
              },
              child: Icon(
                isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                key: ValueKey<bool>(isDark),
                size: 16,
                color: color,
              ),
            ),
            onPressed: onTheme,
          ),
        ],
      ),
    );
  }
}

enum _ToolSegmentPosition { start, middle, end }

class _ReturnPreviousVideoButton extends ConsumerWidget {
  const _ReturnPreviousVideoButton({
    required this.compact,
    required this.currentPlayerBvid,
  });

  final bool compact;
  final String? currentPlayerBvid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(
      recentVideoProvider.select(
        (s) => s.returnTarget(currentPlayerBvid: currentPlayerBvid),
      ),
    );
    if (target == null) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rest = colors.surfaceContainerHigh;
    final hoverColor = Color.alphaBlend(
      colors.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
      rest,
    );
    final activeColor = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.16),
      rest,
    );
    final title = target.title.trim().isNotEmpty
        ? target.title.trim()
        : target.bvid;
    final resume = target.resumeSeconds;
    final tooltip = resume != null
        ? '返回上个视频：$title · ${formatSeconds(resume)}'
        : '返回上个视频：$title';
    final iconOnly = compact || MediaQuery.sizeOf(context).width < 960;

    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Material(
        type: MaterialType.transparency,
        child: KiramiConnectedSegment(
          buttonKey: const Key('top-return-previous-video'),
          tooltip: tooltip,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          radiusBuilder: (hover, pressed, active) => BorderRadius.all(
            pressed ? const Radius.circular(12) : _toolSegmentCapsule,
          ),
          colorBuilder: (hover, pressed, active) {
            if (active || pressed) return activeColor;
            return hover ? hoverColor : rest;
          },
          childBuilder: (hover, pressed, active) {
            final foreground =
                (active || pressed) ? colors.primary : colors.onSurface;
            if (iconOnly) {
              return SizedBox(
                width: _toolSegmentHeight,
                height: _toolSegmentHeight,
                child: Center(
                  child: Icon(
                    Icons.arrow_back_rounded,
                    size: 16,
                    color: foreground,
                  ),
                ),
              );
            }
            return Container(
              height: _toolSegmentHeight,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_rounded, size: 15, color: foreground),
                  const SizedBox(width: 5),
                  Text(
                    '上个视频',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ],
              ),
            );
          },
          splashColor: colors.onSurface.withValues(alpha: 0.06),
          onTap: () {
            TransientOverlays.closeAll();
            final entry = ref
                .read(recentVideoProvider.notifier)
                .consumeReturnTarget(currentPlayerBvid: currentPlayerBvid);
            if (entry == null) return;
            context.go(entry.routeUri, extra: entry.toPreview());
          },
        ),
      ),
    );
  }
}

class _MessagesToolSegment extends ConsumerWidget {
  const _MessagesToolSegment({
    required this.compact,
    required this.active,
    required this.onPressed,
  });

  final bool compact;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final unread =
        ref.watch(messageUnreadProvider).asData?.value.total ?? 0;
    final hasUnread = unread > 0;
    return _ConnectedToolSegment(
      buttonKey: const Key('top-messages'),
      tooltip: '消息中心',
      position: _ToolSegmentPosition.middle,
      active: active,
      label: compact ? null : '消息',
      labelColor: hasUnread ? colors.primary : null,
      badge: hasUnread
          ? Container(
              key: const Key('messages-unread-badge'),
              constraints: const BoxConstraints(minWidth: 17),
              height: 17,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(8.5),
              ),
              child: Text(
                unread > 99 ? '99+' : '$unread',
                style: TextStyle(
                  color: colors.onPrimary,
                  fontSize: 9,
                  height: 1,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            )
          : null,
      iconBuilder: (color) =>
          Icon(Icons.notifications_none_rounded, size: 15, color: color),
      onPressed: onPressed,
    );
  }
}

/// Isolates the download provider listener from the group's implicit shape
/// animation: progress ticks rebuild only this 6px dot.
class _DownloadIndicator extends ConsumerWidget {
  const _DownloadIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final completed = ref.watch(downloadProvider).completedCount > 0;
    if (!completed) return const SizedBox.shrink();
    return Container(
      width: 6,
      height: 6,
      decoration: const BoxDecoration(
        color: Color(0xFF34D399),
        shape: BoxShape.circle,
      ),
    );
  }
}

class _ConnectedToolSegment extends StatefulWidget {
  const _ConnectedToolSegment({
    required this.buttonKey,
    required this.tooltip,
    required this.position,
    required this.iconBuilder,
    required this.onPressed,
    this.label,
    this.labelColor,
    this.badge,
    this.indicator,
    this.active = false,
  });

  final Key buttonKey;
  final String tooltip;
  final _ToolSegmentPosition position;
  final Widget Function(Color color) iconBuilder;
  final VoidCallback onPressed;
  final String? label;
  final Color? labelColor;
  final Widget? badge;
  final Widget? indicator;
  final bool active;

  @override
  State<_ConnectedToolSegment> createState() => _ConnectedToolSegmentState();
}

class _ConnectedToolSegmentState extends State<_ConnectedToolSegment> {
  BorderRadius _radiusFor(bool hover, bool pressed, bool active) {
    if (active) return const BorderRadius.all(_toolSegmentCapsule);
    final inner = Radius.circular(pressed ? 12 : (hover ? 8 : 4));
    return switch (widget.position) {
      _ToolSegmentPosition.start => BorderRadius.only(
        topLeft: _toolSegmentCapsule,
        bottomLeft: _toolSegmentCapsule,
        topRight: inner,
        bottomRight: inner,
      ),
      _ToolSegmentPosition.middle => BorderRadius.all(inner),
      _ToolSegmentPosition.end => BorderRadius.only(
        topLeft: inner,
        bottomLeft: inner,
        topRight: _toolSegmentCapsule,
        bottomRight: _toolSegmentCapsule,
      ),
    };
  }

  Widget _content(Color foreground) {
    final iconOnly = widget.label == null && widget.badge == null;
    Widget content;
    if (iconOnly) {
      content = SizedBox(
        width: _toolSegmentHeight,
        height: _toolSegmentHeight,
        child: Center(child: widget.iconBuilder(foreground)),
      );
    } else {
      content = Container(
        height: _toolSegmentHeight,
        padding: EdgeInsets.symmetric(
          horizontal: widget.label == null ? 8 : 10,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.iconBuilder(foreground),
            if (widget.label != null) ...[
              const SizedBox(width: 5),
              Text(
                widget.label!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: foreground,
                ),
              ),
            ],
            if (widget.badge != null) ...[
              const SizedBox(width: 5),
              widget.badge!,
            ],
          ],
        ),
      );
    }
    if (widget.indicator != null) {
      content = Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          Positioned(top: 2, right: 2, child: widget.indicator!),
        ],
      );
    }
    return content;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rest = colors.surfaceContainerHigh;
    final hoverColor = Color.alphaBlend(
      colors.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
      rest,
    );
    final activeColor = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.16),
      rest,
    );
    return KiramiConnectedSegment(
      buttonKey: widget.buttonKey,
      tooltip: widget.tooltip,
      active: widget.active,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      radiusBuilder: _radiusFor,
      colorBuilder: (hover, pressed, active) {
        if (active || pressed) return activeColor;
        return hover ? hoverColor : rest;
      },
      childBuilder: (hover, pressed, active) {
        final emphasized = active || pressed;
        final foreground = emphasized
            ? colors.primary
            : (widget.labelColor ?? colors.onSurface);
        return _content(foreground);
      },
      splashColor: colors.onSurface.withValues(alpha: 0.06),
      onTap: widget.onPressed,
    );
  }
}

class _WinBtn extends StatefulWidget {
  const _WinBtn({
    super.key,
    required this.child,
    required this.tooltip,
    this.isClose = false,
    required this.onTap,
  });

  final Widget child;
  final String tooltip;
  final bool isClose;
  final VoidCallback onTap;

  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = Theme.of(context).scaffoldBackgroundColor;
    final hoverColor = widget.isClose
        ? Color.alphaBlend(cs.error.withValues(alpha: 0.14), base)
        : Color.alphaBlend(
            cs.onSurface.withValues(alpha: dark ? 0.08 : 0.07),
            base,
          );
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? hoverColor : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: _hover && widget.isClose
                ? Icon(Icons.close_rounded, size: 16, color: cs.error)
                : widget.child,
          ),
        ),
      ),
    );
  }
}

class _MaximizeRestorePainter extends CustomPainter {
  _MaximizeRestorePainter({required this.isMaximized, required this.color});

  final bool isMaximized;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..isAntiAlias = true;

    if (!isMaximized) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(2, 2, 10, 10),
          const Radius.circular(2),
        ),
        paint,
      );
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(1.5, 4, 8.5, 8.5),
          const Radius.circular(1.8),
        ),
        paint,
      );
      final backPath = Path()
        ..moveTo(4.5, 4)
        ..lineTo(4.5, 2.2)
        ..quadraticBezierTo(4.5, 1.5, 5.2, 1.5)
        ..lineTo(11.8, 1.5)
        ..quadraticBezierTo(12.5, 1.5, 12.5, 2.2)
        ..lineTo(12.5, 8.8)
        ..quadraticBezierTo(12.5, 9.5, 11.8, 9.5)
        ..lineTo(10, 9.5);
      canvas.drawPath(backPath, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MaximizeRestorePainter old) =>
      old.isMaximized != isMaximized || old.color != color;
}
