import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/pili_context_menu.dart';
import '../../../../core/widgets/pili_loader.dart';
import '../../../../core/widgets/pili_popover_menu.dart';
import '../../../../core/widgets/pili_text_context_menu.dart';
import '../../../../core/widgets/pili_toast.dart';
import '../../../../models/message_models.dart';
import '../../../../models/profile_info.dart';
import '../../../../providers/account_provider.dart';
import '../../../../providers/message_provider.dart';
import '../../../widgets/bili_motion.dart';
import '../../../widgets/bili_network_image.dart';
import '../../../widgets/bili_text_field.dart';
import '../../../widgets/content_state.dart';
import '../../../widgets/kirami_refresh_button.dart';
import 'message_link_opener.dart';

/// Filters loaded whisper sessions locally (case-insensitive) across nickname,
/// talker UID, and latest message preview text.
List<WhisperSession> filterWhisperSessions(
  List<WhisperSession> sessions,
  String query,
) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return sessions;
  return [
    for (final session in sessions)
      if (_matchesWhisperSession(session, needle)) session,
  ];
}

bool _matchesWhisperSession(WhisperSession session, String needle) {
  if (session.displayTitle.toLowerCase().contains(needle)) return true;
  if (session.accountName.toLowerCase().contains(needle)) return true;
  final peerName = session.peer?.name ?? '';
  if (peerName.isNotEmpty && peerName.toLowerCase().contains(needle)) {
    return true;
  }
  if (session.talkerId.toString().contains(needle)) return true;
  if (session.previewText.toLowerCase().contains(needle)) return true;
  return false;
}

final _pureUidPattern = RegExp(r'^\d{4,}$');

/// Parses a pure numeric UID (>= 4 digits) when searching to start a DM.
int? parseDirectWhisperUid(String query) {
  final trimmed = query.trim();
  if (!_pureUidPattern.hasMatch(trimmed)) return null;
  final uid = int.tryParse(trimmed);
  return (uid != null && uid > 0) ? uid : null;
}

/// Two-stage Esc handling for whisper search: clear query first, then close.
enum WhisperEscOutcome { clearedText, closedSearch, ignored }

WhisperEscOutcome resolveWhisperSearchEscape({
  required bool searchOpen,
  required String query,
}) {
  if (!searchOpen) return WhisperEscOutcome.ignored;
  if (query.isNotEmpty) return WhisperEscOutcome.clearedText;
  return WhisperEscOutcome.closedSearch;
}

/// Fluent Design Master-Detail split view paired with Material 3 chat bubbles.
class WhisperSplitView extends ConsumerStatefulWidget {
  const WhisperSplitView({
    super.key,
    required this.narrowLayout,
    this.initialTalkerId,
    this.initialTalkerName = '',
    this.initialTalkerAvatar = '',
  });

  final bool narrowLayout;
  final int? initialTalkerId;
  final String initialTalkerName;
  final String initialTalkerAvatar;

  @override
  ConsumerState<WhisperSplitView> createState() => _WhisperSplitViewState();
}

class _WhisperSplitViewState extends ConsumerState<WhisperSplitView> {
  WhisperSession? _selected;
  int? _initiatedTalkerId;

  @override
  void initState() {
    super.initState();
    _seedInitialTalker();
  }

  @override
  void didUpdateWidget(covariant WhisperSplitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTalkerId != widget.initialTalkerId) {
      _seedInitialTalker();
    }
  }

  void _selectSession(WhisperSession session, {bool initiated = false}) {
    setState(() {
      _selected = session;
      if (initiated) {
        _initiatedTalkerId = session.talkerId;
      }
    });
  }

  Future<void> _handleRemoveSession(WhisperSession session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('确定要从列表中移除与「${session.displayTitle}」的会话队列吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(whisperSessionsProvider.notifier).removeSession(session);
      if (!mounted) return;
      if (_selected?.talkerId == session.talkerId) {
        setState(() {
          _selected = null;
          _initiatedTalkerId = null;
        });
      }
      PiliToast.show(context, '已删除会话');
    } catch (err) {
      if (!mounted) return;
      PiliToast.show(context, '删除会话失败：$err');
    }
  }

  void _seedInitialTalker() {
    final talkerId = widget.initialTalkerId;
    if (talkerId == null || talkerId <= 0) return;
    _selected = WhisperSession(
      talkerId: talkerId,
      sessionType: 1,
      sessionTimestamp: DateTime.now(),
      accountName: widget.initialTalkerName,
      accountAvatar: widget.initialTalkerAvatar,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08);
    final asyncSessions = ref.watch(whisperSessionsProvider);
    final sessions = asyncSessions.asData?.value.sessions ?? const [];

    // Sync selected session metadata (e.g. unreadCount=0) cleanly, or drop selection if removed.
    WhisperSession? activeSession = _selected;
    if (activeSession != null) {
      final matched = sessions.where((s) => s.talkerId == activeSession!.talkerId);
      if (matched.isNotEmpty) {
        activeSession = matched.first;
      } else if (asyncSessions.hasValue &&
          widget.initialTalkerId != activeSession.talkerId &&
          _initiatedTalkerId != activeSession.talkerId) {
        activeSession = null;
      }
    } else if (!widget.narrowLayout && sessions.isNotEmpty) {
      activeSession = sessions.first;
    }

    if (widget.narrowLayout) {
      if (_selected != null && activeSession != null) {
        return _WhisperConversationPane(
          session: activeSession,
          showBack: true,
          onBack: () => setState(() => _selected = null),
        );
      }
      return _SessionListPane(
        selectedSession: activeSession,
        onSelect: _selectSession,
        onRemove: _handleRemoveSession,
      );
    }

    return Row(
      children: [
        Container(
          width: 272,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            border: Border(right: BorderSide(color: hairline)),
          ),
          child: _SessionListPane(
            selectedSession: activeSession,
            onSelect: _selectSession,
            onRemove: _handleRemoveSession,
          ),
        ),
        Expanded(
          child: activeSession == null
              ? const ContentState(
                  icon: Icons.forum_outlined,
                  title: '选择一个会话开始聊天',
                  description: '点击左侧私信会话即可查看历史消息并回复对方。',
                )
              : _WhisperConversationPane(
                  session: activeSession,
                  showBack: false,
                  onBack: () {},
                ),
        ),
      ],
    );
  }
}

typedef _SelectWhisperSession = void Function(
  WhisperSession session, {
  bool initiated,
});

sealed class _SearchNavEntry {
  const _SearchNavEntry();
}

class _LocalSearchNavEntry extends _SearchNavEntry {
  const _LocalSearchNavEntry(this.session);
  final WhisperSession session;
}

class _UidDirectNavEntry extends _SearchNavEntry {
  const _UidDirectNavEntry(this.uid);
  final int uid;
}

class _RemoteUserNavEntry extends _SearchNavEntry {
  const _RemoteUserNavEntry(this.user);
  final ProfileUserSearchItem user;
}

class _SessionListPane extends ConsumerStatefulWidget {
  const _SessionListPane({
    required this.selectedSession,
    required this.onSelect,
    required this.onRemove,
  });

