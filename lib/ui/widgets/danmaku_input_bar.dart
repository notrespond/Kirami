import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/widgets/pili_loader.dart';
import 'bili_motion.dart';
import 'bili_text_field.dart';

const double _kBarHeight = 32;
const double _kOuterRadius = 16;
const double _kHorizontalPadding = 4;
// 1px border + 4px horizontal padding, matching the left toggle inset so the
// inner capsules stay concentric with the outer full-height pill.
const double _kChromeInset = 5;
const double _kInnerRadius = _kOuterRadius - _kChromeInset;
const double _kToggleWidth = 42;
const double _kToggleHeight = 22;
const double _kGap = 4;
const double _kTuneSize = 26;
const double _kDividerWidth = 9; // 1px line + 4px horizontal margin.
const double _kSendSlotWidth = 56;
const double _kSendButtonWidth = 44;
const double _kSendButtonHeight = _kToggleHeight;
const double _kMinInputWidth = 90;
const double _kMinRevealContentWidth = 12;
const double _kSendSlideDistance = 6;

/// Shared player-bottom danmaku input capsule used by both VOD and live pages.
///
/// The send capsule is a complete concentric pill (same height and radius as
/// the left 弹 toggle). It never narrows, scales, or gets clipped: the trailing
/// slot expands first, then the pill fades and slides in; on hide the pill
/// fades out before the slot collapses. The outer capsule and neighboring dock
/// controls keep a stable footprint while the send capsule switches visibility.
class DanmakuInputBar extends StatefulWidget {
  const DanmakuInputBar({
    super.key,
    required this.danmakuVisible,
    required this.allowInput,
    required this.inputWidth,
    required this.inputFieldKey,
    required this.hintText,
    required this.onToggle,
    required this.onOpenSettings,
    required this.onSend,
    this.settingsKey,
    this.settingsOpen = false,
    this.toggleKey,
    this.tuneKey,
    this.tuneAnchorKey,
    this.revealKey,
    this.inputEnabled,
    this.onFocusChanged,
    this.tapRegionGroupId,
  });

  final bool danmakuVisible;
  final bool allowInput;

  /// Width budget for the input row (divider + text field + send slot).
  final double inputWidth;
  final Key inputFieldKey;
  final String hintText;
  final VoidCallback onToggle;
  final VoidCallback onOpenSettings;
  final Future<bool> Function(String text) onSend;
  final GlobalKey? settingsKey;
  final bool settingsOpen;
  final Key? toggleKey;
  final Key? tuneKey;
  final GlobalKey? tuneAnchorKey;
  final Key? revealKey;
  final bool? inputEnabled;
  final ValueChanged<bool>? onFocusChanged;
  final Object? tapRegionGroupId;

  @override
  State<DanmakuInputBar> createState() => _DanmakuInputBarState();
}

