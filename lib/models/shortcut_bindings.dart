import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ShortcutScope {
  global,
  player,
  videoAndAnime,
  mainPlayerOnly,
}

extension ShortcutScopeInfo on ShortcutScope {
  String get label => switch (this) {
    ShortcutScope.global => '全局',
    ShortcutScope.player => '播放器',
    ShortcutScope.videoAndAnime => '视频 / 番剧',
    ShortcutScope.mainPlayerOnly => '主播放器',
  };

  /// Whether shortcuts in this scope can collide with [other] in the same
  /// active screen (the main player hosts all four scopes).
  bool overlaps(ShortcutScope other) => true;
}

enum ShortcutGroup {
  playback,
  navigation,
  global,
}

extension ShortcutGroupInfo on ShortcutGroup {
  String get label => switch (this) {
    ShortcutGroup.playback => '播放控制',
    ShortcutGroup.navigation => '剧集与导航',
    ShortcutGroup.global => '面板与全局',
  };
}

enum ShortcutAction {
  togglePlay(
    label: '播放 / 暂停',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.player,
    secondaryHint: '兼容媒体播放键',
  ),
  seekBackward(
    label: '快退 5 秒',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.videoAndAnime,
  ),
  seekForwardOrBoost(
    label: '快进 5 秒 / 长按倍速',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.videoAndAnime,
    secondaryHint: '默认兼容小键盘 6',
  ),
  volumeUp(
    label: '音量 +5%',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.player,
  ),
  volumeDown(
    label: '音量 -5%',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.player,
  ),
  toggleMute(
    label: '静音 / 取消静音',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.player,
  ),
  toggleFullscreen(
    label: '切换全屏',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.player,
    secondaryHint: '看番页保留 F11',
  ),
  toggleMonitor(
    label: '切换宽屏 / 监控模式',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.mainPlayerOnly,
  ),
  stepFrameBack(
    label: '上一帧',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.mainPlayerOnly,
  ),
  stepFrameForward(
    label: '下一帧',
    group: ShortcutGroup.playback,
    scope: ShortcutScope.mainPlayerOnly,
  ),
  previousItem(
    label: '上一 P / 上一集',
    group: ShortcutGroup.navigation,
    scope: ShortcutScope.videoAndAnime,
    secondaryHint: '保留 PageUp / Shift+←',
  ),
  nextItem(
    label: '下一 P / 下一集',
    group: ShortcutGroup.navigation,
    scope: ShortcutScope.videoAndAnime,
    secondaryHint: '保留 PageDown / Shift+→',
  ),
  toggleStats(
    label: '详细统计信息',
    group: ShortcutGroup.global,
    scope: ShortcutScope.player,
  ),
  focusSearch(
    label: '聚焦全局搜索',
    group: ShortcutGroup.global,
    scope: ShortcutScope.global,
  ),
  openCommandPalette(
    label: '打开命令面板',
    group: ShortcutGroup.global,
    scope: ShortcutScope.global,
  );

  const ShortcutAction({
    required this.label,
    required this.group,
    required this.scope,
    this.secondaryHint,
  });

  final String label;
  final ShortcutGroup group;
  final ShortcutScope scope;
  final String? secondaryHint;
}

@immutable
class ShortcutBinding {
  const ShortcutBinding({
    required this.keyId,
    this.ctrl = false,
    this.shift = false,
    this.alt = false,
    this.meta = false,
  });

  factory ShortcutBinding.fromKey(
    LogicalKeyboardKey key, {
    bool ctrl = false,
    bool shift = false,
    bool alt = false,
    bool meta = false,
  }) => ShortcutBinding(
    keyId: key.keyId,
    ctrl: ctrl,
    shift: shift,
    alt: alt,
    meta: meta,
  );

  final int keyId;
  final bool ctrl;
  final bool shift;
  final bool alt;
  final bool meta;

  LogicalKeyboardKey get logicalKey =>
      LogicalKeyboardKey.findKeyByKeyId(keyId) ?? LogicalKeyboardKey(keyId);

  bool get hasAnyModifier => ctrl || shift || alt || meta;

  static bool isModifierKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.control ||
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.shift ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.alt ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.meta ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight ||
      key == LogicalKeyboardKey.capsLock ||
      key == LogicalKeyboardKey.numLock ||
      key == LogicalKeyboardKey.scrollLock;

