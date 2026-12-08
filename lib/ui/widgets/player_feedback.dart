import 'package:flutter/material.dart';

import 'morphing_play_pause_icon.dart';

typedef PlayerFeedbackCallback = void Function(String message, IconData icon);

class PlayPauseGlyph extends StatefulWidget {
  const PlayPauseGlyph({
    super.key,
    required this.playing,
    this.size = 22,
    this.color = Colors.white,
  });

  final bool playing;
  final double size;
  final Color color;

  @override
  State<PlayPauseGlyph> createState() => _PlayPauseGlyphState();
}

class _PlayPauseGlyphState extends State<PlayPauseGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.playing ? 1 : 0,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant PlayPauseGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing == oldWidget.playing) return;
    if (widget.playing) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _curved,
    builder: (context, _) => MorphingPlayPauseIcon(
      progress: _curved.value,
      size: widget.size,
      color: widget.color,
    ),
  );
}

class FrameStepGlyph extends StatelessWidget {
  const FrameStepGlyph({
    super.key,
    required this.direction,
    this.size = 20,
    this.color = Colors.white,
  });

  final int direction;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _FrameStepPainter(direction: direction, color: color),
    ),
  );
}

class _FrameStepPainter extends CustomPainter {
  const _FrameStepPainter({required this.direction, required this.color});

  final int direction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 24;
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    final path = Path();
    if (direction < 0) {
      path
        ..moveTo(16 * unit, 5 * unit)
        ..lineTo(7 * unit, 12 * unit)
        ..lineTo(16 * unit, 19 * unit)
        ..close();
      canvas.drawPath(path, paint);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(4.8 * unit, 5 * unit, 2.2 * unit, 14 * unit),
          Radius.circular(1 * unit),
        ),
        paint,
      );
    } else {
      path
        ..moveTo(8 * unit, 5 * unit)
        ..lineTo(17 * unit, 12 * unit)
        ..lineTo(8 * unit, 19 * unit)
        ..close();
      canvas.drawPath(path, paint);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(17 * unit, 5 * unit, 2.2 * unit, 14 * unit),
          Radius.circular(1 * unit),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FrameStepPainter oldDelegate) =>
      oldDelegate.direction != direction || oldDelegate.color != color;
}

class PlayerTapRipple extends StatelessWidget {
  const PlayerTapRipple({
    super.key,
    required this.animation,
    required this.color,
  });

  final Animation<double> animation;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final value = animation.value;
      if (value <= 0.001 || value >= 0.999) {
        return const SizedBox.shrink();
      }
      final eased = Curves.easeOutCubic.transform(value);
      final scale = value < 0.35
          ? 0.62 + (1.04 - 0.62) * (value / 0.35)
          : 1.04 + (1.16 - 1.04) * ((value - 0.35) / 0.65);
      final opacity = (1 - value).clamp(0.0, 1.0);
      return IgnorePointer(
        child: Center(
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: scale,
              child: Container(
                key: const Key('player-tap-ripple'),
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.10),
                  border: Border.all(
                    color: color.withValues(alpha: 0.62),
                    width: 1.5,
                  ),
                ),
                child: CustomPaint(
                  painter: _RipplePainter(color: color, progress: eased),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _RipplePainter extends CustomPainter {
  const _RipplePainter({required this.color, required this.progress});

  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      16 + 8 * progress,
      Paint()..color = color.withValues(alpha: 0.18 * (1 - progress)),
    );
    canvas.drawCircle(
      center,
      10 + 5 * progress,
      Paint()
        ..color = color.withValues(alpha: 0.34 * (1 - progress))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _RipplePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// Centre-of-video playback hint.
///
/// This is a one-shot feedback widget: it is invisible by default and only
/// animates after the player explicitly calls [PlayerCenterPlaybackIndicatorState.trigger]
/// for a user-initiated play/pause action. It must never be tied to the
/// `playing` state, otherwise pausing leaves the glyph covering the frame.
/// The glyphs are vector-painted so they never depend on an icon font.
class PlayerCenterPlaybackIndicator extends StatefulWidget {
  const PlayerCenterPlaybackIndicator({super.key, required this.accent});

  final Color accent;

  @override
  PlayerCenterPlaybackIndicatorState createState() =>
      PlayerCenterPlaybackIndicatorState();
}

class PlayerCenterPlaybackIndicatorState
    extends State<PlayerCenterPlaybackIndicator>
    with SingleTickerProviderStateMixin {
  static const duration = Duration(milliseconds: 460);
  static const double _enterEnd = 140 / 460;
  static const double _holdEnd = 250 / 460;

  late final AnimationController _controller;
  bool _showPlay = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: duration);
    _controller.addStatusListener((status) {
      if (!mounted) return;
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        setState(() {});
      }
    });
  }

  /// Shows a single transient glyph. [isNowPlaying] is the state the user
  /// just switched to: true shows ▶, false shows ||.
  void trigger(bool isNowPlaying) {
    if (!mounted) return;
    setState(() => _showPlay = isNowPlaying);
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.status == AnimationStatus.dismissed ||
        _controller.status == AnimationStatus.completed) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value.clamp(0.0, 1.0);
            final double opacity;
            final double scale;
            final double morphT;
            if (t <= _enterEnd) {
              final p = t / _enterEnd;
              opacity = Curves.easeOut.transform(p);
              scale = 0.80 + 0.20 * Curves.easeOutBack.transform(p);
              morphT = Curves.easeOutCubic.transform(p);
            } else if (t <= _holdEnd) {
              opacity = 1.0;
              scale = 1.0;
              morphT = 1.0;
            } else {
              final p = (t - _holdEnd) / (1.0 - _holdEnd);
              final eased = Curves.easeOutCubic.transform(p);
              opacity = 1.0 - eased;
              scale = 1.0 + 0.12 * eased;
              morphT = 1.0;
            }
            // Semantics: paused -> circle (36) squashes to rounded square (22)
            // while icon splits 0.15 -> 1.0; playing -> stays circle (36) while
            // icon merges 0.85 -> 0.0.
            final double cornerRadius = _showPlay
                ? 36.0
                : 36.0 + (22.0 - 36.0) * morphT;
            final double iconProgress = _showPlay
                ? 0.85 * (1.0 - morphT)
                : 0.15 + 0.85 * morphT;
            return Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  key: const Key('player-center-indicator'),
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: const Color(0xC2141816),
                    borderRadius: BorderRadius.circular(cornerRadius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                      width: 1,
                    ),
                  ),
                  child: Center(
                    child: MorphingPlayPauseIcon(
                      key: Key(
                        _showPlay
                            ? 'player-center-play'
                            : 'player-center-pause',
                      ),
                      progress: iconProgress,
                      size: 30,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class CompactOsdPill extends StatelessWidget {
  const CompactOsdPill({
    super.key,
    required this.message,
    required this.icon,
    this.badge,
  });

  final String message;
  final IconData icon;
  final String? badge;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('player-osd-pill'),
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    decoration: BoxDecoration(
      color: const Color(0xE60E1117),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.35),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.white.withValues(alpha: 0.86)),
        const SizedBox(width: 6),
        Text(
          message,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.92),
            fontSize: 11,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (badge != null && badge!.isNotEmpty) ...[
          const SizedBox(width: 7),
          Text(
            badge!,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.54),
              fontSize: 10,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    ),
  );
}
