import 'dart:async';

import 'package:flutter/material.dart';

import '../../utils/first_frame_profiler.dart';
import 'player_dock_interaction.dart';

class IdleControls extends StatefulWidget {
  const IdleControls({
    super.key,
    required this.builder,
    this.enabled = true,
    this.playing = true,
    this.timeout = const Duration(milliseconds: 2200),
    this.exitTimeout = const Duration(milliseconds: 420),
    this.interaction,
  });

  final Widget Function(BuildContext context, bool visible) builder;
  final bool enabled;
  final bool playing;
  final Duration timeout;
  final Duration exitTimeout;
  final PlayerDockInteraction? interaction;

  @override
  State<IdleControls> createState() => _IdleControlsState();
}

class _IdleControlsState extends State<IdleControls> {
  bool _visible = true;
  bool _pointerInside = false;
  Timer? _timer;

  bool get _canAutoHide =>
      widget.enabled &&
      widget.playing &&
      !(widget.interaction?.blocksAutoHide ?? false);

  @override
  void initState() {
    super.initState();
    widget.interaction?.addListener(_onInteractionChanged);
    _schedule();
  }

  @override
  void didUpdateWidget(covariant IdleControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interaction != widget.interaction) {
      oldWidget.interaction?.removeListener(_onInteractionChanged);
      widget.interaction?.addListener(_onInteractionChanged);
    }
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.playing != widget.playing) {
      _activity();
    }
  }

  @override
  void dispose() {
    widget.interaction?.removeListener(_onInteractionChanged);
    _timer?.cancel();
    super.dispose();
  }

  void _onInteractionChanged() {
    if (!_canAutoHide) {
      _timer?.cancel();
      if (!_visible) {
        setState(() => _visible = true);
        FirstFrameProfiler.instance.mark('controls_show');
      }
    } else if (_visible) {
      _schedule(_pointerInside ? widget.timeout : widget.exitTimeout);
    }
  }

  void _activity() {
    if (!widget.enabled) return;
    _pointerInside = true;
    if (!_visible) {
      setState(() => _visible = true);
      FirstFrameProfiler.instance.mark('controls_show');
    }
    _schedule();
  }

  void _onExit() {
    if (!widget.enabled) return;
    _pointerInside = false;
    _schedule(widget.exitTimeout);
  }

  void _schedule([Duration? delay]) {
    _timer?.cancel();
    if (!widget.enabled || !widget.playing) {
      if (!_visible) {
        setState(() => _visible = true);
        FirstFrameProfiler.instance.mark('controls_show');
      }
      return;
    }
    _timer = Timer(delay ?? widget.timeout, () {
      if (!mounted) return;
      if (_canAutoHide && _visible) {
        setState(() => _visible = false);
        FirstFrameProfiler.instance.mark('controls_hide');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final visible = !widget.playing || _visible;
    if (!widget.enabled) return widget.builder(context, true);
    return MouseRegion(
      cursor: visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
      onEnter: (_) => _activity(),
      onHover: (_) => _activity(),
      onExit: (_) => _onExit(),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _activity(),
        onPointerMove: (_) => _activity(),
        child: widget.builder(context, visible),
      ),
    );
  }
}