  static final Set<int> _interactiveDigitKeyIds = {
    LogicalKeyboardKey.digit1.keyId,
    LogicalKeyboardKey.digit2.keyId,
    LogicalKeyboardKey.digit3.keyId,
    LogicalKeyboardKey.digit4.keyId,
    LogicalKeyboardKey.digit5.keyId,
    LogicalKeyboardKey.digit6.keyId,
    LogicalKeyboardKey.digit7.keyId,
    LogicalKeyboardKey.digit8.keyId,
    LogicalKeyboardKey.digit9.keyId,
    LogicalKeyboardKey.numpad1.keyId,
    LogicalKeyboardKey.numpad2.keyId,
    LogicalKeyboardKey.numpad3.keyId,
    LogicalKeyboardKey.numpad4.keyId,
    LogicalKeyboardKey.numpad5.keyId,
    LogicalKeyboardKey.numpad6.keyId,
    LogicalKeyboardKey.numpad7.keyId,
    LogicalKeyboardKey.numpad8.keyId,
    LogicalKeyboardKey.numpad9.keyId,
  };

  /// Keys reserved for safe exit (`Esc`) or interactive video choice digits
  /// (`1-9` without modifiers) so users cannot lock out navigation.
  bool get isProtected {
    if (keyId == LogicalKeyboardKey.escape.keyId) return true;
    if (!hasAnyModifier && _interactiveDigitKeyIds.contains(keyId)) return true;
    return false;
  }

  /// Whether [keyboard]'s currently held modifiers match this binding exactly.
  bool modifiersMatch(HardwareKeyboard keyboard) =>
      keyboard.isControlPressed == ctrl &&
      keyboard.isShiftPressed == shift &&
      keyboard.isAltPressed == alt &&
      keyboard.isMetaPressed == meta;

  /// Matches both the logical key and the exact modifier state.
  bool matchesKey(LogicalKeyboardKey key, HardwareKeyboard keyboard) =>
      key.keyId == keyId && modifiersMatch(keyboard);

  /// Matches a [KeyEvent] with exact modifier checking.
  bool matches(KeyEvent event, HardwareKeyboard keyboard) =>
      matchesKey(event.logicalKey, keyboard);

  /// Human-readable label shown on keycap buttons and tooltips.
  String get displayLabel {
    final parts = <String>[
      if (ctrl) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (meta) 'Win',
      keyDisplayLabel(logicalKey),
    ];
    return parts.join(' + ');
  }

  static String keyDisplayLabel(LogicalKeyboardKey key) {
    final id = key.keyId;
    if (id == LogicalKeyboardKey.space.keyId) return 'Space';
    if (id == LogicalKeyboardKey.arrowLeft.keyId) return '←';
    if (id == LogicalKeyboardKey.arrowRight.keyId) return '→';
    if (id == LogicalKeyboardKey.arrowUp.keyId) return '↑';
    if (id == LogicalKeyboardKey.arrowDown.keyId) return '↓';
    if (id == LogicalKeyboardKey.bracketLeft.keyId) return '[';
    if (id == LogicalKeyboardKey.bracketRight.keyId) return ']';
    if (id == LogicalKeyboardKey.comma.keyId) return ',';
    if (id == LogicalKeyboardKey.period.keyId) return '.';
    if (id == LogicalKeyboardKey.pageUp.keyId) return 'PageUp';
    if (id == LogicalKeyboardKey.pageDown.keyId) return 'PageDown';
    if (id == LogicalKeyboardKey.enter.keyId) return 'Enter';
    if (id == LogicalKeyboardKey.numpadEnter.keyId) return 'NumEnter';
    if (id == LogicalKeyboardKey.tab.keyId) return 'Tab';
    if (id == LogicalKeyboardKey.backspace.keyId) return 'Backspace';
    if (id == LogicalKeyboardKey.delete.keyId) return 'Delete';
    if (id == LogicalKeyboardKey.escape.keyId) return 'Esc';
    if (id == LogicalKeyboardKey.slash.keyId) return '/';
    if (id == LogicalKeyboardKey.backslash.keyId) return '\\';
    if (id == LogicalKeyboardKey.semicolon.keyId) return ';';
    if (id == LogicalKeyboardKey.quoteSingle.keyId) return "'";
    if (id == LogicalKeyboardKey.backquote.keyId) return '`';
    if (id == LogicalKeyboardKey.minus.keyId) return '-';
    if (id == LogicalKeyboardKey.equal.keyId) return '=';
    final label = key.keyLabel.trim();
    if (label.isNotEmpty) {
      return label.length == 1 ? label.toUpperCase() : label;
    }
    return key.debugName ?? 'Key(${key.keyId})';
  }

