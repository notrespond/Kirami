import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart' show TitleBarStyle;

import '../core/storage/mini_pip_preferences_store.dart';
import 'app_providers.dart';

enum MiniPipMode { window, capsule }

enum MiniPipCorner { topLeft, topRight, bottomLeft, bottomRight }

enum MiniPipPresentation { overlay, desktopPinned }

class MiniPipState {
  const MiniPipState({
    this.visible = false,
    this.mode = MiniPipMode.window,
    this.presentation = MiniPipPresentation.overlay,
    this.corner = MiniPipCorner.bottomRight,
    this.width = defaultWidth,
  });

  static const double defaultWidth = 304;
  static const double minWidth = 240;
  static const double maxWidth = 480;
  static const double capsuleWidth = 210;
  static const double capsuleHeight = 44;
  static const double safeMargin = 16;

  final bool visible;
  final MiniPipMode mode;
  final MiniPipPresentation presentation;
  final MiniPipCorner corner;
  final double width;

  bool get capsule => mode == MiniPipMode.capsule;
  bool get pinned => presentation == MiniPipPresentation.desktopPinned;

  double get currentWidth => capsule ? capsuleWidth : width;
  double get windowHeight => width * 9 / 16;
  double get height => capsule ? capsuleHeight : windowHeight;

  MiniPipState copyWith({
    bool? visible,
    MiniPipMode? mode,
    MiniPipPresentation? presentation,
    MiniPipCorner? corner,
    double? width,
  }) {
    return MiniPipState(
      visible: visible ?? this.visible,
      mode: mode ?? this.mode,
      presentation: presentation ?? this.presentation,
      corner: corner ?? this.corner,
      width: width ?? this.width,
    );
  }
}

final initialMiniPipWidthProvider = Provider<double>(
  (ref) => MiniPipState.defaultWidth,
);

final miniPipPreferencesStoreProvider = Provider<MiniPipPreferencesStore>(
  (ref) => MiniPipPreferencesStore(),
);

final miniPipProvider = NotifierProvider<MiniPipController, MiniPipState>(
  MiniPipController.new,
);

class MiniPipController extends Notifier<MiniPipState> {
  Timer? _widthSaveTimer;
  double? _pendingWidth;
  MiniPipPreferencesStore? _store;

  Rect? _savedBounds;
  Size? _savedMinimumSize;
  bool _savedMaximized = false;
  bool _savedFullScreen = false;
  bool _savedResizable = true;
  bool _savedFrameless = false;
  bool _savedAlwaysOnTop = false;
  double _savedAspectRatio = 0;
  TitleBarStyle? _savedTitleBarStyle;

  @override
  MiniPipState build() {
    final store = ref.read(miniPipPreferencesStoreProvider);
    _store = store;
    ref.onDispose(() {
      _widthSaveTimer?.cancel();
      _widthSaveTimer = null;
      final pending = _pendingWidth;
      _pendingWidth = null;
      if (pending != null) {
        unawaited(store.saveWidth(pending));
      }
    });
    final initial = _clampWidth(ref.read(initialMiniPipWidthProvider));
    return MiniPipState(width: initial);
  }

  static double _clampWidth(double value) =>
      value.clamp(MiniPipState.minWidth, MiniPipState.maxWidth).toDouble();

  void open() {
    if (state.pinned) {
      _restoreDesktopWindow();
      _clearSavedWindowState();
    }
    state = MiniPipState(width: state.width);
    state = state.copyWith(visible: true);
  }

  void close() {
    if (state.pinned) {
      _restoreDesktopWindow();
      _clearSavedWindowState();
    }
    final width = state.width;
    state = MiniPipState(width: width);
  }

  void setCorner(MiniPipCorner corner) {
    if (!state.visible || state.corner == corner) return;
    state = state.copyWith(corner: corner);
  }

  void setWidth(double width) {
    final next = _clampWidth(width);
    if ((state.width - next).abs() < 0.01) return;
    final mode = state.mode;
    state = state.copyWith(width: next);
    if (state.pinned && mode == MiniPipMode.window) {
      _resizePinnedWindow(next, next * 9 / 16);
    }
    _scheduleWidthSave(next);
  }

  void collapse() {
    if (!state.visible || state.capsule) return;
    state = state.copyWith(mode: MiniPipMode.capsule);
    if (state.pinned) {
      _resizePinnedWindow(
        MiniPipState.capsuleWidth,
        MiniPipState.capsuleHeight,
      );
    }
  }

  void expandWindow() {
    if (!state.visible || !state.capsule) return;
    state = state.copyWith(mode: MiniPipMode.window);
    if (state.pinned) {
      _resizePinnedWindow(state.width, state.windowHeight);
    }
  }

