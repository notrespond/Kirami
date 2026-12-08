import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/comment/ai_comment_detector.dart';
import '../../core/comment/ai_comment_memory_store.dart';
import '../../models/comment_item.dart';
import '../../providers/ai_comment_provider.dart';
import '../../providers/app_settings_provider.dart';
import 'bili_text_field.dart';
import 'm3e_controls.dart';
import 'slashed_fish_icon.dart';

/// Top-bar M3E capsule toggle + compact settings trigger for the AI comment filter.
class AiCommentHeaderControl extends ConsumerStatefulWidget {
  const AiCommentHeaderControl({
    super.key,
    required this.hitCount,
    required this.videoContext,
  });

  final int hitCount;
  final AiVideoContext videoContext;

  @override
  ConsumerState<AiCommentHeaderControl> createState() =>
      _AiCommentHeaderControlState();
}

class _AiCommentHeaderControlState
    extends ConsumerState<AiCommentHeaderControl> {
  final _anchorKey = GlobalKey();
  OverlayEntry? _popoverEntry;
  bool _pillHovered = false;
  bool _settingsHovered = false;

  void _togglePopover() {
    if (_popoverEntry != null) {
      _closePopover();
      return;
    }
    final anchorContext = _anchorKey.currentContext;
    if (anchorContext == null) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final topLeft = box.localToGlobal(Offset.zero);
    final anchorRect = topLeft & box.size;
    final overlay = Overlay.of(context, rootOverlay: true);

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _AiSettingsPopoverOverlay(
        anchorRect: anchorRect,
        videoContext: widget.videoContext,
        onClose: _closePopover,
      ),
    );
    _popoverEntry = entry;
    overlay.insert(entry);
    if (mounted) setState(() {});
  }

  void _closePopover() {
    final entry = _popoverEntry;
    if (entry == null) return;
    _popoverEntry = null;
    if (entry.mounted) entry.remove();
    entry.dispose();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final entry = _popoverEntry;
    _popoverEntry = null;
    if (entry != null) {
      if (entry.mounted) entry.remove();
      entry.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(aiCommentConfigProvider);
    final cs = Theme.of(context).colorScheme;
    final enabled = config.enabled;
    final hitCount = widget.hitCount;

    final activeBase = Color.lerp(
      cs.secondaryContainer,
      cs.primaryContainer,
      0.35,
    )!;
    final pillBg = enabled
        ? (_pillHovered
              ? Color.lerp(activeBase, cs.onSurface, 0.06)!
              : activeBase)
        : (_pillHovered ? cs.surfaceContainerHighest : cs.surfaceContainerHigh);
    final pillFg = enabled ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    final pillRightRadius = _pillHovered ? 10.0 : 5.0;
    final badgeBg = Color.alphaBlend(
      cs.surface.withValues(alpha: 0.24),
      activeBase,
    );

    final settingsOpen = _popoverEntry != null;
    final settingsBg = settingsOpen
        ? Color.lerp(activeBase, cs.primary, 0.12)!
        : enabled
        ? (_settingsHovered
              ? Color.lerp(activeBase, cs.onSurface, 0.06)!
              : activeBase)
        : (_settingsHovered
              ? cs.surfaceContainerHighest
              : cs.surfaceContainerHigh);
    final settingsFg = (settingsOpen || enabled)
        ? cs.onSecondaryContainer
        : cs.onSurfaceVariant;
    final settingsLeftRadius = (_settingsHovered || settingsOpen) ? 10.0 : 5.0;

    return KeyedSubtree(
      key: _anchorKey,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: '过滤大肥鱼与疑似 AI 评论',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) {
                if (!_pillHovered) setState(() => _pillHovered = true);
              },
              onExit: (_) {
                if (_pillHovered) setState(() => _pillHovered = false);
              },
              child: GestureDetector(
                key: const Key('ai-comment-toggle-pill'),
                behavior: HitTestBehavior.opaque,
                onTap: () => ref
                    .read(appSettingsProvider.notifier)
                    .setAiCommentFilterEnabled(!enabled),
                onSecondaryTapUp: (_) => _togglePopover(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  height: 32,
                  padding: EdgeInsets.symmetric(
                    horizontal: enabled && hitCount > 0 ? 10 : 11,
                  ),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.horizontal(
                      left: const Radius.circular(16),
                      right: Radius.circular(pillRightRadius),
                    ),
                  ),
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: pillFg),
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    builder: (context, animatedFg, _) {
                      final fg = animatedFg ?? pillFg;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SlashedFishIcon(
                            size: 17,
                            color: fg,
                            slashed: enabled,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '净评',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.1,
                              fontWeight: FontWeight.w500,
                              color: fg,
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.centerLeft,
                            child: enabled && hitCount > 0
                                ? Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        minWidth: 18,
                                      ),
                                      height: 18,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                      ),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: badgeBg,
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                      child: Text(
                                        '$hitCount',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          height: 1,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: fg,
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          Tooltip(
            message: '去 AI 检测设置',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) {
                if (!_settingsHovered) setState(() => _settingsHovered = true);
              },
              onExit: (_) {
                if (_settingsHovered) setState(() => _settingsHovered = false);
              },
              child: GestureDetector(
                key: const Key('ai-comment-settings-btn'),
                behavior: HitTestBehavior.opaque,
                onTap: _togglePopover,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: 30,
                  height: 32,
                  decoration: BoxDecoration(
                    color: settingsBg,
                    borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(settingsLeftRadius),
                      right: const Radius.circular(16),
                    ),
                  ),
                  child: Icon(Icons.tune_rounded, size: 15, color: settingsFg),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiSettingsPopoverOverlay extends ConsumerStatefulWidget {
  const _AiSettingsPopoverOverlay({
    required this.anchorRect,
    required this.videoContext,
    required this.onClose,
  });

  final Rect anchorRect;
  final AiVideoContext videoContext;
  final VoidCallback onClose;

  @override
  ConsumerState<_AiSettingsPopoverOverlay> createState() =>
      _AiSettingsPopoverOverlayState();
}

class _AiSettingsPopoverOverlayState
    extends ConsumerState<_AiSettingsPopoverOverlay> {
  final _baitController = TextEditingController();
  final _baitFocus = FocusNode();
  final _keyboardFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _baitController.addListener(_onBaitChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _keyboardFocus.canRequestFocus) {
        _keyboardFocus.requestFocus();
      }
    });
  }

  void _onBaitChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _baitController.removeListener(_onBaitChanged);
    _baitController.dispose();
    _baitFocus.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  void _submitBaitWord() {
    final text = _baitController.text.trim();
    if (text.isEmpty) return;
    _baitController.clear();
    ref.read(appSettingsProvider.notifier).addAiCommentBaitWord(text);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(368.0, (screen.width - 16).clamp(280.0, 368.0));
    const maxHeight = 560.0;
    final left = (widget.anchorRect.right - width)
        .clamp(8.0, (screen.width - width - 8.0).clamp(8.0, screen.width));
    final preferBelow = widget.anchorRect.bottom + 8;
    final top = preferBelow + 320 <= screen.height
        ? preferBelow
        : (widget.anchorRect.top - 460).clamp(8.0, screen.height - 8.0);
    final availableHeight = (screen.height - top - 12).clamp(200.0, maxHeight);

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final memory =
        ref.watch(aiCommentMemoryProvider).asData?.value ??
        AiCommentMemoryState();
    final matchedBait = settings.aiCommentBaitBoostEnabled
        ? widget.videoContext.matchedBaitWord(settings.aiCommentBaitWords)
        : null;
    final filterEnabled = settings.aiCommentFilterEnabled;
    final hasBaitInput = _baitController.text.trim().isNotEmpty;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onClose,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: width,
          child: KeyboardListener(
            focusNode: _keyboardFocus,
            onKeyEvent: (event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape &&
                  !_baitFocus.hasFocus) {
                widget.onClose();
              }
            },
            child: Container(
              key: const Key('ai-comment-settings-popover'),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.36 : 0.14),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                type: MaterialType.transparency,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: availableHeight),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '去 AI 评论过滤',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                            M3eDialogCloseButton(
                              key: const Key('ai-popover-close-btn'),
                              onPressed: widget.onClose,
                            ),
                          ],
                        ),
                        if (matchedBait != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                SlashedFishIcon(size: 14, color: cs.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '当前视频命中诱饵词「$matchedBait」，已自动加强检测',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.35,
                                      fontWeight: FontWeight.w500,
                                      color: cs.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: filterEnabled
                                ? Color.alphaBlend(
                                    cs.primaryContainer.withValues(alpha: 0.52),
                                    cs.surfaceContainer,
                                  )
                                : cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: _PopoverSwitchRow(
                            key: const Key('ai-popover-enable-switch'),
                            title: '启用去 AI 评论过滤',
                            titleWeight: FontWeight.w600,
                            value: filterEnabled,
                            onChanged: notifier.setAiCommentFilterEnabled,
                          ),
                        ),
                        const SizedBox(height: 10),
                        AnimatedOpacity(
                          opacity: filterEnabled ? 1.0 : 0.45,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          child: IgnorePointer(
                            ignoring: !filterEnabled,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _AiPopoverGroupRow(
                                  radius: m3eGroupedRadius(0, 2),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '处理方式',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      M3eSegmentedControl<AiCommentFilterMode>(
                                        values: AiCommentFilterMode.values,
                                        selected: settings.aiCommentFilterMode,
                                        enabled: filterEnabled,
                                        label: (mode) => switch (mode) {
                                          AiCommentFilterMode.collapse =>
                                            '折叠收纳',
                                          AiCommentFilterMode.hide => '直接隐藏',
                                        },
                                        onSelected:
                                            notifier.setAiCommentFilterMode,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 2),
                                _AiPopoverGroupRow(
                                  radius: m3eGroupedRadius(1, 2),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '检测强度',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      M3eSegmentedControl<AiCommentSensitivity>(
                                        values: AiCommentSensitivity.values,
                                        selected: settings.aiCommentSensitivity,
                                        enabled: filterEnabled,
                                        label: (s) => s.label,
                                        onSelected:
                                            notifier.setAiCommentSensitivity,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                _AiPopoverGroupRow(
                                  radius: m3eGroupedRadius(0, 3),
                                  child: _PopoverSwitchRow(
                                    title: '诱饵视频自动加强',
                                    value: settings.aiCommentBaitBoostEnabled,
                                    onChanged:
                                        notifier.setAiCommentBaitBoostEnabled,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                _AiPopoverGroupRow(
                                  radius: m3eGroupedRadius(1, 3),
                                  child: _PopoverSwitchRow(
                                    title: '顺带折叠召唤大肥鱼的评论',
                                    value: settings.aiCommentFoldSummons,
                                    onChanged: notifier.setAiCommentFoldSummons,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                _AiPopoverGroupRow(
                                  radius: m3eGroupedRadius(2, 3),
                                  child: _PopoverSwitchRow(
                                    title: '豁免高赞评论 (≥ 500)',
                                    value: settings.aiCommentExemptHighLikes,
                                    onChanged:
                                        notifier.setAiCommentExemptHighLikes,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  children: [
                                    Text(
                                      '诱饵词管理',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const Spacer(),
                                    _M3eMicroAction(
                                      key: const Key('ai-bait-reset-btn'),
                                      label: '恢复默认',
                                      onTap: notifier.resetAiCommentBaitWords,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                if (settings.aiCommentBaitWords.isNotEmpty) ...[
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final word
                                          in settings.aiCommentBaitWords)
                                        _RemovableBaitChip(
                                          word: word,
                                          onRemove: () => notifier
                                              .removeAiCommentBaitWord(word),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                BiliTextField(
                                  fieldKey: const Key('ai-bait-input'),
                                  controller: _baitController,
                                  focusNode: _baitFocus,
                                  enabled: filterEnabled,
                                  hintText: '输入诱饵词后按 Enter 添加',
                                  height: 38,
                                  fontSize: 12,
                                  fillColor: cs.surfaceContainerLowest,
                                  borderRadius: BorderRadius.circular(14),
                                  focusedBorderRadius: BorderRadius.circular(
                                    12,
                                  ),
                                  borderColor: Colors.transparent,
                                  hoverBorderColor: Colors.transparent,
                                  focusedBorderColor: cs.primary,
                                  focusedBorderWidth: 1.5,
                                  padding: const EdgeInsets.only(
                                    left: 12,
                                    right: 5,
                                  ),
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) => _submitBaitWord(),
                                  suffix: _BaitAddButton(
                                    enabled: hasBaitInput && filterEnabled,
                                    onTap: _submitBaitWord,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 14,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  '已记录 ${memory.offenderMids.length} 个疑似机器人账号',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _MemoryClearButton(
                                key: const Key('ai-memory-clear-btn'),
                                enabled: memory.offenderMids.isNotEmpty,
                                onTap: () => ref
                                    .read(aiCommentMemoryProvider.notifier)
                                    .clearOffenders(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AiPopoverGroupRow extends StatelessWidget {
  const _AiPopoverGroupRow({
    required this.radius,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });

  final BorderRadius radius;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: radius),
      child: child,
    );
  }
}

class _BaitAddButton extends StatefulWidget {
  const _BaitAddButton({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_BaitAddButton> createState() => _BaitAddButtonState();
}

class _BaitAddButtonState extends State<_BaitAddButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.enabled
        ? (_hovered
              ? Color.lerp(cs.primaryContainer, cs.primary, 0.1)!
              : cs.primaryContainer)
        : (_hovered ? cs.surfaceContainerHighest : cs.surfaceContainerHigh);
    final fg = widget.enabled ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Tooltip(
      message: '添加',
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(
                widget.enabled && _hovered ? 9 : 14,
              ),
            ),
            child: Icon(Icons.add_rounded, size: 16, color: fg),
          ),
        ),
      ),
    );
  }
}

class _MemoryClearButton extends StatefulWidget {
  const _MemoryClearButton({
    super.key,
    required this.enabled,
    required this.onTap,
  });

  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_MemoryClearButton> createState() => _MemoryClearButtonState();
}

class _MemoryClearButtonState extends State<_MemoryClearButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = !widget.enabled
        ? cs.surfaceContainerHigh.withValues(alpha: 0.65)
        : _hovered
        ? cs.errorContainer
        : cs.errorContainer.withValues(alpha: 0.45);
    final fg = !widget.enabled
        ? cs.onSurfaceVariant.withValues(alpha: 0.42)
        : _hovered
        ? cs.onErrorContainer
        : cs.error;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(
              widget.enabled && _hovered ? 8 : 13,
            ),
          ),
          child: Text(
            '清空',
            style: TextStyle(
              fontSize: 11.5,
              height: 1,
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _PopoverSwitchRow extends StatelessWidget {
  const _PopoverSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.titleWeight = FontWeight.w500,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final FontWeight titleWeight;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: titleWeight,
              color: cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 8),
        _MatteToggle(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _MatteToggle extends StatefulWidget {
  const _MatteToggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<_MatteToggle> createState() => _MatteToggleState();
}

class _MatteToggleState extends State<_MatteToggle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trackColor = widget.value
        ? (_hovered ? Color.lerp(cs.primary, cs.onPrimary, 0.08)! : cs.primary)
        : (_hovered ? cs.surfaceContainerHighest : cs.surfaceContainerHigh);
    final thumbColor = widget.value ? cs.onPrimary : cs.onSurfaceVariant;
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
        onTap: () => widget.onChanged(!widget.value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          width: 36,
          height: 20,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(10),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: widget.value
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Container(
              width: 15,
              height: 15,
              decoration: BoxDecoration(
                color: thumbColor,
                borderRadius: BorderRadius.circular(7.5),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RemovableBaitChip extends StatefulWidget {
  const _RemovableBaitChip({required this.word, required this.onRemove});

  final String word;
  final VoidCallback onRemove;

  @override
  State<_RemovableBaitChip> createState() => _RemovableBaitChipState();
}

class _RemovableBaitChipState extends State<_RemovableBaitChip> {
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
        onTap: widget.onRemove,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? Color.alphaBlend(
                    cs.onSurface.withValues(alpha: 0.06),
                    cs.surfaceContainerHighest,
                  )
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(_hovered ? 10 : 14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.word,
                style: TextStyle(fontSize: 11.5, color: cs.onSurface),
              ),
              const SizedBox(width: 4),
              Icon(Icons.close_rounded, size: 12, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// M3E borderless matte micro-action button (no InkWell double-hover).
class _M3eMicroAction extends StatefulWidget {
  const _M3eMicroAction({
    super.key,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  State<_M3eMicroAction> createState() => _M3eMicroActionState();
}

class _M3eMicroActionState extends State<_M3eMicroAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = widget.highlighted ? cs.primary : cs.onSurfaceVariant;
    final bg = _hovered
        ? (widget.highlighted
              ? cs.primary.withValues(alpha: 0.14)
              : cs.surfaceContainerHighest)
        : (widget.highlighted
              ? cs.primary.withValues(alpha: 0.08)
              : Colors.transparent);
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
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(_hovered ? 8 : 12),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 11,
                height: 1,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Builds the metadata trailing actions (`收起` | `误判放行`) shown when an
/// AI-collapsed comment is temporarily expanded by the user.
List<Widget> buildAiExpandedTrailingActions({
  required VoidCallback onCollapse,
  required VoidCallback onAllowMid,
  int? rpid,
}) {
  return [
    _M3eMicroAction(
      key: rpid != null ? Key('ai-collapse-btn-$rpid') : null,
      label: '收起',
      onTap: onCollapse,
    ),
    _M3eMicroAction(
      key: rpid != null ? Key('ai-allow-btn-$rpid') : null,
      label: '误判放行',
      highlighted: true,
      onTap: onAllowMid,
    ),
  ];
}

/// Compact M3E placeholder bar replacing a folded AI/bot/summon comment.
class AiCollapsedCommentBar extends StatefulWidget {
  const AiCollapsedCommentBar({
    super.key,
    required this.result,
    required this.onExpand,
    this.compact = false,
  });

  final AiDetectResult result;
  final VoidCallback onExpand;
  final bool compact;

  @override
  State<AiCollapsedCommentBar> createState() => _AiCollapsedCommentBarState();
}

class _AiCollapsedCommentBarState extends State<AiCollapsedCommentBar> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final prefix = widget.result.isSummon ? '已折叠召唤 AI 评论' : '已折叠疑似大肥鱼/AI 评论';
    final detail = widget.result.reasonSummary;
    final summary = detail.isEmpty ? prefix : '$prefix · $detail';

    return Padding(
      padding: EdgeInsets.only(bottom: widget.compact ? 4 : 10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            SlashedFishIcon(size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.88),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _M3eMicroAction(
              label: '展开查看',
              highlighted: true,
              onTap: widget.onExpand,
            ),
          ],
        ),
      ),
    );
  }
}

/// Wraps a rendered comment (main or sub-reply) with collapse/expand animation
/// and whitelist recovery when flagged by [AiCommentDetector].
class AiGuardCommentSlot extends ConsumerStatefulWidget {
  const AiGuardCommentSlot({
    super.key,
    required this.comment,
    required this.result,
    required this.builder,
    this.compact = false,
  });

  final CommentItem comment;
  final AiDetectResult result;
  final bool compact;
  final Widget Function(List<Widget> trailingActions) builder;

  @override
  ConsumerState<AiGuardCommentSlot> createState() => _AiGuardCommentSlotState();
}

class _AiGuardCommentSlotState extends ConsumerState<AiGuardCommentSlot> {
  bool _manualExpanded = false;

  @override
  void didUpdateWidget(covariant AiGuardCommentSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.rpid != widget.comment.rpid ||
        !widget.result.shouldFilter) {
      _manualExpanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final shouldFold = widget.result.shouldFilter;
    if (!shouldFold) {
      return widget.builder(const []);
    }
    if (!_manualExpanded) {
      return AiCollapsedCommentBar(
        key: Key('ai-folded-bar-${widget.comment.rpid}'),
        result: widget.result,
        compact: widget.compact,
        onExpand: () => setState(() => _manualExpanded = true),
      );
    }
    return widget.builder(
      buildAiExpandedTrailingActions(
        rpid: widget.comment.rpid,
        onCollapse: () => setState(() => _manualExpanded = false),
        onAllowMid: () {
          setState(() => _manualExpanded = false);
          ref
              .read(aiCommentMemoryProvider.notifier)
              .allowMid(widget.comment.mid);
        },
      ),
    );
  }
}
