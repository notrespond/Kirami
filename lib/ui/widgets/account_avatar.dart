import 'package:flutter/material.dart';

import '../../models/account.dart';
import 'bili_network_image.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.account,
    this.size = 38,
    this.borderRadius,
    this.clip = true,
  });

  final Account? account;
  final double size;

  /// Clip radius for the image and fallback. Defaults to a full circle.
  final BorderRadius? borderRadius;

  /// When false the caller supplies its own clip (used by [MorphingAvatar] so
  /// the image widget can stay static while the outer clip radius animates).
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(size / 2);
    final image = BiliNetworkImage(
      url: account?.avatarUrl ?? '',
      width: size,
      height: size,
      memCacheWidth: size.ceil().clamp(32, 160),
      preset: BiliImagePreset.avatar,
      fallback: _fallback(context, radius),
    );
    return SizedBox(
      width: size,
      height: size,
      child: clip ? ClipRRect(borderRadius: radius, child: image) : image,
    );
  }

  Widget _fallback(BuildContext context, BorderRadius radius) {
    final scheme = Theme.of(context).colorScheme;
    final label = account?.name.characters.firstOrNull;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
      ),
      alignment: Alignment.center,
      child: label == null
          ? Icon(
              Icons.person_outline_rounded,
              size: size * .52,
              color: scheme.onSurfaceVariant,
            )
          : Text(
              label,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: size * .38,
                fontWeight: FontWeight.w500,
              ),
            ),
    );
  }
}
