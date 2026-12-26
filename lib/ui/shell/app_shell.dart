import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/player/video_link.dart';
import '../../core/search/search_direct.dart';
import '../../core/update/update_highlights.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/global_search.dart';
import '../../models/shortcut_bindings.dart';
import '../../models/update_manifest.dart';
import '../../providers/account_anchor_provider.dart';
import '../../providers/ambient_glow_provider.dart';
import '../../providers/app_settings_provider.dart';
import '../../providers/changelog_provider.dart';
import '../../providers/dynamic_providers.dart';
import '../../providers/global_search_provider.dart';
import '../../providers/history_provider.dart';
import '../../providers/mini_pip_provider.dart';
import '../../providers/player_providers.dart';
import '../../providers/preview_playback_provider.dart';
import '../../providers/update_provider.dart';
import '../pages/dynamic/dynamic_page.dart';
import '../pages/history/history_page.dart';
import '../pages/home/home_page.dart';
import '../pages/live/live_page.dart';
import '../../features/anime/ui/anime_home_page.dart';
import '../pages/settings/settings_page.dart';
import '../pages/vip/vip_page.dart';
import '../widgets/bili_dynamic_icon.dart';
import '../widgets/bili_motion.dart';
import '../widgets/cinema_ambient_glow.dart';
import '../widgets/command_palette_modal.dart';
import '../widgets/mini_pip_window.dart';
import '../widgets/new_version_highlights_dialog.dart';
import '../widgets/search_direct_navigation.dart';
import '../widgets/transient_overlays.dart';
import '../widgets/update_dialog.dart';
import '../widgets/update_toast_card.dart';
import '../../widgets/resize_throttle_boundary.dart';
import 'floating_main_stage.dart';
import 'floating_nav_dock.dart';
import 'window_title_bar.dart';

Widget _destinationIcon(
  BuildContext context,
  ({String path, String label, IconData icon, IconData selected}) item, {
  required bool isSelected,
  required bool active,
}) {
  final scheme = Theme.of(context).colorScheme;
  final color = isSelected
      ? scheme.onSecondaryContainer
      : scheme.onSurfaceVariant;
  if (item.path == '/dynamic') {
    return AnimatedRotation(
      turns: active ? 0.125 : 0.0,
      duration: kMicroMotion,
      curve: kCurveSpring,
      child: BiliDynamicIcon(isSelected: isSelected, color: color, size: 24),
    );
  }
  return Icon(isSelected ? item.selected : item.icon, color: color);
}

const _destinations = [
  (
    path: '/',
    label: '首页',
    icon: Icons.home_outlined,
    selected: Icons.home_rounded,
  ),
  (
    path: '/dynamic',
    label: '动态',
    icon: Icons.dynamic_feed_outlined,
    selected: Icons.dynamic_feed_rounded,
  ),
  (
    path: '/live',
    label: '直播',
    icon: Icons.live_tv_outlined,
    selected: Icons.live_tv_rounded,
  ),
  (
    path: '/anime',
    label: '看番',
    icon: Icons.auto_stories_outlined,
    selected: Icons.auto_stories_rounded,
  ),
  (
    path: '/history',
    label: '历史',
    icon: Icons.history_outlined,
    selected: Icons.history_rounded,
  ),
  (
    path: '/vip',
    label: '账号',
    icon: Icons.person_outline_rounded,
    selected: Icons.person_rounded,
  ),
  (
    path: '/settings',
    label: '设置',
    icon: Icons.settings_outlined,
    selected: Icons.settings_rounded,
  ),
];

