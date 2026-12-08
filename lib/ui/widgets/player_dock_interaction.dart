import 'package:flutter/foundation.dart';

class PlayerDockInteraction extends ChangeNotifier {
  bool _hovering = false;
  bool _popoverOpen = false;
  bool _danmakuFocused = false;
  bool _dragging = false;

  bool get blocksAutoHide =>
      _hovering || _popoverOpen || _danmakuFocused || _dragging;
  bool get popoverOpen => _popoverOpen;

  VoidCallback? closePopoverCallback;

  void setHovering(bool value) => _update(() => _hovering = value);
  void setPopoverOpen(bool value) => _update(() => _popoverOpen = value);
  void closePopover() => closePopoverCallback?.call();
  void setDanmakuFocused(bool value) => _update(() => _danmakuFocused = value);
  void setDragging(bool value) => _update(() => _dragging = value);

  void _update(VoidCallback change) {
    final before = blocksAutoHide;
    change();
    if (before != blocksAutoHide) notifyListeners();
  }
}
