import 'dart:async';

import 'package:flutter/material.dart';

enum PlayerOsdType { volume, message }

class PlayerOsdData {
  const PlayerOsdData.volume({required this.volume, required this.muted})
    : type = PlayerOsdType.volume,
      text = '',
      icon = Icons.volume_up_rounded;

  const PlayerOsdData.message({required this.text, required this.icon})
    : type = PlayerOsdType.message,
      volume = 0,
      muted = false;

  final PlayerOsdType type;
  final double volume;
  final bool muted;
  final String text;
  final IconData icon;
}

/// Small state holder for the player's top-centre OSD. Repeated updates keep
/// the same overlay instance alive and only reset the hide timer.
class PlayerOsdController extends ChangeNotifier {
  PlayerOsdData? data;
  bool visible = false;
  Timer? _hideTimer;

  void showVolume(double volume, {bool? muted}) {
    final value = volume.clamp(0, 100).toDouble();
    data = PlayerOsdData.volume(volume: value, muted: muted ?? value <= 0);
    _show();
  }

  void showMessage(String text, IconData icon) {
    data = PlayerOsdData.message(text: text, icon: icon);
    _show();
  }

  void _show() {
    visible = true;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 900), () {
      visible = false;
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }
}

/// Unified player OSD at 14% from the top of the video canvas.
class PlayerOsdOverlay extends StatelessWidget {
  const PlayerOsdOverlay({super.key, required this.controller});

  final PlayerOsdController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final data = controller.data;
          if (data == null) return const SizedBox.shrink();
          final visible = controller.visible;
          final duration = Duration(milliseconds: visible ? 100 : 180);
          return Align(
            alignment: const Alignment(0, -0.72),
            child: AnimatedOpacity(
              key: const Key('player-osd-opacity'),
              opacity: visible ? 1 : 0,
              duration: duration,
              curve: Curves.easeOutCubic,
              child: AnimatedScale(
                scale: visible ? 1 : 0.95,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 100),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, child) =>
                      Opacity(opacity: value, child: child),
                  child: _PlayerOsdPill(data: data),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlayerOsdPill extends StatelessWidget {
  const _PlayerOsdPill({required this.data});

  final PlayerOsdData data;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('player-osd-overlay'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xD414141A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
      ),
      child: data.type == PlayerOsdType.volume ? _volume(cs) : _message(),
    );
  }

  Widget _volume(ColorScheme cs) {
    final muted = data.muted || data.volume <= 0;
    final value = muted ? 0.0 : data.volume.clamp(0, 100).toDouble();
    final icon = muted
        ? Icons.volume_off_rounded
        : (value < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: Colors.white.withValues(alpha: 0.92)),
        const SizedBox(width: 10),
        SizedBox(
          width: 92,
          height: 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.white.withValues(alpha: 0.16)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: value / 100,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 34,
          child: Text(
            muted ? '静音' : '${value.round()}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _message() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(data.icon, size: 16, color: Colors.white.withValues(alpha: 0.92)),
        const SizedBox(width: 8),
        Text(
          data.text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.92),
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
