import 'package:flutter/material.dart';

import '../../core/player/player_hold_boost_controller.dart';

/// Top-centered M3E status capsule shown while the user holds Right Arrow or
/// Numpad Right (`→` / `numpad6`) for temporary `2.0x` / `3.0x` playback.
///
/// Uses pure opacity fade (no `BackdropFilter`, no `ScaleTransition`), half-height
/// capsule radius (`15px`), `tabularFigures()`, and sequential chevron opacity pulse.
class PlayerSpeedBoostBadge extends StatefulWidget {
  const PlayerSpeedBoostBadge({
    super.key,
    required this.controller,
    this.topOffset = 22.0,
  });

  final PlayerHoldBoostController controller;
  final double topOffset;

  @override
  State<PlayerSpeedBoostBadge> createState() => _PlayerSpeedBoostBadgeState();
}

class _PlayerSpeedBoostBadgeState extends State<PlayerSpeedBoostBadge> {
  double _lastRate = PlayerHoldBoostController.defaultBoostRate;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final boosting = widget.controller.isBoosting;
        final rate = widget.controller.activeBoostRate;
        if (rate != null) _lastRate = rate;
        final label = '${_lastRate.toStringAsFixed(1)}x 倍速播放中';
        return Positioned(
          top: widget.topOffset,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                key: const Key('player-speed-boost-opacity'),
                opacity: boosting ? 1.0 : 0.0,
                duration: Duration(milliseconds: boosting ? 120 : 110),
                curve: Curves.easeOut,
                child: DecoratedBox(
                  key: const Key('player-speed-boost-pill'),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: SizedBox(
                    height: 30,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _BoostChevrons(active: boosting),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.94),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BoostChevrons extends StatefulWidget {
  const _BoostChevrons({required this.active});

  final bool active;

  @override
  State<_BoostChevrons> createState() => _BoostChevronsState();
}

class _BoostChevronsState extends State<_BoostChevrons>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  bool _disabled = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );
    if (widget.active) _pulse.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _disabled) return;
    _disabled = disabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _BoostChevrons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    if (!widget.active || _disabled) {
      _pulse.stop();
      _pulse.value = 0.0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  double _chevronOpacity(double phase) {
    final t = (_pulse.value + phase) % 1.0;
    final wave = t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0;
    return 0.42 + 0.58 * wave;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || _disabled) {
      return const _StaticChevronPair();
    }
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: _chevronOpacity(0.25),
            child: const Icon(
              Icons.play_arrow_rounded,
              size: 13,
              color: Colors.white,
            ),
          ),
          Transform.translate(
            offset: const Offset(-4, 0),
            child: Opacity(
              opacity: _chevronOpacity(0.0),
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 13,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StaticChevronPair extends StatelessWidget {
  const _StaticChevronPair();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.play_arrow_rounded,
          size: 13,
          color: Colors.white.withValues(alpha: 0.94),
        ),
        Transform.translate(
          offset: const Offset(-4, 0),
          child: Icon(
            Icons.play_arrow_rounded,
            size: 13,
            color: Colors.white.withValues(alpha: 0.94),
          ),
        ),
      ],
    );
  }
}