class _DanmakuInputBarState extends State<DanmakuInputBar>
    with TickerProviderStateMixin {
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'Danmaku input');
  final _barKey = GlobalKey();
  late final AnimationController _inputRevealCtrl;
  late final AnimationController _sendCtrl;
  String _lastText = '';
  bool _sending = false;
  bool _sendHover = false;
  bool _toggleHover = false;
  bool _tuneHover = false;

  bool get _inputEnabled => widget.inputEnabled ?? widget.danmakuVisible;
  bool get _inputVisible =>
      widget.allowInput && widget.inputWidth >= _kMinInputWidth;

  @override
  void initState() {
    super.initState();
    _inputRevealCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 200),
      value: _inputVisible ? 1.0 : 0.0,
    )..addStatusListener(_onRevealStatus);
    _sendCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
    )..addStatusListener(_onSendStatus);
    _focus.addListener(_handleFocus);
    _input.addListener(_handleInput);
  }

  @override
  void didUpdateWidget(covariant DanmakuInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasVisible =
        oldWidget.allowInput && oldWidget.inputWidth >= _kMinInputWidth;
    final nowVisible = _inputVisible;
    if ((!nowVisible || !_inputEnabled) && _focus.hasFocus) {
      _focus.unfocus();
    }
    if (wasVisible != nowVisible) {
      if (nowVisible) {
        _inputRevealCtrl.forward();
      } else if (_sendCtrl.value > 0.001) {
        // Let the send capsule fade away completely before collapsing its
        // trailing slot.
        _sendCtrl.reverse();
      } else {
        _inputRevealCtrl.reverse();
      }
    }
    if (wasVisible ||
        nowVisible ||
        !identical(oldWidget.inputEnabled, widget.inputEnabled)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncSendVisibility();
      });
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_handleFocus);
    _input.removeListener(_handleInput);
    _inputRevealCtrl.dispose();
    _sendCtrl.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _handleFocus() {
    if (!mounted) return;
    setState(() {});
    widget.onFocusChanged?.call(_focus.hasFocus);
    _syncSendVisibility();
  }

  void _handleInput() {
    if (!mounted) return;
    final text = _input.text;
    if (text == _lastText) return;
    _lastText = text;
    setState(() {});
    _syncSendVisibility();
  }

  void _onRevealStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) _syncSendVisibility();
  }

  void _onSendStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed &&
        !_inputVisible &&
        _inputRevealCtrl.value > 0 &&
        _inputRevealCtrl.status != AnimationStatus.reverse) {
      _inputRevealCtrl.reverse();
    }
  }

  void _syncSendVisibility() {
    if (!mounted) return;
    final show =
        _inputVisible &&
        _inputRevealCtrl.value >= 0.999 &&
        _inputEnabled &&
        (_focus.hasFocus || _input.text.trim().isNotEmpty);
    if (show) {
      if (_sendCtrl.status == AnimationStatus.forward) return;
      if (_sendCtrl.value >= 1.0 && !_sendCtrl.isAnimating) return;
      _sendCtrl.forward();
    } else {
      _sendHover = false;
      if (_sendCtrl.status == AnimationStatus.reverse) return;
      if (_sendCtrl.value <= 0.0) return;
      _sendCtrl.reverse();
    }
  }

  Future<void> _handleSend() async {
    if (_sending) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      final submitted = await widget.onSend(text);
      if (!mounted) return;
      if (submitted) {
        _input.clear();
        _focus.unfocus();
      }
    } catch (error) {
      debugPrint('[danmaku-input] send action failed: $error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _handleTapOutside(PointerDownEvent event) {
    final key = widget.settingsKey ?? _barKey;
    final render = key.currentContext?.findRenderObject();
    if (render is RenderBox && render.hasSize) {
      final local = render.globalToLocal(event.position);
      if ((Offset.zero & render.size).contains(local)) return;
    }
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.danmakuVisible;
    final focused = _focus.hasFocus;
    final field = Opacity(
      opacity: _inputEnabled ? 1 : 0.45,
      child: BiliTextField(
        fieldKey: widget.inputFieldKey,
        enabled: _inputEnabled,
        controller: _input,
        focusNode: _focus,
        hintText: widget.hintText,
        height: 30,
        fontSize: 12,
        fillColor: Colors.transparent,
        showBorder: false,
        hintColor: Colors.white.withValues(alpha: 0.45),
        textColor: Colors.white,
        cursorColor: Colors.white,
        padding: EdgeInsets.zero,
        onSubmitted: (_) => unawaited(_handleSend()),
        onTapOutside: _handleTapOutside,
      ),
    );
    final bar = Container(
      key: widget.settingsKey ?? _barKey,
      height: _kBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: _kHorizontalPadding),
      decoration: BoxDecoration(
        color: !enabled
            ? Colors.white.withValues(alpha: 0.035)
            : Colors.white.withValues(alpha: focused ? 0.12 : 0.06),
        borderRadius: BorderRadius.circular(_kOuterRadius),
        border: Border.all(
          color: focused ? cs.primary : Colors.white.withValues(alpha: 0.09),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildToggle(cs, enabled),
          const SizedBox(width: _kGap),
          _buildTuneButton(cs),
          AnimatedBuilder(
            key: widget.revealKey,
            animation: Listenable.merge([_inputRevealCtrl, _sendCtrl]),
            child: field,
            builder: (context, child) =>
                _buildInputArea(cs, child!, _input.text.trim().isNotEmpty),
          ),
        ],
      ),
    );
    final groupId = widget.tapRegionGroupId;
    return groupId == null ? bar : TapRegion(groupId: groupId, child: bar);
  }

  Widget _buildToggle(ColorScheme cs, bool enabled) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _toggleHover = true),
      onExit: (_) => setState(() => _toggleHover = false),
      child: GestureDetector(
        key: widget.toggleKey,
        behavior: HitTestBehavior.opaque,
        onTap: widget.onToggle,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          width: _kToggleWidth,
          height: _kToggleHeight,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: enabled
                ? cs.primary.withValues(alpha: _toggleHover ? 0.30 : 0.22)
                : Colors.white.withValues(alpha: _toggleHover ? 0.20 : 0.12),
            borderRadius: BorderRadius.circular(_kInnerRadius),
          ),
          child: AnimatedAlign(
            duration: kMicroMotion,
            curve: kCurveM3,
            alignment: enabled ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: enabled
                    ? cs.primary
                    : Colors.white.withValues(alpha: 0.45),
                shape: BoxShape.circle,
              ),
              child: Text(
                enabled ? '弹' : '关',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: enabled ? cs.onPrimary : const Color(0xFF0F172A),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTuneButton(ColorScheme cs) {
    final button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _tuneHover = true),
      onExit: (_) => setState(() => _tuneHover = false),
      child: GestureDetector(
        key: widget.tuneKey,
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpenSettings,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: kCurveM3,
          width: _kTuneSize,
          height: _kTuneSize,
          decoration: BoxDecoration(
            color: widget.settingsOpen
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: _tuneHover ? 0.10 : 0),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.tune_rounded,
            size: 15,
            color: widget.settingsOpen
                ? cs.primary
                : _tuneHover
                ? Colors.white
                : Colors.white70,
          ),
        ),
      ),
    );
    final anchorKey = widget.tuneAnchorKey;
    if (anchorKey == null) return button;
    return KeyedSubtree(key: anchorKey, child: button);
  }

  Widget _buildInputArea(ColorScheme cs, Widget field, bool hasText) {
    final reveal = _inputRevealCtrl.value.clamp(0.0, 1.0);
    if (reveal <= 0.001 || widget.inputWidth < _kMinInputWidth) {
      return const SizedBox.shrink();
    }
    final revealEase = Curves.easeOutCubic.transform(reveal);
    final contentWidth = widget.inputWidth * revealEase;
    if (contentWidth < _kMinRevealContentWidth) {
      return SizedBox(width: contentWidth, height: 30);
    }
    final sendValue = _sendCtrl.value.clamp(0.0, 1.0);
    final slotFactor = Curves.easeOutCubic.transform(sendValue);
    final maxTail = math.max(0.0, contentWidth - _kDividerWidth);
    final tailWidth = math.min(_kSendSlotWidth * slotFactor, maxTail);
    final fade = Curves.easeOutCubic.transform(
      ((sendValue - 0.55) / 0.45).clamp(0.0, 1.0),
    );
    final slideX = _kSendSlideDistance * (1.0 - fade);
    final showButton = sendValue > 0.001;
    final revealOpacity = ((revealEase - 0.15) / 0.85).clamp(0.0, 1.0);
    return IgnorePointer(
      ignoring: revealEase < 0.6,
      child: Opacity(
        opacity: revealOpacity,
        child: SizedBox(
          width: contentWidth,
          height: 30,
          child: Row(
            children: [
              Container(
                width: 1,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: Colors.white.withValues(alpha: 0.15),
              ),
              Expanded(child: SizedBox(height: 30, child: field)),
              SizedBox(
                width: tailWidth,
                height: _kSendButtonHeight,
                child: showButton
                    ? OverflowBox(
                        alignment: Alignment.centerRight,
                        minWidth: _kSendButtonWidth,
                        maxWidth: _kSendButtonWidth,
                        minHeight: _kSendButtonHeight,
                        maxHeight: _kSendButtonHeight,
                        child: _buildSendCapsule(cs, fade, slideX, hasText),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSendCapsule(
    ColorScheme cs,
    double fade,
    double slideX,
    bool hasText,
  ) {
    final background = hasText
        ? (_sendHover
              ? Color.lerp(cs.primary, Colors.white, 0.12)!
              : cs.primary)
        : cs.primary.withValues(alpha: _sendHover ? 0.30 : 0.18);
    final foreground = hasText ? cs.onPrimary : cs.primary;
    return IgnorePointer(
      ignoring: fade < 0.2,
      child: Opacity(
        opacity: fade,
        child: Transform.translate(
          offset: Offset(slideX, 0),
          child: MouseRegion(
            cursor: _sending
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            onEnter: (_) {
              if (!_sending) setState(() => _sendHover = true);
            },
            onExit: (_) {
              if (_sendHover) setState(() => _sendHover = false);
            },
            child: GestureDetector(
              key: const Key('danmaku-send-button'),
              behavior: HitTestBehavior.opaque,
              onTap: _sending ? null : () => unawaited(_handleSend()),
              child: Semantics(
                button: true,
                enabled: !_sending,
                label: '发送弹幕',
                child: AnimatedContainer(
                  duration: kMicroMotion,
                  curve: kCurveM3,
                  width: _kSendButtonWidth,
                  height: _kSendButtonHeight,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: BorderRadius.circular(_kInnerRadius),
                  ),
                  child: _sending
                      ? PiliLoader.micro(size: 12, color: cs.onPrimary)
                      : AnimatedDefaultTextStyle(
                          duration: kMicroMotion,
                          curve: kCurveM3,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            color: foreground,
                          ),
                          child: const Text('发送'),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