class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    required this.location,
    required this.child,
    this.currentPlayerBvid,
    this.settingsTab = '',
  });
  final String location;
  final Widget child;
  final String? currentPlayerBvid;
  final String settingsTab;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _primaryPages = <Widget>[
    HomePage(),
    DynamicPage(),
    LivePage(),
    AnimeHomePage(),
    HistoryPage(),
    VipPage(),
    SettingsPage(),
  ];

  bool _commandPaletteOpen = false;
  final List<bool> _visitedPrimary = List<bool>.filled(7, false);
  int _lastPrimaryIndex = 0;
  late final bool Function(KeyEvent) _shortcutHandler;
  DateTime _lastAmbientPointer = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _lastAmbientPosition = Offset.zero;
  Size _shellSize = Size.zero;
  Timer? _updateCheckTimer;
  Timer? _highlightsTimer;
  bool _highlightsShown = false;
  bool _silentCheckInFlight = false;
  String? _mandatoryShownVersion;

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location == widget.location) return;
    final leavingHome = oldWidget.location == '/' && widget.location != '/';
    final enteringPlayer =
        widget.location == '/player' ||
        widget.location.startsWith('/live/') ||
        widget.location == '/anime/player';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (leavingHome || enteringPlayer) {
        ref.read(previewPlaybackProvider).stopAll(force: true);
      }
      ref.read(globalSearchProvider.notifier).syncContext(widget.location);
      if (!isAccountLocation(widget.location)) {
        ref.read(accountAnchorProvider.notifier).clear();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _shortcutHandler = (event) {
      if (event is! KeyDownEvent) return false;
      if (ref.read(shortcutRecordingActiveProvider)) return false;
      final shortcuts = ref.read(appSettingsProvider).shortcuts;
      final keyboard = HardwareKeyboard.instance;
      if (shortcuts.matches(
        ShortcutAction.openCommandPalette,
        event,
        keyboard,
      )) {
        _openCommandPalette();
        return true;
      }
      if (shortcuts.matches(ShortcutAction.focusSearch, event, keyboard)) {
        ref.read(globalSearchProvider.notifier).focusNode.requestFocus();
        return true;
      }
      return false;
    };
    HardwareKeyboard.instance.addHandler(_shortcutHandler);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(globalSearchProvider.notifier).syncContext(widget.location);
      _highlightsTimer = Timer(
        const Duration(milliseconds: 1500),
        () => unawaited(_maybeShowPostUpdateHighlights()),
      );
      final settings = ref.read(appSettingsProvider);
      if (!settings.autoCheckUpdates) return;
      // Silent and late: never compete with the first frame or playback.
      _updateCheckTimer = Timer(const Duration(seconds: 4), () async {
        if (!mounted) return;
        _silentCheckInFlight = true;
        try {
          await ref.read(updateProvider.notifier).check(silent: true);
        } finally {
          _silentCheckInFlight = false;
        }
      });
    });
  }

  Future<void> _maybeShowPostUpdateHighlights() async {
    if (_highlightsShown || !mounted) return;
    final version = ref.read(appVersionProvider);
    if (!version.known) return;
    final previous = ref.read(appSettingsProvider).lastSeenAppVersion.trim();
    final settingsExisted = ref.read(settingsExistedAtStartupProvider);
    if (previous.isEmpty && !settingsExisted) {
      // Fresh install: remember the version silently, never show the card.
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .setLastSeenAppVersion(version.version),
      );
      return;
    }
    // A legacy settings file without lastSeenAppVersion is an upgrade too;
    // show this version's highlights once instead of treating it as fresh.
    final upgradedFromUnknown = previous.isEmpty && settingsExisted;
    if (!upgradedFromUnknown &&
        !shouldShowPostUpdateHighlights(
          currentVersion: version.version,
          lastSeenVersion: previous,
        )) {
      return;
    }
    if (!mounted || widget.location != '/') return;
    _highlightsShown = true;
    UpdateRelease? release;
    try {
      final releases = await ref.read(changelogProvider.future);
      for (final item in releases) {
        if (item.version == version.version) {
          release = item;
          break;
        }
      }
    } catch (_) {
      // Fall back to a minimal version card; the changelog dialog still works.
    }
    if (!mounted) return;
    release ??= UpdateRelease(
      version: version.version,
      date: '',
      notes: const [],
      downloadUrl: '',
      sha256: '',
      buildNumber: version.buildNumber,
    );
    await showNewVersionHighlightsDialog(
      context,
      release: release,
      currentVersion: version.version,
      onDone: () {
        unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setLastSeenAppVersion(version.version),
        );
      },
    );
  }

  void _handleAmbientHover(PointerHoverEvent event) {
    final now = DateTime.now();
    if (now.difference(_lastAmbientPointer) <
        const Duration(milliseconds: 32)) {
      return;
    }
    final size = _shellSize;
    if (size.width <= 0 || size.height <= 0) return;
    final normalized = Offset(
      (event.position.dx / size.width) * 2 - 1,
      (event.position.dy / size.height) * 2 - 1,
    );
    if ((normalized - _lastAmbientPosition).distance < 0.004) return;
    _lastAmbientPointer = now;
    _lastAmbientPosition = normalized;
    ref.read(ambientGlowProvider.notifier).setPointer(normalized);
  }

  @override
  void dispose() {
    _updateCheckTimer?.cancel();
    _highlightsTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_shortcutHandler);
    super.dispose();
  }

  int _primaryIndex(String location) => switch (location) {
    '/' => 0,
    '/dynamic' => 1,
    '/live' => 2,
    '/anime' => 3,
    '/history' => 4,
    '/vip' => 5,
    '/settings' => 6,
    _ => -1,
  };

  Widget _primaryStage(int activeIndex) {
    _visitedPrimary[activeIndex] = true;
    return IndexedStack(
      sizing: StackFit.expand,
      index: activeIndex,
      children: [
        for (var index = 0; index < _primaryPages.length; index++)
          if (_visitedPrimary[index])
            Offstage(
              offstage: index != activeIndex,
              child: TickerMode(
                enabled: index == activeIndex,
                child: RepaintBoundary(
                  child: index == 6
                      ? SettingsPage(initialTab: widget.settingsTab)
                      : _primaryPages[index],
                ),
              ),
            )
          else
            const SizedBox.shrink(),
      ],
    );
  }

  void _openCommandPalette() {
    // Ctrl+K and the hint button are both global/open paths; without this
    // guard each press stacks another modal and another key handler.
    if (_commandPaletteOpen) return;
    _commandPaletteOpen = true;
    unawaited(
      showCommandPalette(context, ref).whenComplete(() {
        _commandPaletteOpen = false;
      }),
    );
  }

  void _navigate(String path) {
    TransientOverlays.closeAll();
    if (path == '/dynamic') {
      ref.read(dynamicUnreadProvider.notifier).clear();
    }
    context.go(path);
  }

  void _submit(String value) {
    final query = value.trim();
    ref.read(globalSearchProvider.notifier).focusNode.unfocus();
    if (query.isEmpty) {
      context.go('/search');
      return;
    }
    final direct = SearchDirectTarget.parse(query);
    if (direct != null) {
      unawaited(_openDirect(direct));
      return;
    }
    final bvid = extractBvid(query);
    if (bvid != null) {
      context.go('/player?bvid=$bvid');
      return;
    }
    final scope = ref.read(globalSearchProvider).scope;
    context.go(
      Uri(
        path: '/search',
        queryParameters: {'q': query, 'scope': scope.name},
      ).toString(),
    );
  }

  void _onVodSearch(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    ref.read(globalSearchProvider.notifier).focusNode.unfocus();
    context.go(
      Uri(
        path: '/search',
        queryParameters: {'q': query, 'scope': SearchScope.vod.name},
      ).toString(),
    );
  }

  void _onScopeChanged(SearchScope scope) {
    if (!widget.location.startsWith('/search')) return;
    final keyword = ref.read(globalSearchProvider).keyword.trim();
    if (keyword.isEmpty) return;
    context.go(
      Uri(
        path: '/search',
        queryParameters: {'q': keyword, 'scope': scope.name},
      ).toString(),
    );
  }

  Future<void> _openDirect(SearchDirectTarget target) =>
      openSearchDirect(context, ref, target, onUnresolved: _submit);

  @override
  Widget build(BuildContext context) {
    ref.watch(historyCloudSyncProvider);
    ref.listen(updateProvider, (previous, next) {
      if (next.notice != null &&
          next.noticeRevision != (previous?.noticeRevision ?? 0)) {
        PiliToast.show(context, next.notice!, icon: Icons.info_outline_rounded);
      }
      if (_silentCheckInFlight &&
          next.phase == UpdatePhase.available &&
          next.release?.mandatory == true &&
          next.release?.version != _mandatoryShownVersion) {
        _mandatoryShownVersion = next.release!.version;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showUpdateDialog(context);
        });
      }
    });
    final monitor = ref.watch(monitorModeProvider);
    if (monitor &&
        !widget.location.startsWith('/player') &&
        !widget.location.startsWith('/anime/player')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(monitorModeProvider.notifier).setValue(false);
      });
    }
    final miniPip = ref.watch(miniPipProvider);
    if (miniPip.visible && miniPip.pinned) {
      return const Scaffold(
        backgroundColor: Color(0xFF0B0B0E),
        body: MiniPipPinnedWindow(),
      );
    }
    if (ref.watch(immersivePlayerProvider) || monitor) {
      return Scaffold(backgroundColor: Colors.black, body: widget.child);
    }
    final theme = Theme.of(context);
    final primaryIndex = _primaryIndex(widget.location);
    if (primaryIndex >= 0) _lastPrimaryIndex = primaryIndex;
    final index = _destinations.indexWhere(
      (item) => item.path == widget.location,
    );
    final selectedIndex = index >= 0
        ? index
        : widget.location.startsWith('/live/')
        ? 2
        : widget.location.startsWith('/anime')
        ? 3
        : widget.location.startsWith('/history')
        ? 4
        : widget.location.startsWith('/profile')
        ? 5
        : 0;
    // Resize can reuse the top bar and navigation until the breakpoint changes.
    final watchLaterActive = widget.location == '/watch-later';
    final messagesActive = widget.location.startsWith('/messages');
    final desktopTitleBar = WindowTitleBar(
      compact: false,
      onSearch: _submit,
      onDirect: _openDirect,
      onVodSearch: _onVodSearch,
      onScopeChanged: _onScopeChanged,
      watchLaterActive: watchLaterActive,
      messagesActive: messagesActive,
      currentPlayerBvid: widget.currentPlayerBvid,
    );
    final compactTitleBar = WindowTitleBar(
      compact: true,
      onSearch: _submit,
      onDirect: _openDirect,
      onVodSearch: _onVodSearch,
      onScopeChanged: _onScopeChanged,
      watchLaterActive: watchLaterActive,
      messagesActive: messagesActive,
      currentPlayerBvid: widget.currentPlayerBvid,
    );
    final searchFocus = ref.read(globalSearchProvider.notifier).focusNode;
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              searchFocus.unfocus(),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            _shellSize = constraints.biggest;
            final compact = constraints.maxWidth < 768;
            return Scaffold(
              backgroundColor: theme.scaffoldBackgroundColor,
              body: Listener(
                onPointerHover: _handleAmbientHover,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ResizeThrottleBoundary(
                      throttleInterval: null,
                      child: const CinemaAmbientGlow(),
                    ),
                    SafeArea(
                      child: Column(
                        children: [
                          RepaintBoundary(
                            child: compact ? compactTitleBar : desktopTitleBar,
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                              child: Row(
                                children: [
                                  if (!compact) ...[
                                    RepaintBoundary(
                                      child: FloatingNavDock(
                                        location: widget.location,
                                        onNavigate: _navigate,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  Expanded(
                                    key: const ValueKey('main-content'),
                                    child: Consumer(
                                      builder: (context, ref, stageChild) {
                                        final ambientTint = ref.watch(
                                          ambientGlowProvider.select(
                                            (s) => s.active ? s.tint : null,
                                          ),
                                        );
                                        return FloatingMainStage(
                                          compact: compact,
                                          ambientTint: ambientTint,
                                          child: stageChild!,
                                        );
                                      },
                                      child: widget.location == '/player'
                                          ? widget.child
                                          : ResizeThrottleBoundary(
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  Offstage(
                                                    offstage: primaryIndex < 0,
                                                    child: TickerMode(
                                                      enabled:
                                                          primaryIndex >= 0,
                                                      child: _primaryStage(
                                                        primaryIndex >= 0
                                                            ? primaryIndex
                                                            : _lastPrimaryIndex,
                                                      ),
                                                    ),
                                                  ),
                                                  if (primaryIndex < 0)
                                                    Positioned.fill(
                                                      child: widget.child,
                                                    ),
                                                  if (!widget.location
                                                          .startsWith(
                                                            '/live/',
                                                          ) &&
                                                      widget.location !=
                                                          '/anime/player')
                                                    const Positioned.fill(
                                                      child: MiniPipWindow(),
                                                    ),
                                                ],
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (compact)
                            NavigationBar(
                              selectedIndex: selectedIndex,
                              height: 72,
                              onDestinationSelected: (value) =>
                                  _navigate(_destinations[value].path),
                              destinations: [
                                for (var i = 0; i < _destinations.length; i++)
                                  NavigationDestination(
                                    icon: _destinationIcon(
                                      context,
                                      _destinations[i],
                                      isSelected: false,
                                      active: selectedIndex == i,
                                    ),
                                    selectedIcon: _destinationIcon(
                                      context,
                                      _destinations[i],
                                      isSelected: true,
                                      active: selectedIndex == i,
                                    ),
                                    label: _destinations[i].label,
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const Positioned(
                      right: 16,
                      bottom: 16,
                      child: UpdateToastCard(),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
