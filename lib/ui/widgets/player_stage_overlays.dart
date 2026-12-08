import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/widgets/pili_loader.dart';
import 'video_buffering_pill.dart';

/// Thinnest obsidian canvas colour shared by the video and live stages.
const Color kBiliPlayerCanvasColor = Color(0xFF0B0B0E);

/// Sakura accent shared by every player-stage loading visual. The stage is
/// always near-black, so this stays fixed instead of following the palette.
const Color kPlayerStageLoadingAccent = Color(0xFFF49CB5);

/// Compact status capsule used for quality switching, live line switching and
/// reconnect progress. It is intentionally matte: no blur, no backdrop filter.
class BiliStatusPill extends StatelessWidget {
  const BiliStatusPill({
    super.key,
    required this.text,
    this.showSpinner = true,
    this.ringSize = 16,
  });

  final String text;
  final bool showSpinner;
  final double ringSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('player-status-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1F).withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSpinner) ...[
            PiliLoader.switchStream(
              size: ringSize,
              color: kPlayerStageLoadingAccent,
              dark: true,
            ),
            const SizedBox(width: 8),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 132, maxWidth: 260),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.90),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stage-level loading overlay with a 150ms anti-flash gate.
///
/// When the first frame lands within 150ms nothing is ever painted. Past that
/// gate the matte buffering pill fades and scales in over 180ms (`0.90 -> 1.00`);
/// the first frame then fades and scales the layer out over 150ms (`1.00 -> 0.94`)
/// before collapsing to [SizedBox.shrink].
class PlayerStageLoadingOverlay extends StatefulWidget {
  const PlayerStageLoadingOverlay({
    super.key,
    required this.active,
    required this.firstFrameReady,
    required this.phaseText,
    this.player,
    this.accentColor,
    this.speedReader,
    this.switching = false,
    this.delay = const Duration(milliseconds: 150),
    this.fadeIn = const Duration(milliseconds: 180),
    this.fadeOut = const Duration(milliseconds: 150),
  });

  final bool active;
  final bool firstFrameReady;
  final String phaseText;
  final Player? player;
  final Color? accentColor;
  final Future<double?> Function()? speedReader;
  final bool switching;
  final Duration delay;
  final Duration fadeIn;
  final Duration fadeOut;

  @override
  State<PlayerStageLoadingOverlay> createState() =>
      _PlayerStageLoadingOverlayState();
}