  final WhisperSession? selectedSession;
  final _SelectWhisperSession onSelect;
  final Future<void> Function(WhisperSession) onRemove;

  @override
  ConsumerState<_SessionListPane> createState() => _SessionListPaneState();
}

class _SessionListPaneState extends ConsumerState<_SessionListPane> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _listScrollCtrl = ScrollController();
  final _searchScrollCtrl = ScrollController();
  final _highlightedRowKey = GlobalKey();

  bool _searchOpen = false;
  bool _searchFocused = false;
  Timer? _remoteDebounce;
  CancelToken? _remoteCancel;
  bool _remoteSearching = false;
  String _remoteSearchedQuery = '';
  String? _remoteError;
  List<ProfileUserSearchItem> _remoteUsers = const [];
  int? _openingUid;
  int _highlightedIndex = -1;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_onSearchFocusChanged);
    _searchCtrl.addListener(_onSearchChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  @override
  void dispose() {
    _remoteDebounce?.cancel();
    _remoteCancel?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _listScrollCtrl.dispose();
    _searchScrollCtrl.dispose();
    super.dispose();
  }

  void _onSearchFocusChanged() {
    final hasFocus = _searchFocus.hasFocus;
    if (_searchFocused != hasFocus && mounted) {
      setState(() => _searchFocused = hasFocus);
    }
  }

  void _openSearch() {
    if (!mounted) return;
    setState(() {
      _searchOpen = true;
      _searchFocused = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_searchOpen) return;
      if (!_searchFocus.hasFocus) {
        _searchFocus.requestFocus();
      }
      if (_searchCtrl.text.isNotEmpty) {
        _searchCtrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _searchCtrl.text.length,
        );
      }
    });
  }

  void _clearSearchText() {
    _remoteDebounce?.cancel();
    _remoteCancel?.cancel();
    _searchCtrl.clear();
    if (!mounted) return;
    setState(() {
      _remoteSearching = false;
      _remoteSearchedQuery = '';
      _remoteError = null;
      _remoteUsers = const [];
      _highlightedIndex = -1;
    });
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    _remoteDebounce?.cancel();
    _remoteCancel?.cancel();
    _searchCtrl.clear();
    _searchFocus.unfocus();
    if (!mounted) return;
    setState(() {
      _searchOpen = false;
      _searchFocused = false;
      _remoteSearching = false;
      _remoteSearchedQuery = '';
      _remoteError = null;
      _remoteUsers = const [];
      _highlightedIndex = -1;
    });
  }

  void _onSearchChanged() {
    final query = _searchCtrl.text.trim();
    _remoteDebounce?.cancel();
    _remoteCancel?.cancel();

    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _remoteSearching = false;
        _remoteSearchedQuery = '';
        _remoteError = null;
        _remoteUsers = const [];
        _highlightedIndex = -1;
      });
      return;
    }

    final sessions =
        ref.read(whisperSessionsProvider).asData?.value.sessions ?? const [];
    final localMatches = filterWhisperSessions(sessions, query);
    if (mounted) {
      setState(() {
        _remoteSearching = false;
        _remoteSearchedQuery = '';
        _remoteError = null;
        _remoteUsers = const [];
        _highlightedIndex = -1;
      });
    }

    if (localMatches.isEmpty && query.length >= 2) {
      _remoteDebounce = Timer(const Duration(milliseconds: 350), () {
        if (!mounted || !_searchOpen) return;
        if (_searchCtrl.text.trim() != query) return;
        unawaited(_executeRemoteSearch(query));
      });
    }
  }

  Future<void> _executeRemoteSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return;
    _remoteDebounce?.cancel();
    _remoteCancel?.cancel();
    final cancelToken = CancelToken();
    _remoteCancel = cancelToken;

    if (!mounted) return;
    setState(() {
      _remoteSearching = true;
      _remoteError = null;
      _remoteUsers = const [];
    });

    try {
      final service = await ref.read(messageServiceProvider.future);
      final users = await service.searchUsers(
        trimmed,
        limit: 8,
        cancelToken: cancelToken,
      );
      if (!mounted ||
          cancelToken.isCancelled ||
          _searchCtrl.text.trim() != trimmed) {
        return;
      }
      setState(() {
        _remoteSearching = false;
        _remoteSearchedQuery = trimmed;
        _remoteUsers = users;
      });
    } on DioException catch (err) {
      if (CancelToken.isCancel(err) || cancelToken.isCancelled || !mounted) {
        return;
      }
      setState(() {
        _remoteSearching = false;
        _remoteSearchedQuery = trimmed;
        _remoteError = '搜索全站用户失败';
      });
    } catch (_) {
      if (cancelToken.isCancelled || !mounted) return;
      setState(() {
        _remoteSearching = false;
        _remoteSearchedQuery = trimmed;
        _remoteError = '搜索全站用户失败';
      });
    }
  }

  List<_SearchNavEntry> _buildNavEntries(
    List<WhisperSession> allSessions,
    List<WhisperSession> filteredLocal,
    String query,
  ) {
    final directUid = parseDirectWhisperUid(query);
    final showDirectUid =
        directUid != null && !allSessions.any((s) => s.talkerId == directUid);
    return [
      for (final session in filteredLocal) _LocalSearchNavEntry(session),
      if (showDirectUid) _UidDirectNavEntry(directUid),
      for (final user in _remoteUsers) _RemoteUserNavEntry(user),
    ];
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) =>
      _handleKey(event) ? KeyEventResult.handled : KeyEventResult.ignored;

  bool _handleHardwareKey(KeyEvent event) {
    if (FocusManager.instance.primaryFocus != null) return false;
    return _handleKey(event);
  }

  bool _handleKey(KeyEvent event) {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    final composing = _searchCtrl.value.composing;
    if (_searchFocus.hasFocus && composing.isValid && !composing.isCollapsed) {
      return false;
    }

    final key = event.logicalKey;
    final ctrlOrMeta =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrlOrMeta &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isShiftPressed &&
        key == LogicalKeyboardKey.keyF) {
      if (event is KeyDownEvent) {
        _openSearch();
      }
      return true;
    }

    if (!_searchOpen) return false;

    final primaryWidget = FocusManager.instance.primaryFocus?.context?.widget;
    final anotherEditableFocused =
        !_searchFocus.hasFocus && primaryWidget is EditableText;

    if (key == LogicalKeyboardKey.escape) {
      if (!_searchFocus.hasFocus && anotherEditableFocused) return false;
      if (event is KeyDownEvent) {
        switch (resolveWhisperSearchEscape(
          searchOpen: _searchOpen,
          query: _searchCtrl.text,
        )) {
          case WhisperEscOutcome.clearedText:
            _clearSearchText();
          case WhisperEscOutcome.closedSearch:
            _closeSearch();
          case WhisperEscOutcome.ignored:
            break;
        }
      }
      return true;
    }

    if (!_searchFocus.hasFocus) return false;

    final allSessions =
        ref.read(whisperSessionsProvider).asData?.value.sessions ?? const [];
    final query = _searchCtrl.text.trim();
    final filtered = filterWhisperSessions(allSessions, query);
    final entries = query.isEmpty
        ? const <_SearchNavEntry>[]
        : _buildNavEntries(allSessions, filtered, query);

    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (entries.isEmpty) return true;
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        final down = key == LogicalKeyboardKey.arrowDown;
        final next = down
            ? (_highlightedIndex < 0
                  ? 0
                  : (_highlightedIndex + 1).clamp(0, entries.length - 1))
            : (_highlightedIndex <= 0
                  ? entries.length - 1
                  : _highlightedIndex - 1);
        setState(() => _highlightedIndex = next);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final targetCtx = _highlightedRowKey.currentContext;
          if (targetCtx != null && mounted) {
            unawaited(
              Scrollable.ensureVisible(
                targetCtx,
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                alignmentPolicy: down
                    ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                    : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
              ),
            );
          }
        });
      }
      return true;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        if (entries.isNotEmpty) {
          final idx =
              (_highlightedIndex >= 0 && _highlightedIndex < entries.length)
              ? _highlightedIndex
              : 0;
          _activateNavEntry(entries[idx], allSessions);
        } else if (query.length >= 2 &&
            !_remoteSearching &&
            _remoteSearchedQuery != query) {
          unawaited(_executeRemoteSearch(query));
        }
      }
      return true;
    }

    return false;
  }

  void _activateNavEntry(
    _SearchNavEntry entry,
    List<WhisperSession> allSessions,
  ) {
    switch (entry) {
      case _LocalSearchNavEntry(:final session):
        widget.onSelect(session);
      case _UidDirectNavEntry(:final uid):
        unawaited(_openByUid(uid, allSessions));
      case _RemoteUserNavEntry(:final user):
        _openRemoteUser(user, allSessions);
    }
  }

  void _openRemoteUser(
    ProfileUserSearchItem user,
    List<WhisperSession> allSessions,
  ) {
    for (final session in allSessions) {
      if (session.talkerId == user.mid) {
        widget.onSelect(session);
        return;
      }
    }
    final created = WhisperSession(
      talkerId: user.mid,
      sessionType: 1,
      sessionTimestamp: DateTime.now(),
      accountName: user.name,
      accountAvatar: user.face,
      peer: WhisperPeerProfile(
        mid: user.mid,
        name: user.name,
        avatarUrl: user.face,
        sign: user.sign,
      ),
    );
    widget.onSelect(created, initiated: true);
  }

  Future<void> _openByUid(int uid, List<WhisperSession> allSessions) async {
    for (final session in allSessions) {
      if (session.talkerId == uid) {
        widget.onSelect(session);
        return;
      }
    }
    if (_openingUid == uid) return;
    setState(() => _openingUid = uid);

    WhisperPeerProfile? profile;
    try {
      final service = await ref.read(messageServiceProvider.future);
      profile = await service.fetchWhisperPeer(uid);
    } catch (_) {
      profile = null;
    }

    if (!mounted) return;
    setState(() => _openingUid = null);

    final session = WhisperSession(
      talkerId: uid,
      sessionType: 1,
      sessionTimestamp: DateTime.now(),
      accountName: profile?.name ?? 'UID $uid',
      accountAvatar: profile?.avatarUrl ?? '',
      peer: profile,
    );
    widget.onSelect(session, initiated: true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08);
    final asyncSessions = ref.watch(whisperSessionsProvider);
    final loading =
        asyncSessions.isLoading ||
        (asyncSessions.asData?.value.refreshing ?? false);
    final activeSelected = widget.selectedSession;

    return Column(
      key: const Key('whisper-sessions-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('whisper-sessions-header'),
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: hairline)),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            reverseDuration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutCubic,
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: child),
            child: _searchOpen
                ? _buildSearchHeader(cs)
                : _buildNormalHeader(cs, loading, activeSelected),
          ),
        ),
        Expanded(
          child: asyncSessions.when(
            loading: () => const Center(child: PiliLoader.page(size: 24)),
            error: (err, _) => ContentState(
              icon: Icons.cloud_off_rounded,
              title: '私信列表加载失败',
              description: err.toString(),
              action: FilledButton.tonal(
                onPressed: () =>
                    ref.read(whisperSessionsProvider.notifier).refresh(),
                child: const Text('重试'),
              ),
            ),
            data: (data) => _buildBody(context, cs, data, activeSelected),
          ),
        ),
      ],
    );
  }

  Widget _buildNormalHeader(
    ColorScheme cs,
    bool loading,
    WhisperSession? activeSelected,
  ) {
    return Padding(
      key: const ValueKey('whisper-header-normal'),
      padding: const EdgeInsets.only(left: 6, right: 2),
      child: Row(
        children: [
        Expanded(
          child: Text(
            '我的私信',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 8),
        _HeaderConnectedIconButton(
          key: const Key('whisper-search-toggle'),
          icon: Icons.search_rounded,
          tooltip: '搜索会话或用户 (Ctrl+F)',
          restRadius: const BorderRadius.horizontal(
            left: Radius.circular(16),
            right: Radius.circular(6),
          ),
          hoverRadius: const BorderRadius.horizontal(
            left: Radius.circular(16),
            right: Radius.circular(11),
          ),
          onPressed: _openSearch,
        ),
        const SizedBox(width: 3),
        KiramiRefreshButton(
          loading: loading,
          label: null,
          iconSize: 15,
          buttonSize: 32,
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(6),
            right: Radius.circular(16),
          ),
          hoverBorderRadius: const BorderRadius.horizontal(
            left: Radius.circular(11),
            right: Radius.circular(16),
          ),
          tooltip: '刷新私信',
          onPressed: loading
              ? null
              : () {
                  unawaited(ref.read(whisperSessionsProvider.notifier).refresh());
                  if (activeSelected != null) {
                    unawaited(
                      ref
                          .read(
                            whisperChatProvider((
                              talkerId: activeSelected.talkerId,
                              sessionType: activeSelected.sessionType,
                            )).notifier,
                          )
                          .pollLatest(),
                    );
                  }
                },
        ),
        ],
      ),
    );
  }

  Widget _buildSearchHeader(ColorScheme cs) {
    final hasText = _searchCtrl.text.isNotEmpty;
    return Center(
      key: const ValueKey('whisper-header-search'),
      child: BiliTextField(
        key: const Key('whisper-search-box'),
        fieldKey: const Key('whisper-search-input'),
        hintKey: const Key('whisper-search-hint'),
        controller: _searchCtrl,
        focusNode: _searchFocus,
        hintText: '搜索会话、昵称或 UID',
        height: 34,
        fontSize: 12.5,
        borderRadius: BorderRadius.circular(17),
        focusedBorderRadius: BorderRadius.circular(12),
        fillColor: cs.surfaceContainerHigh,
        borderColor: Colors.transparent,
        focusedBorderColor: cs.primary,
        focusedBorderWidth: 1.5,
        padding: const EdgeInsets.only(left: 10, right: 4),
        autofocus: true,
        textInputAction: TextInputAction.search,
        cursorColor: cs.primary,
        hintColor: cs.onSurfaceVariant.withValues(alpha: 0.72),
        prefix: Icon(
          Icons.search_rounded,
          size: 15,
          color: _searchFocused ? cs.primary : cs.onSurfaceVariant,
        ),
        suffix: _SearchClearCloseButton(
          key: const Key('whisper-search-clear-or-close'),
          tooltip: hasText ? '清空搜索 (Esc)' : '关闭搜索 (Esc)',
          onPressed: hasText ? _clearSearchText : _closeSearch,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme cs,
    WhisperSessionsState data,
    WhisperSession? activeSelected,
  ) {
    final query = _searchCtrl.text.trim();
    if (_searchOpen && query.isNotEmpty) {
      return _buildSearchBody(cs, data.sessions, query, activeSelected);
    }

    if (data.sessions.isEmpty) {
      return const ContentState(
        icon: Icons.mail_outline_rounded,
        title: '暂无私信会话',
        description: '收到私信后会显示在这里。',
      );
    }

    final summary = ref.watch(messageUnreadProvider).asData?.value;
    final visibleUnread = data.sessions.fold<int>(
      0,
      (sum, item) => sum + item.unreadCount,
    );
    final hiddenUnread = summary != null && summary.whisper > visibleUnread
        ? summary.whisper - visibleUnread
        : 0;

    return Column(
      children: [
        if (hiddenUnread > 0 && summary != null)
          _HiddenUnreadHintBanner(
            hiddenCount: hiddenUnread,
            summary: summary,
            hasMore: data.hasMore,
            loadingMore: data.loadingMore,
            onLoadMore: () =>
                ref.read(whisperSessionsProvider.notifier).loadMore(),
          ),
        Expanded(
          child: ListView.separated(
            controller: _listScrollCtrl,
            padding: const EdgeInsets.all(8),
            itemCount: data.sessions.length + (data.hasMore ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: 3),
            itemBuilder: (context, index) {
              if (index == data.sessions.length) {
                return Center(
                  child: TextButton(
                    onPressed: data.loadingMore
                        ? null
                        : () => ref
                              .read(whisperSessionsProvider.notifier)
                              .loadMore(),
                    child: Text(data.loadingMore ? '加载中...' : '加载更多会话'),
                  ),
                );
              }
              final session = data.sessions[index];
              return _SessionTile(
                session: session,
                selected: session.talkerId == activeSelected?.talkerId,
                onTap: () => widget.onSelect(session),
                onRemove: () => unawaited(widget.onRemove(session)),
                onMarkRead: session.unreadCount > 0
                    ? () => unawaited(
                        ref
                            .read(whisperSessionsProvider.notifier)
                            .markSessionRead(session.talkerId),
                      )
                    : null,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBody(
    ColorScheme cs,
    List<WhisperSession> allSessions,
    String query,
    WhisperSession? activeSelected,
  ) {
    final filtered = filterWhisperSessions(allSessions, query);
    final directUid = parseDirectWhisperUid(query);
    final showDirectUid =
        directUid != null && !allSessions.any((s) => s.talkerId == directUid);
    final navEntries = _buildNavEntries(allSessions, filtered, query);
    final highlightedEntry =
        (_highlightedIndex >= 0 && _highlightedIndex < navEntries.length)
        ? navEntries[_highlightedIndex]
        : null;

    final canShowManualRemotePill =
        filtered.isNotEmpty &&
        query.length >= 2 &&
        !_remoteSearching &&
        _remoteSearchedQuery != query;
    final showRemoteHeader =
        _remoteSearching ||
        _remoteUsers.isNotEmpty ||
        _remoteError != null ||
        (_remoteSearchedQuery == query && filtered.isNotEmpty);

    final waitingDebounce = _remoteDebounce?.isActive ?? false;
    final completelyEmpty =
        filtered.isEmpty &&
        !showDirectUid &&
        !_remoteSearching &&
        !waitingDebounce &&
        _remoteUsers.isEmpty &&
        _remoteError == null &&
        (query.length < 2 || _remoteSearchedQuery == query);

    if (completelyEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            '未找到相关会话或用户',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
        ),
      );
    }

    final rows = <Widget>[];
    for (final session in filtered) {
      final isKbHighlighted =
          highlightedEntry is _LocalSearchNavEntry &&
          highlightedEntry.session.talkerId == session.talkerId;
      rows.add(
        Container(
          key: isKbHighlighted ? _highlightedRowKey : null,
          margin: const EdgeInsets.only(bottom: 3),
          child: _SessionTile(
            session: session,
            selected: session.talkerId == activeSelected?.talkerId,
            keyboardHighlighted: isKbHighlighted,
            highlightQuery: query,
            onTap: () => widget.onSelect(session),
            onRemove: () => unawaited(widget.onRemove(session)),
            onMarkRead: session.unreadCount > 0
                ? () => unawaited(
                    ref
                        .read(whisperSessionsProvider.notifier)
                        .markSessionRead(session.talkerId),
                  )
                : null,
          ),
        ),
      );
    }

    if (showDirectUid) {
      final isKbHighlighted =
          highlightedEntry is _UidDirectNavEntry &&
          highlightedEntry.uid == directUid;
      rows.add(
        Container(
          key: isKbHighlighted ? _highlightedRowKey : null,
          margin: const EdgeInsets.only(bottom: 3),
          child: _UidDirectTile(
            key: Key('whisper-uid-direct-$directUid'),
            uid: directUid,
            loading: _openingUid == directUid,
            keyboardHighlighted: isKbHighlighted,
            onTap: () => unawaited(_openByUid(directUid, allSessions)),
          ),
        ),
      );
    }

    if (canShowManualRemotePill) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _RemoteSearchPill(
              key: const Key('whisper-remote-search-trigger'),
              query: query,
              onTap: () => unawaited(_executeRemoteSearch(query)),
            ),
          ),
        ),
      );
    }

    if (showRemoteHeader) {
      rows.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
          child: Row(
            children: [
              Text(
                '全站用户',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (_remoteSearching) ...[
                const SizedBox(width: 6),
                const PiliLoader.micro(size: 14),
              ],
            ],
          ),
        ),
      );

      if (_remoteError != null) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _remoteError!,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_executeRemoteSearch(query)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                  ),
                  child: const Text('重试', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      } else if (_remoteUsers.isNotEmpty) {
        for (final user in _remoteUsers) {
          final isKbHighlighted =
              highlightedEntry is _RemoteUserNavEntry &&
              highlightedEntry.user.mid == user.mid;
          rows.add(
            Container(
              key: isKbHighlighted ? _highlightedRowKey : null,
              margin: const EdgeInsets.only(bottom: 3),
              child: _RemoteUserTile(
                key: Key('whisper-remote-user-${user.mid}'),
                user: user,
                highlightQuery: query,
                selected: activeSelected?.talkerId == user.mid,
                keyboardHighlighted: isKbHighlighted,
                onTap: () => _openRemoteUser(user, allSessions),
              ),
            ),
          );
        }
      } else if (!_remoteSearching &&
          _remoteSearchedQuery == query &&
          filtered.isNotEmpty) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: Text(
              '未找到更多全站用户',
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurfaceVariant.withValues(alpha: 0.78),
              ),
            ),
          ),
        );
      }
    }

    return ListView.builder(
      controller: _searchScrollCtrl,
      padding: const EdgeInsets.all(8),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
  }
}

