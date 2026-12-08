import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/search/search_direct.dart';
import '../../core/widgets/pili_context_menu.dart';
import '../../core/widgets/pili_popover_menu.dart';
import '../../core/widgets/pili_text_context_menu.dart';
import '../../models/global_search.dart';
import '../../models/search_items.dart';
import '../../providers/global_search_provider.dart';
import 'bili_highlight_text.dart';
import 'bili_motion.dart';
import 'kirami_micro_loader.dart';
import 'search_semantic_colors.dart';

/// The single global search entry in the title bar.
///
/// It is deliberately paired with [GlobalSearchController]: the controller owns
/// the text/focus/suggestions/history, this widget only renders and forwards
/// user actions. The popup is 100% as wide as the field even while the field
/// springs open.
class GlobalOmnibox extends ConsumerStatefulWidget {
  const GlobalOmnibox({
    super.key,
    required this.compact,
    required this.onSearch,
    required this.onDirect,
    required this.onVodSearch,
    this.onScopeChanged,
  });

  final bool compact;
  final ValueChanged<String> onSearch;
  final ValueChanged<SearchDirectTarget> onDirect;
  final ValueChanged<String> onVodSearch;
  final ValueChanged<SearchScope>? onScopeChanged;

  @override
  ConsumerState<GlobalOmnibox> createState() => _GlobalOmniboxState();
}