class _PlayerStageLoadingOverlayState extends State<PlayerStageLoadingOverlay>
    with SingleTickerProviderStateMixin {
  Timer? _delayTimer;
  late final AnimationController _visibilityCtrl;
  bool _visible = false;
  bool _gone = true;

  bool get _shouldWait => widget.active && !widget.firstFrameReady;

  @override
  void initState() {
    super.initState();
    _visibilityCtrl = AnimationController(
      vsync: this,
      duration: widget.fadeIn,
      reverseDuration: widget.fadeOut,
    )..addStatusListener(_onVisibilityStatus);
    if (_shouldWait) _armDelay();
  }

  void _onVisibilityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_visible && !_gone && mounted) {
      setState(() => _gone = true);
    }
  }

  @override
  void didUpdateWidget(covariant PlayerStageLoadingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_shouldWait) {
      if (_gone) {
        if (_delayTimer == null) _armDelay();
      } else if (!_visible) {
        _delayTimer?.cancel();
        _delayTimer = null;
        _visible = true;
        _animateVisibility(show: true);
      }
      return;
    }
    _delayTimer?.cancel();
    _delayTimer = null;
    if (_visible) {
      _visible = false;
      _animateVisibility(show: false);
    }
  }

  void _animateVisibility({required bool show}) {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disabled) {
      _visibilityCtrl.value = show ? 1.0 : 0.0;
      if (!show && !_gone && mounted) {
        setState(() => _gone = true);
      }
      return;
    }
    if (show) {
      _visibilityCtrl.forward();
    } else {
      _visibilityCtrl.reverse();
    }
  }

  void _armDelay() {
    _delayTimer?.cancel();
    _delayTimer = Timer(widget.delay, () {
      _delayTimer = null;
      if (!mounted || !_shouldWait) return;
      setState(() {
        _visible = true;
        _gone = false;
      });
      _animateVisibility(show: true);
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _visibilityCtrl.removeStatusListener(_onVisibilityStatus);
    _visibilityCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    return IgnorePointer(
      child: _StageFadeScaleTransition(
        opacityKey: const Key('player-stage-loading-opacity'),
        controller: _visibilityCtrl,
        showing: _visible,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.switching)
              const Positioned.fill(
                child: ColoredBox(color: Color(0x59000000)),
              ),
            Center(
              child: VideoBufferingPill(
                player: widget.player,
                accentColor: widget.accentColor,
                fallbackText: widget.phaseText,
                speedReader: widget.speedReader,
                pollSpeed: widget.speedReader != null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Playback buffering gate. Short stalls (<200ms) stay completely silent; a
/// longer stall fades and scales in [VideoBufferingPill] and unmounts it on recovery.
class BiliBufferingGate extends StatefulWidget {
  const BiliBufferingGate({
    super.key,
    required this.buffering,
    required this.enabled,
    this.player,
    this.accentColor,
    this.fallbackText,
    this.speedReader,
    this.delay = const Duration(milliseconds: 200),
    this.fadeIn = const Duration(milliseconds: 180),
    this.fadeOut = const Duration(milliseconds: 150),
  });

  final bool buffering;
  final bool enabled;
  final Player? player;
  final Color? accentColor;
  final String? fallbackText;
  final Future<double?> Function()? speedReader;
  final Duration delay;
  final Duration fadeIn;
  final Duration fadeOut;

  @override
  State<BiliBufferingGate> createState() => _BiliBufferingGateState();
}

class _BiliBufferingGateState extends State<BiliBufferingGate>
    with SingleTickerProviderStateMixin {
  Timer? _timer;
  late final AnimationController _visibilityCtrl;
  bool _show = false;
  bool _gone = true;

  bool get _pending => widget.enabled && widget.buffering;

  @override
  void initState() {
    super.initState();
    _visibilityCtrl = AnimationController(
      vsync: this,
      duration: widget.fadeIn,
      reverseDuration: widget.fadeOut,
    )..addStatusListener(_onVisibilityStatus);
    if (_pending) _arm();
  }

  void _onVisibilityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_show && !_gone && mounted) {
      setState(() => _gone = true);
    }
  }

  @override
  void didUpdateWidget(covariant BiliBufferingGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_pending) {
      _timer?.cancel();
      _timer = null;
      if (_show) {
        _show = false;
        _animateVisibility(show: false);
      }
      return;
    }
    if (_gone) {
      if (_timer == null) _arm();
    } else if (!_show) {
      _timer?.cancel();
      _timer = null;
      _show = true;
      _animateVisibility(show: true);
    }
  }

  void _animateVisibility({required bool show}) {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disabled) {
      _visibilityCtrl.value = show ? 1.0 : 0.0;
      if (!show && !_gone && mounted) {
        setState(() => _gone = true);
      }
      return;
    }
    if (show) {
      _visibilityCtrl.forward();
    } else {
      _visibilityCtrl.reverse();
    }
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(widget.delay, () {
      _timer = null;
      if (!mounted || !_pending) return;
      setState(() {
        _show = true;
        _gone = false;
      });
      _animateVisibility(show: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _visibilityCtrl.removeStatusListener(_onVisibilityStatus);
    _visibilityCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Never keep an invisible repeating arc/timer mounted when not buffering.
    if (_gone) return const SizedBox.shrink();
    return IgnorePointer(
      child: Center(
        child: _StageFadeScaleTransition(
          opacityKey: const Key('player-buffering-gate'),
          controller: _visibilityCtrl,
          showing: _show,
          child: VideoBufferingPill(
            player: widget.player,
            accentColor: widget.accentColor,
            fallbackText: widget.fallbackText,
            speedReader: widget.speedReader,
          ),
        ),
      ),
    );
  }
}

class _StageFadeScaleTransition extends StatelessWidget {
  const _StageFadeScaleTransition({
    required this.opacityKey,
    required this.controller,
    required this.showing,
    required this.child,
  });

  final Key opacityKey;
  final AnimationController controller;
  final bool showing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, builtChild) {
        final eased = Curves.easeOutCubic.transform(
          controller.value.clamp(0.0, 1.0),
        );
        final scale = showing ? (0.90 + 0.10 * eased) : (0.94 + 0.06 * eased);
        return Opacity(
          key: opacityKey,
          opacity: eased,
          child: Transform.scale(scale: scale, child: builtChild),
        );
      },
      child: child,
    );
  }
}