class _SessionTile extends StatefulWidget {
  const _SessionTile({
    required this.session,
    required this.selected,
    required this.onTap,
    required this.onRemove,
    this.onMarkRead,
    this.highlightQuery = '',
    this.keyboardHighlighted = false,
  });

  final WhisperSession session;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onRemove;
  final VoidCallback? onMarkRead;
  final String highlightQuery;
  final bool keyboardHighlighted;

  @override
  State<_SessionTile> createState() => _SessionTileState();
}

enum _SessionMenuAction { markRead, remove }

class _SessionTileState extends State<_SessionTile> {
  bool _hover = false;

  Future<void> _showContextMenu(Offset globalPos) async {
    final items = <PiliPopoverMenuItem<_SessionMenuAction>>[
      if (widget.onMarkRead != null)
        const PiliPopoverMenuItem(
          value: _SessionMenuAction.markRead,
          label: '标为已读',
          icon: Icons.done_all_rounded,
        ),
      const PiliPopoverMenuItem(
        value: _SessionMenuAction.remove,
        label: '删除会话',
        icon: Icons.delete_outline_rounded,
      ),
    ];
    final action = await showPiliContextMenu<_SessionMenuAction>(
      context: context,
      globalPosition: globalPos,
      items: items,
      width: 164,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _SessionMenuAction.markRead:
        widget.onMarkRead?.call();
      case _SessionMenuAction.remove:
        widget.onRemove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final bg = selected
        ? Color.alphaBlend(
            cs.primary.withValues(alpha: 0.12),
            cs.surfaceContainer,
          )
        : widget.keyboardHighlighted
        ? cs.onSurface.withValues(alpha: 0.08)
        : _hover
        ? cs.onSurface.withValues(alpha: 0.05)
        : Colors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (details) =>
            unawaited(_showContextMenu(details.globalPosition)),
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          padding: const EdgeInsets.fromLTRB(0, 9, 10, 9),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: selected ? kCurveSpring : kCurveM3,
                width: 3,
                height: selected ? 20 : 0,
                decoration: BoxDecoration(
                  color: selected ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
              const SizedBox(width: 8),
              _AvatarCircle(
                url: widget.session.displayAvatar,
                name: widget.session.displayTitle,
                size: 38,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _HighlightedText(
                            text: widget.session.displayTitle,
                            query: widget.highlightQuery,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                            highlightColor: cs.primary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (_hover)
                          Tooltip(
                            message: '删除会话',
                            child: GestureDetector(
                              key: Key(
                                'whisper-session-delete-${widget.session.talkerId}',
                              ),
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onRemove,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 1,
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 14,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          )
                        else
                          Text(
                            _shortClock(widget.session.sessionTimestamp),
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: _HighlightedText(
                            text: widget.session.previewText,
                            query: widget.highlightQuery,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                            highlightColor: cs.primary,
                          ),
                        ),
                        if (widget.session.unreadCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            constraints: const BoxConstraints(minWidth: 18),
                            height: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              widget.session.unreadCount > 99
                                  ? '99+'
                                  : '${widget.session.unreadCount}',
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1,
                                fontWeight: FontWeight.w600,
                                color: cs.onPrimary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WhisperConversationPane extends ConsumerStatefulWidget {
  const _WhisperConversationPane({
    required this.session,
    required this.showBack,
    required this.onBack,
  });

  final WhisperSession session;
  final bool showBack;
  final VoidCallback onBack;

  @override
  ConsumerState<_WhisperConversationPane> createState() =>
      _WhisperConversationPaneState();
}

class _WhisperConversationPaneState
    extends ConsumerState<_WhisperConversationPane> {
  final _inputCtrl = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollCtrl = ScrollController();
  bool _inputFocused = false;
  bool _sendPressed = false;

  WhisperChatKey get _chatKey => (
    talkerId: widget.session.talkerId,
    sessionType: widget.session.sessionType,
  );

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (mounted) setState(() => _inputFocused = _focusNode.hasFocus);
    });
    _inputCtrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _focusNode.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    final selfMid = ref.read(accountProvider).asData?.value?.mid;
    // Clear immediately and let the controller insert an optimistic pending
    // bubble synchronously before its first await. The composer stays usable
    // so multiple messages can be sent back-to-back.
    _inputCtrl.clear();
    _focusNode.requestFocus();
    final future = ref
        .read(whisperChatProvider(_chatKey).notifier)
        .sendText(text, senderUid: selfMid, fallbackSession: widget.session);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToBottom();
    });
    final ok = await future;
    if (!mounted) return;
    if (!ok && _inputCtrl.text.trim().isEmpty) {
      _inputCtrl.text = text;
      _focusNode.requestFocus();
    }
  }

  Future<void> _recallMessage(WhisperMessage message) async {
    final selfMid = ref.read(accountProvider).asData?.value?.mid;
    try {
      await ref
          .read(whisperChatProvider(_chatKey).notifier)
          .recallMessage(message, senderUid: selfMid);
      if (mounted) PiliToast.show(context, '已撤回消息');
    } catch (err) {
      if (mounted) PiliToast.show(context, '撤回失败：$err');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08);
    final selfMid = ref.watch(accountProvider).asData?.value?.mid ?? 0;
    final asyncChat = ref.watch(whisperChatProvider(_chatKey));
    final hasInput = _inputCtrl.text.trim().isNotEmpty;
    final sending = asyncChat.asData?.value.sending ?? false;
    final canSend = hasInput;
    final sendError = asyncChat.asData?.value.sendError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('whisper-chat-header'),
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: hairline)),
          ),
          child: Row(
            children: [
              if (widget.showBack) ...[
                IconButton(
                  tooltip: '返回会话列表',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back_rounded, size: 19),
                ),
                const SizedBox(width: 4),
              ],
              _AvatarCircle(
                url: widget.session.displayAvatar,
                name: widget.session.displayTitle,
                size: 32,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.session.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if ((widget.session.peer?.sign ?? '').isNotEmpty)
                      Text(
                        widget.session.peer!.sign,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.session.sessionType == 1 &&
                  widget.session.talkerId > 0)
                TextButton.icon(
                  onPressed: () => context.push(
                    '/profile?mid=${widget.session.talkerId}'
                    '&name=${Uri.encodeQueryComponent(widget.session.displayTitle)}'
                    '&face=${Uri.encodeQueryComponent(widget.session.displayAvatar)}',
                  ),
                  icon: const Icon(Icons.person_outline_rounded, size: 16),
                  label: const Text('主页', style: TextStyle(fontSize: 12.5)),
                ),
            ],
          ),
        ),
        Expanded(
          child: asyncChat.when(
            loading: () => const Center(child: PiliLoader.page(size: 26)),
            error: (err, _) => ContentState(
              icon: Icons.error_outline_rounded,
              title: '聊天记录加载失败',
              description: err.toString(),
              action: FilledButton.tonal(
                onPressed: () => ref.invalidate(whisperChatProvider(_chatKey)),
                child: const Text('重试'),
              ),
            ),
            data: (chat) {
              if (chat.messages.isEmpty) {
                return const ContentState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: '暂无聊天记录',
                  description: '发送一条消息开始对话吧。',
                );
              }
              return ListView.builder(
                key: const Key('whisper-message-list'),
                controller: _scrollCtrl,
                reverse: true,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                itemCount: chat.messages.length + (chat.hasMore ? 1 : 0),
                itemBuilder: (context, index) {
                  if (chat.hasMore && index == chat.messages.length) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextButton(
                          onPressed: chat.loadingOlder
                              ? null
                              : () => ref
                                    .read(whisperChatProvider(_chatKey).notifier)
                                    .loadOlder(),
                          child: Text(
                            chat.loadingOlder ? '正在加载...' : '加载更早消息',
                          ),
                        ),
                      ),
                    );
                  }
                  final msg =
                      chat.messages[chat.messages.length - 1 - index];
                  final isMine = selfMid > 0 && msg.senderUid == selfMid;
                  return _WhisperBubble(
                    key: ValueKey(
                      msg.clientMsgId.isNotEmpty
                          ? 'whisper-client-${msg.clientMsgId}'
                          : msg.msgKey > 0
                          ? 'whisper-key-${msg.msgKey}'
                          : 'whisper-seq-${msg.msgSeqno}-${msg.timestamp.millisecondsSinceEpoch}',
                    ),
                    message: msg,
                    isMine: isMine,
                    onTapVideo: msg.bvid != null
                        ? () => context.push(
                            '/player?bvid=${Uri.encodeQueryComponent(msg.bvid!)}',
                          )
                        : null,
                    onRecall: (isMine && !msg.isRecalled && msg.msgKey > 0)
                        ? () => unawaited(_recallMessage(msg))
                        : null,
                  );
                },
              );
            },
          ),
        ),
        if (sendError != null)
          Container(
            color: cs.errorContainer.withValues(alpha: 0.65),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
              sendError,
              style: TextStyle(fontSize: 12, color: cs.onErrorContainer),
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            border: Border(top: BorderSide(color: hairline)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: _inputFocused
                        ? cs.surfaceContainerHighest
                        : cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(_inputFocused ? 12 : 16),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(_inputFocused ? 12 : 16),
                    border: Border.all(
                      color: _inputFocused ? cs.primary : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter): () {
                        if (canSend) unawaited(_send());
                      },
                    },
                    child: TextField(
                      key: const Key('whisper-composer-input'),
                      controller: _inputCtrl,
                      focusNode: _focusNode,
                      minLines: 1,
                      maxLines: 4,
                      contextMenuBuilder: buildPiliEditableContextMenu,
                      style: TextStyle(fontSize: 13.5, color: cs.onSurface),
                      decoration: InputDecoration(
                        hintText: '输入私信内容（Enter 发送，Shift+Enter 换行）',
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              MouseRegion(
                cursor: canSend
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  onTapDown: canSend
                      ? (_) => setState(() => _sendPressed = true)
                      : null,
                  onTapUp: canSend
                      ? (_) => setState(() => _sendPressed = false)
                      : null,
                  onTapCancel: () => setState(() => _sendPressed = false),
                  onTap: canSend ? _send : null,
                  child: AnimatedContainer(
                    key: const Key('whisper-send-button'),
                    duration: const Duration(milliseconds: 160),
                    curve: kCurveM3,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: canSend ? cs.primary : cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                        !canSend ? 18 : (_sendPressed ? 12 : 18),
                      ),
                    ),
                    child: Text(
                      !hasInput && sending ? '发送中' : '发送',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: canSend ? cs.onPrimary : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

enum _BubbleMenuAction { copy, copyBvid, recall }

class _WhisperBubble extends ConsumerStatefulWidget {
  const _WhisperBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.onTapVideo,
    this.onRecall,
  });

  final WhisperMessage message;
  final bool isMine;
  final VoidCallback? onTapVideo;
  final VoidCallback? onRecall;

  @override
  ConsumerState<_WhisperBubble> createState() => _WhisperBubbleState();
}

class _WhisperBubbleState extends ConsumerState<_WhisperBubble> {
  bool _hovered = false;
  bool _secondaryDown = false;
  Offset _secondaryPos = Offset.zero;

  String get _copyableText {
    final m = widget.message;
    if (m.isRecalled) return '';
    if (m.msgType == 10 || m.msgType == 13 || m.msgType == 16) {
      final parts = <String>[
        if (m.shareTitle.isNotEmpty) m.shareTitle,
        if (m.shareBody.isNotEmpty) m.shareBody,
      ];
      if (parts.isNotEmpty) return parts.join('\n');
      return m.displayText;
    }
    if (m.msgType == 2 || m.msgType == 6) {
      return m.imageUrl;
    }
    if (m.shareTitle.isNotEmpty || m.bvid != null) {
      final parts = <String>[
        if (m.shareTitle.isNotEmpty) m.shareTitle,
        if (m.shareBody.isNotEmpty) m.shareBody,
        if (m.bvid != null) m.bvid!,
        if (m.shareUri.isNotEmpty && m.shareUri != m.bvid) m.shareUri,
      ];
      if (parts.isNotEmpty) return parts.join('\n');
    }
    return m.displayText;
  }

  bool get _withinRecallWindow {
    if (widget.onRecall == null) return false;
    final age = DateTime.now().difference(widget.message.timestamp);
    return age.inSeconds <= 130;
  }

  Future<void> _copyText(String text, String toastMessage) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) PiliToast.show(context, toastMessage);
  }

  Future<void> _openContextMenu(Offset globalPos) async {
    final m = widget.message;
    final copyText = _copyableText;
    final items = <PiliPopoverMenuItem<_BubbleMenuAction>>[
      if (copyText.isNotEmpty)
        PiliPopoverMenuItem(
          value: _BubbleMenuAction.copy,
          label: (m.msgType == 2 || m.msgType == 6) ? '复制图片链接' : '复制消息',
          icon: Icons.content_copy_rounded,
        ),
      if (m.bvid != null && m.bvid!.isNotEmpty)
        const PiliPopoverMenuItem(
          value: _BubbleMenuAction.copyBvid,
          label: '复制 BV 号',
          icon: Icons.tag_rounded,
        ),
      if (widget.onRecall != null)
        PiliPopoverMenuItem(
          value: _BubbleMenuAction.recall,
          label: _withinRecallWindow ? '撤回消息' : '撤回（已超过 2 分钟）',
          icon: Icons.undo_rounded,
          enabled: _withinRecallWindow,
        ),
    ];
    if (items.isEmpty) return;
    final selected = await showPiliContextMenu<_BubbleMenuAction>(
      context: context,
      globalPosition: globalPos,
      items: items,
      width: 186,
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case _BubbleMenuAction.copy:
        await _copyText(copyText, '已复制消息');
      case _BubbleMenuAction.copyBvid:
        await _copyText(m.bvid ?? '', '已复制 BV 号');
      case _BubbleMenuAction.recall:
        widget.onRecall?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final isMine = widget.isMine;
    final onTapVideo = widget.onTapVideo;
    final cs = Theme.of(context).colorScheme;
    final bubbleColor = message.isRecalled
        ? cs.surfaceContainer
        : isMine
        ? cs.primaryContainer
        : cs.surfaceContainerHigh;
    final textColor = message.isRecalled
        ? cs.onSurfaceVariant
        : isMine
        ? cs.onPrimaryContainer
        : cs.onSurface;

    final radius = BorderRadius.only(
      topLeft: const Radius.circular(16),
      topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(isMine ? 16 : 4),
      bottomRight: Radius.circular(isMine ? 4 : 16),
    );

    final isNoticeCard =
        !message.isRecalled &&
        (message.msgType == 10 ||
            message.msgType == 13 ||
            message.msgType == 16);
    final isVideoOrShareCard =
        !message.isRecalled &&
        !isNoticeCard &&
        message.msgType != 2 &&
        (message.bvid != null || message.shareTitle.isNotEmpty);
    final resolvedCover = isVideoOrShareCard
        ? (message.imageUrl.isNotEmpty
              ? message.imageUrl
              : (message.bvid != null
                    ? (ref
                              .watch(whisperVideoCoverProvider(message.bvid!))
                              .asData
                              ?.value ??
                          '')
                    : ''))
        : message.imageUrl;

    final noticeHttpUri = isNoticeCard ? _safeHttpUri(message.shareUri) : null;
    final hasCardTap = onTapVideo != null || noticeHttpUri != null;
    final copyText = _copyableText;
    final canRecall = _withinRecallWindow;
    final showActions = _hovered && (copyText.isNotEmpty || canRecall);

    final hoverActionStrip = showActions
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canRecall)
                _BubbleMiniAction(
                  key: Key('whisper-msg-recall-${message.msgKey}'),
                  icon: Icons.undo_rounded,
                  tooltip: '撤回消息',
                  onTap: () => widget.onRecall?.call(),
                ),
              if (copyText.isNotEmpty)
                _BubbleMiniAction(
                  key: Key('whisper-msg-copy-${message.msgKey}'),
                  icon: Icons.content_copy_rounded,
                  tooltip: '复制消息',
                  onTap: () => unawaited(_copyText(copyText, '已复制消息')),
                ),
            ],
          )
        : const SizedBox.shrink();

    final bubbleWidget = Listener(
      onPointerDown: (event) {
        if ((event.buttons & kSecondaryMouseButton) != 0) {
          _secondaryDown = true;
          _secondaryPos = event.position;
        }
      },
      onPointerUp: (_) {
        if (_secondaryDown) {
          _secondaryDown = false;
          unawaited(_openContextMenu(_secondaryPos));
        }
      },
      onPointerCancel: (_) => _secondaryDown = false,
      child: MouseRegion(
        cursor: hasCardTap
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap:
              onTapVideo ??
              (noticeHttpUri != null
                  ? () => unawaited(
                      openMessageLink(
                        context,
                        noticeHttpUri.toString(),
                        title: message.shareTitle.isNotEmpty
                            ? message.shareTitle
                            : '消息详情',
                      ),
                    )
                  : null),
          child: Container(
            padding: isVideoOrShareCard
                ? const EdgeInsets.all(10)
                : const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(color: bubbleColor, borderRadius: radius),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.msgType == 2 && message.imageUrl.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: BiliNetworkImage(
                      url: message.imageUrl,
                      width: 180,
                      height: 120,
                      preset: BiliImagePreset.original,
                    ),
                  ),
                ] else if (isNoticeCard) ...[
                  if (resolvedCover.isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: BiliNetworkImage(
                        url: resolvedCover,
                        width: 280,
                        height: 140,
                        preset: BiliImagePreset.videoCover,
                        fallback: const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    message.shareTitle.isNotEmpty
                        ? message.shareTitle
                        : message.displayText,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  if (message.shareBody.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    SelectableText(
                      message.shareBody,
                      contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.48,
                        color: isMine
                            ? textColor.withValues(alpha: 0.92)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ] else if (message.displayText.isNotEmpty &&
                      message.displayText != message.shareTitle) ...[
                    const SizedBox(height: 5),
                    SelectableText(
                      message.displayText,
                      contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.48,
                        color: isMine
                            ? textColor.withValues(alpha: 0.92)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (onTapVideo != null || noticeHttpUri != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          onTapVideo != null
                              ? Icons.play_circle_outline_rounded
                              : Icons.open_in_new_rounded,
                          size: 13,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          onTapVideo != null
                              ? (message.bvid ?? '查看视频')
                              : '查看详情',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: cs.primary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ] else if (isVideoOrShareCard) ...[
                  if (resolvedCover.isNotEmpty || message.bvid != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 280,
                        height: 158,
                        child: Stack(
                          fit: StackFit.expand,
                          alignment: Alignment.center,
                          children: [
                            if (resolvedCover.isNotEmpty)
                              BiliNetworkImage(
                                url: resolvedCover,
                                width: 280,
                                height: 158,
                                preset: BiliImagePreset.videoCover,
                                fallback: Container(
                                  color: cs.surfaceContainerHighest,
                                ),
                              )
                            else
                              Container(
                                color: cs.surfaceContainerHighest,
                                child: Icon(
                                  Icons.smart_display_outlined,
                                  size: 32,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            if (onTapVideo != null)
                              Center(
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.48),
                                    borderRadius: BorderRadius.circular(17),
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    size: 20,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    message.shareTitle.isNotEmpty
                        ? message.shareTitle
                        : message.displayText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                      color: textColor,
                    ),
                  ),
                  if (message.shareAuthor.isNotEmpty || onTapVideo != null) ...[
                    const SizedBox(height: 5),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_circle_outline_rounded,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            [
                              if (message.shareAuthor.isNotEmpty)
                                message.shareAuthor,
                              if (message.bvid != null) message.bvid!,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ] else ...[
                  SelectableText(
                    message.displayText,
                    contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: textColor,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: MouseRegion(
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment:
                isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (isMine && showActions) ...[
                    hoverActionStrip,
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isVideoOrShareCard ? 300 : 460,
                      ),
                      child: bubbleWidget,
                    ),
                  ),
                  if (!isMine && showActions) ...[
                    const SizedBox(width: 4),
                    hoverActionStrip,
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                _shortClock(message.timestamp),
                style: TextStyle(
                  fontSize: 10.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleMiniAction extends StatefulWidget {
  const _BubbleMiniAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_BubbleMiniAction> createState() => _BubbleMiniActionState();
}

class _BubbleMiniActionState extends State<_BubbleMiniAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 24,
            height: 24,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: _hovered
                  ? cs.surfaceContainerHighest
                  : cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(_hovered ? 7 : 12),
            ),
            child: Icon(widget.icon, size: 13, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class _HiddenUnreadHintBanner extends StatelessWidget {
  const _HiddenUnreadHintBanner({
    required this.hiddenCount,
    required this.summary,
    required this.hasMore,
    required this.loadingMore,
    required this.onLoadMore,
  });

  final int hiddenCount;
  final MessageUnreadSummary summary;
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;

  Future<void> _openWebWhisper() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      await Process.start('cmd', [
        '/c',
        'start',
        '',
        'https://message.bilibili.com/#/whisper',
      ], runInShell: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final parts = <String>[
      if (summary.unfollowWhisper > 0) '未关注人 ${summary.unfollowWhisper}',
      if (summary.followWhisper > 0) '关注人 ${summary.followWhisper}',
      if (summary.bizWhisper > 0) '官方推送 ${summary.bizWhisper}',
    ];
    final detail = parts.isNotEmpty
        ? '（${parts.join(" · ")}）'
        : '（可能位于历史/折叠消息中）';

    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          cs.primary.withValues(alpha: 0.08),
          cs.surfaceContainer,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '尚有 $hiddenCount 条未读未在前列$detail',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (hasMore)
                TextButton(
                  onPressed: loadingMore ? null : onLoadMore,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                  ),
                  child: Text(
                    loadingMore ? '查找中...' : '向下查找',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              TextButton(
                onPressed: _openWebWhisper,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 26),
                ),
                child: const Text('打开网页私信', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AvatarCircle extends StatelessWidget {
  const _AvatarCircle({
    required this.url,
    required this.name,
    required this.size,
  });

  final String url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(size / 2),
      ),
      child: Text(
        name.isNotEmpty ? name.characters.first : 'U',
        style: TextStyle(
          fontSize: size * 0.36,
          fontWeight: FontWeight.w600,
          color: cs.onSecondaryContainer,
        ),
      ),
    );

    if (url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size / 2),
      child: BiliNetworkImage(
        url: url,
        width: size,
        height: size,
        preset: BiliImagePreset.avatar,
        fallback: fallback,
      ),
    );
  }
}

String _shortClock(DateTime time) {
  if (time.millisecondsSinceEpoch <= 0) return '';
  final now = DateTime.now();
  if (now.year == time.year && now.month == time.month && now.day == time.day) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
  return '${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}

Uri? _safeHttpUri(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return uri;
}

class _HeaderConnectedIconButton extends StatefulWidget {
  const _HeaderConnectedIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.restRadius,
    required this.hoverRadius,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final BorderRadius restRadius;
  final BorderRadius hoverRadius;
  final VoidCallback onPressed;

  @override
  State<_HeaderConnectedIconButton> createState() =>
      _HeaderConnectedIconButtonState();
}

class _HeaderConnectedIconButtonState extends State<_HeaderConnectedIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = _hover
        ? cs.onSurface.withValues(alpha: 0.11)
        : cs.onSurface.withValues(alpha: 0.06);
    final radius = _hover ? widget.hoverRadius : widget.restRadius;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: kMicroMotion,
            curve: kCurveM3,
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: radius),
            child: Icon(widget.icon, size: 15, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class _SearchClearCloseButton extends StatefulWidget {
  const _SearchClearCloseButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
  });

  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_SearchClearCloseButton> createState() =>
      _SearchClearCloseButtonState();
}

class _SearchClearCloseButtonState extends State<_SearchClearCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: kMicroMotion,
            curve: kCurveM3,
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? cs.onSurface.withValues(alpha: 0.09)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(_hover ? 9 : 13),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 14,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _UidDirectTile extends StatefulWidget {
  const _UidDirectTile({
    super.key,
    required this.uid,
    required this.loading,
    required this.keyboardHighlighted,
    required this.onTap,
  });

  final int uid;
  final bool loading;
  final bool keyboardHighlighted;
  final VoidCallback onTap;

  @override
  State<_UidDirectTile> createState() => _UidDirectTileState();
}

class _UidDirectTileState extends State<_UidDirectTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.keyboardHighlighted
        ? cs.onSurface.withValues(alpha: 0.08)
        : _hover
        ? cs.onSurface.withValues(alpha: 0.05)
        : Colors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Icon(
                  Icons.person_add_alt_1_rounded,
                  size: 16,
                  color: cs.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '向 UID ${widget.uid} 发起私信',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (widget.loading) ...[
                const SizedBox(width: 6),
                const PiliLoader.micro(size: 14),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RemoteSearchPill extends StatefulWidget {
  const _RemoteSearchPill({
    super.key,
    required this.query,
    required this.onTap,
  });

  final String query;
  final VoidCallback onTap;

  @override
  State<_RemoteSearchPill> createState() => _RemoteSearchPillState();
}

class _RemoteSearchPillState extends State<_RemoteSearchPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = _hover
        ? Color.alphaBlend(
            cs.primary.withValues(alpha: 0.08),
            cs.surfaceContainerHigh,
          )
        : cs.surfaceContainerHigh;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(_hover ? 11 : 15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.person_search_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '搜索全站用户「${widget.query}」',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RemoteUserTile extends StatefulWidget {
  const _RemoteUserTile({
    super.key,
    required this.user,
    required this.highlightQuery,
    required this.selected,
    required this.keyboardHighlighted,
    required this.onTap,
  });

  final ProfileUserSearchItem user;
  final String highlightQuery;
  final bool selected;
  final bool keyboardHighlighted;
  final VoidCallback onTap;

  @override
  State<_RemoteUserTile> createState() => _RemoteUserTileState();
}

class _RemoteUserTileState extends State<_RemoteUserTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final bg = selected
        ? Color.alphaBlend(
            cs.primary.withValues(alpha: 0.12),
            cs.surfaceContainer,
          )
        : widget.keyboardHighlighted
        ? cs.onSurface.withValues(alpha: 0.08)
        : _hover
        ? cs.onSurface.withValues(alpha: 0.05)
        : Colors.transparent;
    final displayName = widget.user.name.isNotEmpty
        ? widget.user.name
        : 'UID ${widget.user.mid}';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          padding: const EdgeInsets.fromLTRB(0, 8, 10, 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: selected ? kCurveSpring : kCurveM3,
                width: 3,
                height: selected ? 18 : 0,
                decoration: BoxDecoration(
                  color: selected ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
              const SizedBox(width: 8),
              _AvatarCircle(
                url: widget.user.face,
                name: displayName,
                size: 34,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _HighlightedText(
                      text: displayName,
                      query: widget.highlightQuery,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                      highlightColor: cs.primary,
                    ),
                    const SizedBox(height: 2),
                    _HighlightedText(
                      text: 'UID ${widget.user.mid}',
                      query: widget.highlightQuery,
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      highlightColor: cs.primary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.query,
    required this.style,
    required this.highlightColor,
  });

  final String text;
  final String query;
  final TextStyle style;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty || text.isEmpty) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }

    final lower = text.toLowerCase();
    var cursor = 0;
    final spans = <TextSpan>[];
    while (cursor < text.length) {
      final hit = lower.indexOf(needle, cursor);
      if (hit < 0) {
        spans.add(TextSpan(text: text.substring(cursor)));
        break;
      }
      if (hit > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, hit)));
      }
      final end = (hit + needle.length).clamp(0, text.length);
      spans.add(
        TextSpan(
          text: text.substring(hit, end),
          style: style.copyWith(
            color: highlightColor,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
      cursor = end;
    }

    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