class _GlobalOmniboxState extends ConsumerState<GlobalOmnibox>
    with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  final _scopeKey = GlobalKey();
  final Object _tapGroup = Object();
  final _selectedNotifier = ValueNotifier<int>(-1);
  late final AnimationController _overlayController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
  );
  late final Animation<double> _overlayFade = CurvedAnimation(
    parent: _overlayController,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _overlaySlide = Tween<Offset>(
    begin: const Offset(0, -0.04),
    end: Offset.zero,
  ).animate(_overlayFade);

  GlobalSearchController? _controller;
  Timer? _hideTimer;
  int _overlayEpoch = 0;
  bool _focused = false;
  bool _scopeOpen = false;
  double _overlayWidth = 552;

  GlobalSearchController get _search =>
      _controller ?? ref.read(globalSearchProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Early key handler intercepts arrow keys before EditableText's default
    // shortcuts so navigating suggestions never moves the text caret.
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    _bind(ref.read(globalSearchProvider.notifier));
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    _hideTimer?.cancel();
    _overlayController.dispose();
    _selectedNotifier.dispose();
    _unbind();
    super.dispose();
  }

  void _bind(GlobalSearchController controller) {
    if (identical(_controller, controller)) return;
    _unbind();
    _controller = controller;
    controller.textController.addListener(_onTextChanged);
    controller.focusNode.addListener(_onFocusChanged);
    controller.suggestions.addListener(_onSuggestionsChanged);
    _focused = controller.focusNode.hasFocus;
  }

  void _unbind() {
    final controller = _controller;
    if (controller == null) return;
    controller.textController.removeListener(_onTextChanged);
    controller.focusNode.removeListener(_onFocusChanged);
    controller.suggestions.removeListener(_onSuggestionsChanged);
    _controller = null;
  }

  void _onTextChanged() {
    final controller = _search;
    if (!identical(controller, _controller)) _bind(controller);
    _selectedNotifier.value = -1;
    if (!_focused) return;
    _showOverlay();
  }

  void _onSuggestionsChanged() {
    if (!_focused) return;
    final current = _selectedNotifier.value;
    final entries = _inputEntries.length;
    if (entries == 0 || current >= entries) {
      _selectedNotifier.value = -1;
    }
    _showOverlay();
  }

  void _onFocusChanged() {
    final focused = _search.focusNode.hasFocus;
    if (focused == _focused) return;
    setState(() => _focused = focused);
    if (focused) {
      _selectedNotifier.value = -1;
      _showOverlay();
    } else {
      _hideTimer?.cancel();
      _hideTimer = Timer(const Duration(milliseconds: 120), () {
        if (mounted && !_search.focusNode.hasFocus) _hideOverlay();
      });
    }
  }

  List<_OmniEntry> get _inputEntries {
    final text = _search.textController.text.trim();
    final direct = SearchDirectTarget.parse(text);
    final suggestions = _search.suggestions.value.take(6);
    return [
      if (direct != null) _OmniEntry.direct(direct),
      for (final suggestion in suggestions) _OmniEntry.suggestion(suggestion),
    ];
  }

  void _showOverlay() {
    if (!mounted || !_search.focusNode.hasFocus) return;
    _overlayEpoch++;
    if (_portal.isShowing) {
      // Forward even when the previous hide is still reversing, otherwise a
      // quick refocus can leave the portal mounted at opacity 0.
      _overlayController.forward();
      return;
    }
    _overlayController.value = 0;
    _portal.show();
    // Let the frame that activates the Windows IME finish before starting the
    // entrance animation; otherwise the first tick is swallowed by the IME.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _portal.isShowing && _search.focusNode.hasFocus) {
        _overlayController.forward();
      }
    });
  }

  void _hideOverlay({bool hideWhenFocused = false}) {
    _hideTimer?.cancel();
    _selectedNotifier.value = -1;
    if (!_portal.isShowing) return;
    final epoch = ++_overlayEpoch;
    _overlayController.stop();
    _overlayController.reverse().whenComplete(() {
      if (!mounted || epoch != _overlayEpoch) return;
      if (_portal.isShowing &&
          (hideWhenFocused || !_search.focusNode.hasFocus)) {
        _portal.hide();
      }
    });
  }

  void _submitCurrent() {
    final controller = _search;
    final composing = controller.textController.value.composing;
    if (composing.isValid && !composing.isCollapsed) return;
    final entries = _inputEntries;
    final selected = _selectedNotifier.value;
    if (selected >= 0 && selected < entries.length) {
      final entry = entries[selected];
      _dispatch(entry);
      return;
    }
    final text = controller.textController.text.trim();
    if (text.isEmpty) {
      widget.onSearch('');
      _finishSubmit();
      return;
    }
    final direct = SearchDirectTarget.parse(text);
    if (direct != null) {
      widget.onDirect(direct);
    } else {
      widget.onSearch(text);
    }
    _finishSubmit();
  }

  void _submitTerm(String term) {
    final text = term.trim();
    if (text.isEmpty) return;
    _search.textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onSearch(text);
    _finishSubmit();
  }

  void _dispatch(_OmniEntry entry) {
    final direct = entry.direct;
    if (direct != null) {
      widget.onDirect(direct);
    } else {
      final term = entry.suggestion!.term;
      _search.textController.value = TextEditingValue(
        text: term,
        selection: TextSelection.collapsed(offset: term.length),
      );
      widget.onSearch(term);
    }
    _finishSubmit();
  }

  void _finishSubmit() {
    _hideOverlay();
    _search.focusNode.unfocus();
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) {
    if (!_focused || _scopeOpen) return KeyEventResult.ignored;
    final down = event is KeyDownEvent;
    final repeat = event is KeyRepeatEvent;
    if (!down && !repeat) return KeyEventResult.ignored;
    final composing = _search.textController.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (down && _portal.isShowing) {
        _hideOverlay(hideWhenFocused: true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (down) _submitCurrent();
      return KeyEventResult.handled;
    }
    if (!_portal.isShowing) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final entries = _inputEntries;
      if (entries.isEmpty) return KeyEventResult.handled;
      final current = _selectedNotifier.value;
      if (key == LogicalKeyboardKey.arrowDown) {
        _selectedNotifier.value = current < 0
            ? 0
            : (current + 1).clamp(0, entries.length - 1);
      } else {
        if (current < 0) {
          _selectedNotifier.value = entries.length - 1;
        } else if (current == 0) {
          _selectedNotifier.value = -1;
        } else {
          _selectedNotifier.value = (current - 1).clamp(0, entries.length - 1);
        }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _openScopeMenu() async {
    if (_scopeOpen) return;
    final box = _scopeKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    setState(() => _scopeOpen = true);
    final position = box.localToGlobal(Offset(0, box.size.height + 6));
    final selected = await showPiliContextMenu<SearchScope>(
      context: context,
      globalPosition: position,
      width: 168,
      items: [
        for (final scope in SearchScope.values)
          PiliPopoverMenuItem<SearchScope>(
            value: scope,
            label: _scopeLabel(scope),
            selected: ref.read(globalSearchProvider).scope == scope,
          ),
      ],
    );
    if (!mounted) return;
    setState(() => _scopeOpen = false);
    if (selected == null) return;
    _search.selectScope(selected);
    widget.onScopeChanged?.call(selected);
  }

  String _scopeLabel(SearchScope scope) => switch (scope) {
    SearchScope.all => '全站',
    SearchScope.bangumi => '番剧',
    SearchScope.ft => '影视',
    SearchScope.vod => '片源直搜',
    SearchScope.live => '直播',
  };

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(globalSearchProvider.notifier);
    if (!identical(controller, _controller)) {
      _bind(controller);
    }
    final scope = ref.watch(
      globalSearchProvider.select((state) => state.scope),
    );
    final cs = Theme.of(context).colorScheme;
    final focused = _focused;
    return ConstrainedBox(
      key: const Key('omnibox-shell'),
      constraints: BoxConstraints(
        maxWidth: widget.compact ? double.infinity : 552,
      ),
      child: SizedBox(
        height: 36,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The shell is laid out at the expanded width from the first
            // frame. Focus only animates the childless background layer, so
            // the TextField and the title-bar Row never reflow.
            _overlayWidth = constraints.maxWidth;
            return RepaintBoundary(
              child: OverlayPortal(
                controller: _portal,
                overlayChildBuilder: (context) =>
                    ValueListenableBuilder<int>(
                      valueListenable: _selectedNotifier,
                      builder: (context, selected, _) => ExcludeFocus(
                        child: TapRegion(
                          groupId: _tapGroup,
                          child: TextFieldTapRegion(
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: CompositedTransformFollower(
                                link: _link,
                                offset: const Offset(0, 6),
                                targetAnchor: Alignment.bottomLeft,
                                followerAnchor: Alignment.topLeft,
                                showWhenUnlinked: false,
                                child: RepaintBoundary(
                                  child: FadeTransition(
                                    opacity: _overlayFade,
                                    child: SlideTransition(
                                      position: _overlaySlide,
                                      child: SizedBox(
                                        width: _overlayWidth,
                                        child: _overlay(context, selected),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                child: TapRegion(
                  groupId: _tapGroup,
                  onTapOutside: (_) {
                    _hideOverlay();
                    _search.focusNode.unfocus();
                  },
                  child: CompositedTransformTarget(
                    link: _link,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          left: focused ? 0 : 14,
                          right: focused ? 0 : 14,
                          top: 0,
                          bottom: 0,
                          child: AnimatedContainer(
                            key: const Key('search-frame'),
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            decoration: BoxDecoration(
                              color: focused
                                  ? cs.surfaceContainerHigh
                                  : cs.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(
                                focused ? 14 : 18,
                              ),
                              border: Border.all(
                                color: focused
                                    ? cs.primary.withValues(alpha: 0.42)
                                    : Colors.transparent,
                                width: 1,
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                            ),
                            child: Row(
                              children: [
                                _ScopeCapsule(
                                  key: _scopeKey,
                                  label: _scopeLabel(scope),
                                  open: _scopeOpen,
                                  onTap: _openScopeMenu,
                                ),
                                Container(
                                  width: 1,
                                  height: 14,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  color: cs.onSurface.withValues(alpha: 0.10),
                                ),
                                Expanded(child: _field(cs)),
                                const SizedBox(width: 2),
                                _suffix(cs),
                                const SizedBox(width: 4),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _field(ColorScheme cs) {
    const strutStyle = StrutStyle(
      fontSize: 13,
      height: 1.2,
      leading: 0,
      forceStrutHeight: true,
    );
    final style = TextStyle(
      fontSize: 13,
      height: 1.2,
      fontWeight: FontWeight.w400,
      color: cs.onSurface,
      leadingDistribution: TextLeadingDistribution.even,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (!_search.focusNode.hasFocus) {
          _search.focusNode.requestFocus();
        }
        _showOverlay();
      },
      child: SizedBox(
        height: double.infinity,
        child: Align(
          alignment: Alignment.centerLeft,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _search.textController,
            child: TextField(
              key: const Key('global-search'),
              controller: _search.textController,
              focusNode: _search.focusNode,
              maxLines: 1,
              style: style,
              strutStyle: strutStyle,
              textAlignVertical: TextAlignVertical.center,
              cursorHeight: 13 * 1.15,
              cursorWidth: 1.6,
              cursorColor: cs.primary,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitCurrent(),
              onTap: _showOverlay,
              // Null decoration avoids InputDecorator sinking CJK glyphs on Windows.
              decoration: null,
              contextMenuBuilder: (ctx, state) => TapRegion(
                groupId: _tapGroup,
                child: buildPiliEditableContextMenu(ctx, state),
              ),
            ),
            builder: (context, value, child) {
              return Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Offstage(
                    offstage: value.text.isNotEmpty,
                    child: IgnorePointer(
                      child: Text(
                        '搜索视频、番剧、影视、片源或输入 BV / 链接...',
                        key: const Key('global-search-hint'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        strutStyle: strutStyle,
                        style: style.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.76),
                        ),
                      ),
                    ),
                  ),
                  child!,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _suffix(ColorScheme cs) {
    return SizedBox(
      key: const Key('omnibox-suffix'),
      width: 48,
      height: 24,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _search.textController,
        builder: (context, value, _) {
          final hasText = value.text.isNotEmpty;
          final showKey = !_focused && !hasText;
          final showClear = hasText;
          return Stack(
            alignment: Alignment.centerRight,
            children: [
              IgnorePointer(
                ignoring: !showKey,
                child: AnimatedOpacity(
                  key: const ValueKey('omnibox-ctrl-k-layer'),
                  opacity: showKey ? 1 : 0,
                  duration: const Duration(milliseconds: 140),
                  curve: kCurveM3,
                  child: AnimatedScale(
                    scale: showKey ? 1 : 0.9,
                    duration: const Duration(milliseconds: 140),
                    curve: kCurveM3,
                    child: const _CtrlKHint(key: ValueKey('omnibox-ctrl-k')),
                  ),
                ),
              ),
              IgnorePointer(
                ignoring: !showClear,
                child: AnimatedOpacity(
                  key: const ValueKey('omnibox-clear-layer'),
                  opacity: showClear ? 1 : 0,
                  duration: const Duration(milliseconds: 140),
                  curve: kCurveM3,
                  child: AnimatedScale(
                    scale: showClear ? 1 : 0.9,
                    duration: const Duration(milliseconds: 140),
                    curve: kCurveM3,
                    child: Tooltip(
                      message: '清空搜索',
                      child: _ClearButton(
                        key: const ValueKey('omnibox-clear'),
                        onTap: () {
                          _search.textController.clear();
                          _search.focusNode.requestFocus();
                          _showOverlay();
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _overlay(BuildContext context, int selected) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _search.textController,
      builder: (context, value, _) {
        final text = value.text.trim();
        final content = text.isEmpty
            ? _historyPanel(context)
            : _inputPanel(context, text, selected);
        return Material(
          color: Colors.transparent,
          child: Container(
            key: const Key('global-search-overlay'),
            constraints: const BoxConstraints(maxHeight: 380),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.22),
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: content,
            ),
          ),
        );
      },
    );
  }

  Widget _historyPanel(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<List<String>>(
      valueListenable: _search.history,
      builder: (context, history, _) {
        return Column(
          key: const Key('omnibox-history-panel'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 2, 8),
              child: Row(
                children: [
                  Text(
                    '最近搜索',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  if (history.isNotEmpty)
                    _OverlayTextAction(
                      label: '清空',
                      onTap: _search.clearHistory,
                    ),
                ],
              ),
            ),
            if (history.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 14),
                child: Text(
                  '输入关键词，搜索视频、番剧、影视、片源或直达链接',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final term in history.take(10))
                      _HistoryChip(
                        key: ValueKey('omnibox-history-$term'),
                        term: term,
                        onTap: () => _submitTerm(term),
                        onRemove: () => _search.removeHistory(term),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _inputPanel(BuildContext context, String text, int selected) {
    final cs = Theme.of(context).colorScheme;
    final direct = SearchDirectTarget.parse(text);
    return ValueListenableBuilder<List<SearchSuggestion>>(
      valueListenable: _search.suggestions,
      builder: (context, suggestions, _) {
        final items = suggestions.take(6).toList(growable: false);
        final entries = _inputEntries;
        final effectiveSelected = selected >= 0 && selected < entries.length
            ? selected
            : -1;
        return Column(
          key: const Key('omnibox-input-panel'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (direct != null)
              _OmniRow(
                key: const Key('omnibox-direct'),
                selected: effectiveSelected == 0,
                icon: Icons.bolt_rounded,
                accent: true,
                label: direct.label,
                onTap: () => _dispatch(_OmniEntry.direct(direct)),
              ),
            if (items.isEmpty && direct == null)
              ValueListenableBuilder<bool>(
                valueListenable: _search.suggestionsLoading,
                builder: (context, loading, _) => Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  child: Row(
                    children: [
                      if (loading) ...[
                        const KiramiMicroLoader(size: 14),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          loading ? '正在联想…' : '按 Enter 搜索 “$text”',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              for (var index = 0; index < items.length; index++)
                _OmniRow(
                  key: ValueKey('omnibox-suggestion-$index'),
                  selected:
                      effectiveSelected == (direct != null ? index + 1 : index),
                  icon: Icons.search_rounded,
                  label: items[index].label,
                  highlight: true,
                  onTap: () => _dispatch(_OmniEntry.suggestion(items[index])),
                ),
            const SizedBox(height: 6),
            _VodEntry(
              key: const Key('omnibox-vod-entry'),
              keyword: text,
              onTap: () {
                widget.onVodSearch(text);
                _finishSubmit();
              },
            ),
          ],
        );
      },
    );
  }
}

class _OmniEntry {
  const _OmniEntry._({this.direct, this.suggestion});

  factory _OmniEntry.direct(SearchDirectTarget target) =>
      _OmniEntry._(direct: target);
  factory _OmniEntry.suggestion(SearchSuggestion suggestion) =>
      _OmniEntry._(suggestion: suggestion);

  final SearchDirectTarget? direct;
  final SearchSuggestion? suggestion;
}

class _ScopeCapsule extends StatelessWidget {
  const _ScopeCapsule({
    super.key,
    required this.label,
    required this.open,
    required this.onTap,
  });

  final String label;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '搜索范围：$label',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            key: const Key('omnibox-scope'),
            duration: const Duration(milliseconds: 160),
            curve: kCurveM3,
            height: 26,
            padding: const EdgeInsets.fromLTRB(9, 0, 6, 0),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(open ? 9 : 13),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(width: 1),
                AnimatedRotation(
                  duration: const Duration(milliseconds: 160),
                  curve: kCurveM3,
                  turns: open ? 0.5 : 0,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 15,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ClearButton extends StatefulWidget {
  const _ClearButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ClearButton> createState() => _ClearButtonState();
}

class _ClearButtonState extends State<_ClearButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: _hover ? cs.onSurface.withValues(alpha: 0.08) : null,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.close_rounded,
            size: 15,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _CtrlKHint extends StatelessWidget {
  const _CtrlKHint({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Ctrl K',
        style: TextStyle(
          fontSize: 10.5,
          height: 1,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _OverlayTextAction extends StatefulWidget {
  const _OverlayTextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_OverlayTextAction> createState() => _OverlayTextActionState();
}

class _OverlayTextActionState extends State<_OverlayTextAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? cs.onSurface.withValues(alpha: 0.07)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Text(
            widget.label,
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class _HistoryChip extends StatefulWidget {
  const _HistoryChip({
    super.key,
    required this.term,
    required this.onTap,
    required this.onRemove,
  });

  final String term;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  State<_HistoryChip> createState() => _HistoryChipState();
}

class _HistoryChipState extends State<_HistoryChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 30,
          padding: const EdgeInsets.only(left: 10, right: 8),
          decoration: BoxDecoration(
            color: _hover ? cs.surfaceContainerHigh : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 210),
                child: Text(
                  widget.term,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurface),
                ),
              ),
              const SizedBox(width: 4),
              IgnorePointer(
                ignoring: !_hover,
                child: AnimatedOpacity(
                  opacity: _hover ? 1 : 0,
                  duration: const Duration(milliseconds: 140),
                  curve: kCurveM3,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onRemove,
                    child: Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: cs.onSurfaceVariant,
                    ),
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

class _OmniRow extends StatefulWidget {
  const _OmniRow({
    super.key,
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
    this.accent = false,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;
  final bool accent;

  @override
  State<_OmniRow> createState() => _OmniRowState();
}

class _OmniRowState extends State<_OmniRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected || _hover;
    final tint = widget.accent
        ? cs.primary.withValues(alpha: selected ? 0.12 : 0.07)
        : selected
        ? cs.onSurface.withValues(alpha: 0.08)
        : Colors.transparent;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          height: 38,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: tint,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 16,
                color: widget.accent || selected
                    ? cs.primary
                    : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: widget.highlight
                    ? BiliHighlightText(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: selected ? cs.onSurface : cs.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                        ),
                        highlightStyle: TextStyle(
                          color: cs.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    : Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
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

class _VodEntry extends StatefulWidget {
  const _VodEntry({super.key, required this.keyword, required this.onTap});

  final String keyword;
  final VoidCallback onTap;

  @override
  State<_VodEntry> createState() => _VodEntryState();
}

class _VodEntryState extends State<_VodEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = SearchSemanticColors.vod(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: SearchSemanticColors.vod(context).withValues(
              alpha: _hover ? (dark ? 0.20 : 0.16) : (dark ? 0.14 : 0.10),
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                Icons.travel_explore_rounded,
                size: 15,
                color: SearchSemanticColors.vod(context),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '直接检索全部内置片源「${widget.keyword}」',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: ink,
                  ),
                ),
              ),
              Icon(Icons.arrow_forward_rounded, size: 14, color: ink),
            ],
          ),
        ),
      ),
    );
  }
}
