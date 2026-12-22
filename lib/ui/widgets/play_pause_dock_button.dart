import 'package:flutter/material.dart';

import 'bili_motion.dart' show kCurveM3;
import 'morphing_play_pause_icon.dart';

/// Shared play/pause button primitive for the VOD and live player docks.
///
/// The tile requests a fixed 36×36 box and the glyph is always 20×20. All
/// states (playing, paused, buffering, hover, pressed, focused) only change
/// colors and the border radius; no scale/transform transition is used, so
/// pressing or toggling playback never moves the button or its neighbouring
/// controls. Parent dock constraints apply uniformly in every state.
class PlayPauseDockButton extends StatefulWidget {
  const PlayPauseDockButton({
    super.key,
    required this.playing,
    required this.onTap,
    this.playingTooltip = '暂停',
    this.pausedTooltip = '播放',
    this.glyphKey,
  });

  final bool playing;
  final VoidCallback onTap;
  final String playingTooltip;
  final String pausedTooltip;
  final Key? glyphKey;

  @override
  State<PlayPauseDockButton> createState() => _PlayPauseDockButtonState();
}

class _PlayPauseDockButtonState extends State<PlayPauseDockButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morphCtrl;
  late final CurvedAnimation _morphCurved;
  bool _hovered = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.playing ? 1.0 : 0.0,
    );
    _morphCurved = CurvedAnimation(parent: _morphCtrl, curve: kCurveM3);
  }

  @override
  void didUpdateWidget(covariant PlayPauseDockButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      _morphCtrl.animateTo(widget.playing ? 1.0 : 0.0);
    }
  }

  @override
  void dispose() {
    _morphCurved.dispose();
    _morphCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.playing ? 11.0 : 18.0);
    final bgAlpha = _pressed ? 0.18 : (_hovered ? 0.14 : 0.06);
    return RepaintBoundary(
      child: Tooltip(
        message: widget.playing
            ? widget.playingTooltip
            : widget.pausedTooltip,
        preferBelow: false,
        verticalOffset: 20,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: Colors.transparent,
            focusColor: Colors.transparent,
            onHover: (hovered) {
              if (_hovered != hovered) setState(() => _hovered = hovered);
            },
            onHighlightChanged: (highlighted) {
              if (_pressed != highlighted) setState(() => _pressed = highlighted);
            },
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: bgAlpha),
                borderRadius: radius,
              ),
              child: Center(
                child: AnimatedBuilder(
                  animation: _morphCurved,
                  builder: (context, _) => MorphingPlayPauseIcon(
                    key: widget.glyphKey,
                    progress: _morphCurved.value,
                    size: 20,
                    color: Colors.white.withValues(
                      alpha: _hovered ? 1.0 : 0.92,
                    ),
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