  /// Shrinks the app window into a frameless always-on-top desktop mini window.
  ///
  /// window_manager/nativeapi window geometry is expressed in logical pixels,
  /// the same coordinate space used by Flutter widgets, so no DPR scaling is
  /// applied to bounds or margins.
  bool enterPinnedDesktop() {
    if (!state.visible || state.pinned) return false;
    final desktop = ref.read(desktopWindowProvider);
    if (!desktop.enabled) return false;
    _savedMinimumSize = desktop.minimumSize;
    _savedMaximized = desktop.isMaximized;
    _savedFullScreen = desktop.isFullScreen;
    _savedResizable = desktop.isResizable;
    _savedFrameless = desktop.isFrameless;
    _savedAlwaysOnTop = desktop.isAlwaysOnTop;
    _savedAspectRatio = desktop.aspectRatio;
    _savedTitleBarStyle = desktop.titleBarStyle;
    // Only normal windows have restore bounds distinct from maximized /
    // fullscreen placement. When leaving fullscreen, Windows restores the
    // normal placement; capture it before shrinking into the mini window.
    final wasFullScreen = desktop.isFullScreen;
    final wasMaximized = desktop.isMaximized;
    _savedBounds = wasFullScreen || wasMaximized ? null : desktop.bounds;

    if (wasFullScreen) desktop.setFullScreen(false);
    if (wasMaximized) desktop.unmaximize();
    if (wasFullScreen && !wasMaximized) {
      _savedBounds = desktop.bounds ?? _savedBounds;
    }
    desktop.setMinimumSize(const Size(200, 40));
    desktop.setFrameless(true);
    desktop.setResizable(false);
    desktop.setAspectRatio(0);
    desktop.setAlwaysOnTop(true);

    final base = desktop.bounds ?? _savedBounds;
    final logicalWidth = state.currentWidth;
    final logicalHeight = state.height;
    const margin = MiniPipState.safeMargin;
    if (base != null) {
      final left = (base.right - logicalWidth - margin)
          .clamp(base.left, double.infinity)
          .toDouble();
      final top = (base.top + margin)
          .clamp(base.top, double.infinity)
          .toDouble();
      desktop.setBounds(Rect.fromLTWH(left, top, logicalWidth, logicalHeight));
    }
    state = state.copyWith(presentation: MiniPipPresentation.desktopPinned);
    return true;
  }

  void exitPinnedDesktop() {
    if (!state.pinned) return;
    _restoreDesktopWindow();
    _clearSavedWindowState();
    state = state.copyWith(presentation: MiniPipPresentation.overlay);
  }

  bool togglePinnedDesktop() {
    if (state.pinned) {
      exitPinnedDesktop();
      return false;
    }
    return enterPinnedDesktop();
  }

  /// Live resize of the pinned native window while dragging the resize corner.
  /// The final width is committed with [setWidth] on pointer up.
  void resizePinnedWindowForDrag(double logicalWidth) {
    if (!state.pinned) return;
    final next = _clampWidth(logicalWidth);
    final height = state.capsule ? MiniPipState.capsuleHeight : next * 9 / 16;
    _resizePinnedWindow(next, height);
  }

  void _resizePinnedWindow(double logicalWidth, double logicalHeight) {
    final desktop = ref.read(desktopWindowProvider);
    if (!desktop.enabled) return;
    final current = desktop.bounds;
    if (current == null) return;
    desktop.setBounds(
      Rect.fromLTWH(current.left, current.top, logicalWidth, logicalHeight),
    );
  }

  void _restoreDesktopWindow() {
    final desktop = ref.read(desktopWindowProvider);
    if (!desktop.enabled) return;
    desktop.setAlwaysOnTop(_savedAlwaysOnTop);
    desktop.setAspectRatio(_savedAspectRatio);
    desktop.setMinimumSize(_savedMinimumSize ?? const Size(360, 560));
    desktop.setFrameless(_savedFrameless);
    final savedStyle = _savedTitleBarStyle;
    if (savedStyle != null) desktop.setTitleBarStyle(savedStyle);
    desktop.setResizable(_savedResizable);
    if (_savedMaximized) {
      desktop.maximize();
    } else if (_savedBounds != null) {
      desktop.setBounds(_savedBounds!);
    }
    if (_savedFullScreen) desktop.setFullScreen(true);
  }

  void _clearSavedWindowState() {
    _savedBounds = null;
    _savedMinimumSize = null;
    _savedMaximized = false;
    _savedFullScreen = false;
    _savedResizable = true;
    _savedFrameless = false;
    _savedAlwaysOnTop = false;
    _savedAspectRatio = 0;
    _savedTitleBarStyle = null;
  }

  void _scheduleWidthSave(double width) {
    _pendingWidth = width;
    _widthSaveTimer?.cancel();
    _widthSaveTimer = Timer(const Duration(milliseconds: 300), () {
      _widthSaveTimer = null;
      final pending = _pendingWidth;
      _pendingWidth = null;
      if (pending == null) return;
      final store = _store;
      if (store != null) unawaited(store.saveWidth(pending));
    });
  }
}
