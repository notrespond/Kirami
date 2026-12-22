import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../models/shortcut_bindings.dart';
import '../../../../providers/app_settings_provider.dart';
import '../../../widgets/pili_settings_button.dart';

/// Editable keyboard-shortcut section embedded inside the Settings page's
/// `快捷键` tab. Uses the same card/row tokens as `_SettingsCard`/`_SettingRow`
/// and captures keys via an early focus handler so arrows/Space/Tab never
/// scroll or traverse while recording.
class ShortcutSettingsSection extends ConsumerStatefulWidget {
  const ShortcutSettingsSection({super.key, this.onToast});

  final ValueChanged<String>? onToast;

  @override
  ConsumerState<ShortcutSettingsSection> createState() =>
      _ShortcutSettingsSectionState();
}

class _ShortcutSettingsSectionState
    extends ConsumerState<ShortcutSettingsSection> {
  ShortcutAction? _recordingAction;
  ShortcutAction? _conflictAction;
  ShortcutBinding? _pendingCandidate;
  List<ShortcutAction> _pendingConflicts = const [];
  String? _recordingNotice;
  late final ShortcutRecordingActiveController _recordingNotifier;
  bool _recordingFlagActive = false;

  @override
  void initState() {
    super.initState();
    _recordingNotifier = ref.read(shortcutRecordingActiveProvider.notifier);
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    if (_recordingFlagActive) {
      final notifier = _recordingNotifier;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.setActive(false);
      });
    }
    super.dispose();
  }

  void _setRecordingFlag(bool active) {
    if (_recordingFlagActive == active) return;
    _recordingFlagActive = active;
    _recordingNotifier.setActive(active);
  }

  void _startRecording(ShortcutAction action) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _recordingAction = action;
      _conflictAction = null;
      _pendingCandidate = null;
      _pendingConflicts = const [];
      _recordingNotice = null;
    });
    _setRecordingFlag(true);
  }

  void _cancelRecording() {
    if (_recordingAction == null &&
        _conflictAction == null &&
        _recordingNotice == null) {
      return;
    }
    setState(() {
      _recordingAction = null;
      _conflictAction = null;
      _pendingCandidate = null;
      _pendingConflicts = const [];
      _recordingNotice = null;
    });
    _setRecordingFlag(false);
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) {
    return _captureKey(event) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _handleHardwareKey(KeyEvent event) => _captureKey(event);

  bool _captureKey(KeyEvent event) {
    final action = _recordingAction;
    if (action == null) return false;
    if (event is KeyUpEvent || event is KeyRepeatEvent) return true;
    if (event is! KeyDownEvent) return false;

    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      _cancelRecording();
      return true;
    }
    if (ShortcutBinding.isModifierKey(key)) {
      return true;
    }
    final hasAnyModifier =
        keyboard.isControlPressed ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed;
    if (!hasAnyModifier &&
        (key == LogicalKeyboardKey.backspace ||
            key == LogicalKeyboardKey.delete)) {
      unawaited(_commitBinding(action, null));
      return true;
    }

    final candidate = ShortcutBinding.fromKey(
      key,
      ctrl: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      meta: keyboard.isMetaPressed,
    );
    if (candidate.isProtected) {
      setState(() {
        _recordingNotice = key == LogicalKeyboardKey.escape
            ? 'Esc 已保留用于退出与取消'
            : '数字键 1-9 已保留给互动视频选择，可搭配 Ctrl/Alt/Shift 使用';
      });
      return true;
    }

    final shortcuts = ref.read(appSettingsProvider).shortcuts;
    final conflicts = shortcuts.findConflicts(action, candidate);
    if (conflicts.isNotEmpty) {
      setState(() {
        _recordingAction = null;
        _conflictAction = action;
        _pendingCandidate = candidate;
        _pendingConflicts = conflicts;
        _recordingNotice = null;
      });
      _setRecordingFlag(false);
      return true;
    }

    unawaited(_commitBinding(action, candidate));
    return true;
  }

  Future<void> _commitBinding(
    ShortcutAction action,
    ShortcutBinding? binding, {
    bool replaceConflicts = false,
  }) async {
    setState(() {
      _recordingAction = null;
      _conflictAction = null;
      _pendingCandidate = null;
      _pendingConflicts = const [];
      _recordingNotice = null;
    });
    _setRecordingFlag(false);
    await ref
        .read(appSettingsProvider.notifier)
        .setShortcutBinding(
          action,
          binding,
          replaceConflicts: replaceConflicts,
        );
    if (!mounted) return;
    final toast = widget.onToast;
    if (toast == null) return;
    if (binding == null) {
      toast('已清空「${action.label}」快捷键');
    } else if (replaceConflicts) {
      toast('已将「${action.label}」设为 ${binding.displayLabel}');
    }
  }

  Future<void> _resetOne(ShortcutAction action) async {
    _cancelRecording();
    final shortcuts = ref.read(appSettingsProvider).shortcuts;
    final defaultBinding = ShortcutBindings.defaultFor(action);
    final conflicts = shortcuts.findConflicts(action, defaultBinding);
    if (conflicts.isNotEmpty) {
      setState(() {
        _conflictAction = action;
        _pendingCandidate = defaultBinding;
        _pendingConflicts = conflicts;
      });
      return;
    }
    await ref.read(appSettingsProvider.notifier).resetShortcutBinding(action);
  }

  Future<void> _resetAll() async {
    _cancelRecording();
    await ref.read(appSettingsProvider.notifier).resetAllShortcuts();
    if (!mounted) return;
    widget.onToast?.call('已恢复全部默认快捷键');
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts = ref.watch(
      appSettingsProvider.select((settings) => settings.shortcuts),
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final card = dark ? const Color(0xFF202026) : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.08);
    final divider = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '点击键帽后按下新快捷键；按 Esc 取消，按 Backspace / Delete 清空。'
                  'Esc 与互动视频数字键 1-9 受保护不可改绑。',
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              PiliSettingsButton(
                key: const Key('shortcut-reset-all'),
                label: '恢复默认快捷键',
                icon: Icons.restart_alt_rounded,
                variant: PiliSettingsButtonVariant.ghost,
                onPressed: shortcuts.hasAnyCustomBinding
                    ? () => unawaited(_resetAll())
                    : null,
              ),
            ],
          ),
        ),
        for (final group in ShortcutGroup.values) ...[
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  group.label,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 4),
                ..._buildGroupRows(group, shortcuts, divider),
              ],
            ),
          ),
          if (group != ShortcutGroup.values.last) const SizedBox(height: 12),
        ],
      ],
    );
  }

  List<Widget> _buildGroupRows(
    ShortcutGroup group,
    ShortcutBindings shortcuts,
    Color divider,
  ) {
    final actions = [
      for (final action in ShortcutAction.values)
        if (action.group == group) action,
    ];
    final rows = <Widget>[];
    for (var i = 0; i < actions.length; i++) {
      final action = actions[i];
      if (i > 0) rows.add(Divider(height: 1, thickness: 1, color: divider));
      final recording = _recordingAction == action;
      final conflicting = _conflictAction == action && _pendingCandidate != null;
      rows.add(
        _ShortcutRow(
          action: action,
          binding: shortcuts.bindingFor(action),
          isDefault: shortcuts.isDefault(action),
          recording: recording,
          recordingNotice: recording ? _recordingNotice : null,
          pendingCandidate: conflicting ? _pendingCandidate : null,
          conflicts: conflicting ? _pendingConflicts : const [],
          onRecord: () =>
              recording ? _cancelRecording() : _startRecording(action),
          onClear: () => unawaited(_commitBinding(action, null)),
          onReset: () => unawaited(_resetOne(action)),
          onConfirmReplace: () {
            final candidate = _pendingCandidate;
            if (candidate == null) return;
            unawaited(
              _commitBinding(action, candidate, replaceConflicts: true),
            );
          },
          onCancelConflict: _cancelRecording,
        ),
      );
    }
    return rows;
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.action,
    required this.binding,
    required this.isDefault,
    required this.recording,
    required this.recordingNotice,
    required this.pendingCandidate,
    required this.conflicts,
    required this.onRecord,
    required this.onClear,
    required this.onReset,
    required this.onConfirmReplace,
    required this.onCancelConflict,
  });

  final ShortcutAction action;
  final ShortcutBinding? binding;
  final bool isDefault;
  final bool recording;
  final String? recordingNotice;
  final ShortcutBinding? pendingCandidate;
  final List<ShortcutAction> conflicts;
  final VoidCallback onRecord;
  final VoidCallback onClear;
  final VoidCallback onReset;
  final VoidCallback onConfirmReplace;
  final VoidCallback onCancelConflict;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final conflictNames = conflicts.map((item) => item.label).join('、');
    final labelBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                action.label,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                action.scope.label,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        if (action.secondaryHint != null) ...[
          const SizedBox(height: 3),
          Text(
            action.secondaryHint!,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
          ),
        ],
      ],
    );
    final clearAction = binding != null && !recording
        ? _InlineIconAction(
            key: Key('shortcut-clear-${action.name}'),
            icon: Icons.close_rounded,
            semanticLabel: '清空「${action.label}」快捷键',
            onTap: onClear,
          )
        : null;
    final resetAction = !isDefault && !recording
        ? _InlineIconAction(
            key: Key('shortcut-reset-${action.name}'),
            icon: Icons.undo_rounded,
            semanticLabel: '还原「${action.label}」默认快捷键',
            onTap: onReset,
          )
        : null;
    final keycap = _KeycapButton(
      key: Key('shortcut-btn-${action.name}'),
      label: recording
          ? '请按下快捷键…'
          : (binding?.displayLabel ?? '未绑定'),
      active: recording,
      empty: binding == null && !recording,
      onTap: onRecord,
    );
    final actions = <Widget>[?clearAction, ?resetAction];
    return Padding(
      key: Key('shortcut-row-${action.name}'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 520;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact) ...[
                labelBlock,
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [...actions, keycap],
                ),
              ] else
                Row(
                  children: [
                    Expanded(child: labelBlock),
                    const SizedBox(width: 24),
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      actions[i],
                    ],
                    const SizedBox(width: 6),
                    keycap,
                  ],
                ),
              if (recordingNotice != null) ...[
                const SizedBox(height: 8),
                Text(
                  recordingNotice!,
                  style: TextStyle(
                    color: cs.error,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              if (pendingCandidate != null && conflicts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  key: Key('shortcut-conflict-${action.name}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${pendingCandidate!.displayLabel} 已被「$conflictNames」占用，是否替换并解绑原动作？',
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      PiliSettingsButton(
                        key: Key('shortcut-conflict-cancel-${action.name}'),
                        label: '取消',
                        variant: PiliSettingsButtonVariant.ghost,
                        onPressed: onCancelConflict,
                      ),
                      const SizedBox(width: 6),
                      PiliSettingsButton(
                        key: Key('shortcut-conflict-replace-${action.name}'),
                        label: '替换',
                        onPressed: onConfirmReplace,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _KeycapButton extends StatefulWidget {
  const _KeycapButton({
    super.key,
    required this.label,
    required this.active,
    required this.empty,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool empty;
  final VoidCallback onTap;

  @override
  State<_KeycapButton> createState() => _KeycapButtonState();
}

class _KeycapButtonState extends State<_KeycapButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Use opaque colors in both modes so straight-RGBA Color.lerp during
    // hover transitions never flashes brighter through semi-transparent white.
    final bg = widget.active
        ? cs.primaryContainer
        : (dark
              ? (_hover ? const Color(0xFF33333E) : const Color(0xFF272730))
              : (_hover
                    ? cs.surfaceContainerHighest
                    : cs.surfaceContainerHigh));
    final fg = widget.active
        ? cs.onPrimaryContainer
        : (widget.empty ? cs.onSurfaceVariant : cs.onSurface);
    final borderColor = widget.active
        ? cs.primary
        : (dark
              ? Colors.white.withValues(alpha: _hover ? 0.16 : 0.09)
              : Colors.black.withValues(alpha: _hover ? 0.18 : 0.10));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minWidth: 108, minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: fg,
              fontSize: 11.5,
              fontWeight: widget.active ? FontWeight.w600 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineIconAction extends StatefulWidget {
  const _InlineIconAction({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  State<_InlineIconAction> createState() => _InlineIconActionState();
}

class _InlineIconActionState extends State<_InlineIconAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hoverBg = dark
        ? Colors.white.withValues(alpha: _hover ? 0.08 : 0.0)
        : Colors.black.withValues(alpha: _hover ? 0.06 : 0.0);
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: hoverBg,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: _hover ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
