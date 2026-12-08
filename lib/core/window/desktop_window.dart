import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

class DesktopWindow {
  DesktopWindow._(this._window);
  const DesktopWindow.disabled() : _window = null;

  final Window? _window;
  bool get enabled => _window != null;

  static DesktopWindow initialize() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) {
      return const DesktopWindow.disabled();
    }
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      throw StateError('Windows application window is unavailable');
    }
    // The native runner already creates the window with the title "Kirami";
    // setting it again costs an extra native round-trip for no change.
    window.titleBarStyle = TitleBarStyle.hidden;
    window.minimumSize = const Size(360, 560).toNative();
    window.setSize(const Size(1120, 720).toNative(), false);
    window.center();
    return DesktopWindow._(window);
  }

  void show() {
    _window?.show();
    _window?.focus();
  }

  /// Restores (if minimized), raises and focuses the Kirami window.
  void bringToFront() {
    final window = _window;
    if (window == null) return;
    if (window.isMinimized) {
      window.restore();
    }
    window.show();
    window.focus();
  }

  void setFullScreen(bool value) => _window?.isFullScreen = value;

  bool get isFullScreen => _window?.isFullScreen ?? false;

  bool get isMaximized => _window?.isMaximized ?? false;

  /// Pre-fullscreen placement used to restore a non-maximized window.
  Rect? get bounds {
    final window = _window;
    if (window == null) return null;
    return window.bounds.toRect();
  }

  void setBounds(Rect bounds) {
    _window?.bounds = bounds.toNative();
  }

  void maximize() => _window?.maximize();

  void unmaximize() => _window?.unmaximize();

  ListenerId? addWindowListener(
    FutureOr<void> Function(WindowEvent event) listener,
  ) => _window?.addListener(listener);

  void removeWindowListener(ListenerId listener) {
    _window?.removeListener(listener);
  }

  void minimize() => _window?.minimize();
  void close() => _window?.close();
  void drag() => _window?.startDragging();
  void toggleMaximize() {
    if (_window?.isMaximized ?? false) {
      _window?.unmaximize();
    } else {
      _window?.maximize();
    }
  }
}