  Map<String, Object?> toJson() => {
    'keyId': keyId,
    'ctrl': ctrl,
    'shift': shift,
    'alt': alt,
    'meta': meta,
  };

  static ShortcutBinding? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final keyId = raw['keyId'];
    if (keyId is! int || keyId <= 0) return null;
    final ctrl = raw['ctrl'] is bool ? raw['ctrl'] as bool : false;
    final shift = raw['shift'] is bool ? raw['shift'] as bool : false;
    final alt = raw['alt'] is bool ? raw['alt'] as bool : false;
    final meta = raw['meta'] is bool ? raw['meta'] as bool : false;
    final binding = ShortcutBinding(
      keyId: keyId,
      ctrl: ctrl,
      shift: shift,
      alt: alt,
      meta: meta,
    );
    if (ShortcutBinding.isModifierKey(binding.logicalKey)) return null;
    if (binding.isProtected) return null;
    return binding;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShortcutBinding &&
          keyId == other.keyId &&
          ctrl == other.ctrl &&
          shift == other.shift &&
          alt == other.alt &&
          meta == other.meta;

  @override
  int get hashCode => Object.hash(keyId, ctrl, shift, alt, meta);

  @override
  String toString() => 'ShortcutBinding($displayLabel)';
}

@immutable
class ShortcutBindings {
  const ShortcutBindings._(this._bindings);

  const ShortcutBindings.defaults() : _bindings = const {};

