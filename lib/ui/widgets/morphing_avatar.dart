import 'package:flutter/material.dart';

import '../../models/account.dart';
import 'bili_network_image.dart';
import 'account_avatar.dart';
import 'bili_motion.dart';

/// Account avatar that morphs between a circle and a squircle on hover, and
/// stays morphed while its account page is active.
///
/// The network image is passed to [TweenAnimationBuilder] as a static child:
/// only the outer clip radius and the active ring animate, so the picture is
/// never rebuilt or re-decoded per frame. No explicit controller is created.
class MorphingAvatar extends StatefulWidget {
  const MorphingAvatar({
    super.key,
    this.account,
    this.imageUrl,
    this.label,
    this.size = 38,
    this.active = false,
  });

  final Account? account;

  /// Optional non-account avatar, used by search UP cards.
  final String? imageUrl;

  /// Fallback label/initial when [imageUrl] is empty.
  final String? label;
  final double size;

  /// Keeps the squircle shape and shows the soft primary ring on the current
  /// account / profile page.
  final bool active;

  @override
  State<MorphingAvatar> createState() => _MorphingAvatarState();
}

class _MorphingAvatarState extends State<MorphingAvatar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final morphed = _hover || widget.active;
    final size = widget.size;
    final circleRadius = size / 2;
    final squircleRadius = size * 0.30;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: morphed ? 1 : 0),
        duration: kPopoverIn,
        curve: kCurveSpring,
        child:
            widget.account != null ||
                (widget.imageUrl == null && widget.label == null)
            ? AccountAvatar(
                account: widget.account,
                size: size,
                clip: false,
                borderRadius: BorderRadius.zero,
              )
            : _LabeledAvatar(
                imageUrl: widget.imageUrl ?? '',
                label: widget.label ?? '',
                size: size,
              ),
        builder: (context, value, avatar) {
          final radius = circleRadius + (squircleRadius - circleRadius) * value;
          return SizedBox(
            width: size,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    key: const Key('morphing-avatar-clip'),
                    borderRadius: BorderRadius.circular(radius),
                    child: avatar,
                  ),
                ),
                Positioned(
                  left: -2,
                  top: -2,
                  right: -2,
                  bottom: -2,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      key: const Key('morphing-avatar-ring'),
                      opacity: widget.active ? 1 : 0,
                      duration: kMicroMotion,
                      curve: kCurveM3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius + 2),
                          border: Border.all(
                            color: cs.primary.withValues(alpha: 0.5),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LabeledAvatar extends StatelessWidget {
  const _LabeledAvatar({
    required this.imageUrl,
    required this.label,
    required this.size,
  });

  final String imageUrl;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trimmed = label.trim();
    final initial = trimmed.isEmpty
        ? 'UP'
        : String.fromCharCode(trimmed.runes.first);
    return BiliNetworkImage(
      url: imageUrl,
      memCacheWidth: size.round(),
      preset: BiliImagePreset.avatar,
      fallback: ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Center(
          child: Text(
            initial,
            style: TextStyle(
              fontSize: size * 0.34,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