  static final Map<ShortcutAction, ShortcutBinding> defaultMap =
      Map<ShortcutAction, ShortcutBinding>.unmodifiable({
        ShortcutAction.togglePlay: ShortcutBinding.fromKey(
          LogicalKeyboardKey.space,
        ),
        ShortcutAction.seekBackward: ShortcutBinding.fromKey(
          LogicalKeyboardKey.arrowLeft,
        ),
        ShortcutAction.seekForwardOrBoost: ShortcutBinding.fromKey(
          LogicalKeyboardKey.arrowRight,
        ),
        ShortcutAction.volumeUp: ShortcutBinding.fromKey(
          LogicalKeyboardKey.arrowUp,
        ),
        ShortcutAction.volumeDown: ShortcutBinding.fromKey(
          LogicalKeyboardKey.arrowDown,
        ),
        ShortcutAction.toggleMute: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyM,
        ),
        ShortcutAction.toggleFullscreen: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyF,
        ),
        ShortcutAction.toggleMonitor: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyW,
        ),
        ShortcutAction.stepFrameBack: ShortcutBinding.fromKey(
          LogicalKeyboardKey.comma,
        ),
        ShortcutAction.stepFrameForward: ShortcutBinding.fromKey(
          LogicalKeyboardKey.period,
        ),
        ShortcutAction.previousItem: ShortcutBinding.fromKey(
          LogicalKeyboardKey.bracketLeft,
        ),
        ShortcutAction.nextItem: ShortcutBinding.fromKey(
          LogicalKeyboardKey.bracketRight,
        ),
        ShortcutAction.toggleStats: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyD,
          ctrl: true,
          shift: true,
        ),
        ShortcutAction.focusSearch: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyK,
          ctrl: true,
        ),
        ShortcutAction.openCommandPalette: ShortcutBinding.fromKey(
          LogicalKeyboardKey.keyK,
          ctrl: true,
          shift: true,
        ),
      });

  /// Overrides relative to [defaultMap]. A missing key means "use default";
  /// a present `null` value means "explicitly cleared / unbound".
  final Map<ShortcutAction, ShortcutBinding?> _bindings;

  static ShortcutBinding defaultFor(ShortcutAction action) =>
      defaultMap[action]!;

  ShortcutBinding? bindingFor(ShortcutAction action) {
    if (_bindings.containsKey(action)) return _bindings[action];
    return defaultMap[action];
  }

  bool isDefault(ShortcutAction action) =>
      bindingFor(action) == defaultMap[action];

  bool get hasAnyCustomBinding {
    for (final action in ShortcutAction.values) {
      if (!isDefault(action)) return true;
    }
    return false;
  }

  bool matches(
    ShortcutAction action,
    KeyEvent event,
    HardwareKeyboard keyboard,
  ) {
    final binding = bindingFor(action);
    return binding != null && binding.matches(event, keyboard);
  }

  /// Matches the physical trigger key for the short-seek / long-press-boost
  /// action. Keeps `Numpad6` as a conflict-free fallback when the primary
  /// binding is still `ArrowRight`.
  bool isHoldBoostKey(
    LogicalKeyboardKey key, {
    bool allowNumpad6Fallback = true,
  }) {
    final binding = bindingFor(ShortcutAction.seekForwardOrBoost);
    if (binding == null) return false;
    if (key.keyId == binding.keyId) return true;
    return allowNumpad6Fallback &&
        binding.keyId == LogicalKeyboardKey.arrowRight.keyId &&
        key == LogicalKeyboardKey.numpad6;
  }

  /// Whether [keyboard]'s active modifiers satisfy the hold-boost binding.
  bool holdBoostModifiersMatch(
    LogicalKeyboardKey key,
    HardwareKeyboard keyboard,
  ) {
    final binding = bindingFor(ShortcutAction.seekForwardOrBoost);
    if (binding == null) return false;
    if (key.keyId == binding.keyId) return binding.modifiersMatch(keyboard);
    if (binding.keyId == LogicalKeyboardKey.arrowRight.keyId &&
        key == LogicalKeyboardKey.numpad6) {
      return !keyboard.isControlPressed &&
          !keyboard.isShiftPressed &&
          !keyboard.isAltPressed &&
          !keyboard.isMetaPressed;
    }
    return false;
  }

  /// Whether any action is currently explicitly bound to [key] with [keyboard]'s
  /// active modifiers. Used so custom primary bindings override hardcoded
  /// secondary/hardware fallbacks.
  bool isKeyBound(LogicalKeyboardKey key, HardwareKeyboard keyboard) {
    for (final action in ShortcutAction.values) {
      final binding = bindingFor(action);
      if (binding != null && binding.matchesKey(key, keyboard)) {
        return true;
      }
    }
    return false;
  }

  /// Returns all actions other than [action] whose active binding conflicts
  /// with [candidate] in an overlapping scope.
  List<ShortcutAction> findConflicts(
    ShortcutAction action,
    ShortcutBinding? candidate,
  ) {
    if (candidate == null) return const [];
    final conflicts = <ShortcutAction>[];
    for (final other in ShortcutAction.values) {
      if (other == action) continue;
      if (!action.scope.overlaps(other.scope)) continue;
      if (bindingFor(other) == candidate) {
        conflicts.add(other);
      }
    }
    return conflicts;
  }

  /// Updates [action] to [binding]. When [replaceConflicts] is true, any
  /// conflicting action is cleared (`null`) in the same update.
  ShortcutBindings withBinding(
    ShortcutAction action,
    ShortcutBinding? binding, {
    bool replaceConflicts = false,
  }) {
    final next = Map<ShortcutAction, ShortcutBinding?>.from(_bindings);
    if (replaceConflicts && binding != null) {
      for (final conflict in findConflicts(action, binding)) {
        next[conflict] = null;
      }
    }
    if (binding == defaultMap[action]) {
      next.remove(action);
    } else {
      next[action] = binding;
    }
    return ShortcutBindings._(Map.unmodifiable(next));
  }

  ShortcutBindings resetAction(ShortcutAction action) {
    if (!_bindings.containsKey(action)) return this;
    final next = Map<ShortcutAction, ShortcutBinding?>.from(_bindings)
      ..remove(action);
    return ShortcutBindings._(Map.unmodifiable(next));
  }

  Map<String, Object?> toJson() => {
    for (final entry in _bindings.entries)
      entry.key.name: entry.value?.toJson(),
  };

  factory ShortcutBindings.fromJson(Object? raw) {
    if (raw is! Map) return const ShortcutBindings.defaults();
    final overrides = <ShortcutAction, ShortcutBinding?>{};
    for (final action in ShortcutAction.values) {
      if (!raw.containsKey(action.name)) continue;
      final value = raw[action.name];
      if (value == null) {
        overrides[action] = null;
        continue;
      }
      final parsed = ShortcutBinding.fromJson(value);
      if (parsed != null && parsed != defaultMap[action]) {
        overrides[action] = parsed;
      }
    }
    if (overrides.isEmpty) return const ShortcutBindings.defaults();
    return ShortcutBindings._(Map.unmodifiable(overrides));
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ShortcutBindings) return false;
    for (final action in ShortcutAction.values) {
      if (bindingFor(action) != other.bindingFor(action)) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([
    for (final action in ShortcutAction.values) bindingFor(action),
  ]);
}
