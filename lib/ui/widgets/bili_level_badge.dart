import 'package:flutter/material.dart';

/// Bilibili-style level badge shared by the account popover, profile pages and
/// every comment list.
///
/// The badge stays flat and borderless: official colour ramp, compact 15x15
/// rhythm and upright type. `level == 6` plus `isSeniorMember` renders the
/// 硬核会员 variant with a restrained red gradient and a thin white bolt.
class BiliLevelBadge extends StatelessWidget {
  const BiliLevelBadge({
    super.key,
    required this.level,
    this.isSeniorMember = false,
    this.height = 15,
    this.borderRadius,
    this.expressive = false,
  });

  final int level;
  final bool isSeniorMember;
  final double height;

  /// Defaults to the compact 3px comment rhythm; the account card asks for a
  /// 6px pill so it lines up with the VIP label.
  final BorderRadius? borderRadius;

  /// Low-saturation Kirami palette for the account card. The default compact
  /// badge keeps the official high-contrast ramp used by comment lists.
  final bool expressive;

  static const _colors = <int, Color>{
    0: Color(0xFF9A9A9A),
    1: Color(0xFF9A9A9A),
    2: Color(0xFF7AC79B),
    3: Color(0xFF6BC0DB),
    4: Color(0xFFF3A060),
    5: Color(0xFFEE6A24),
    6: Color(0xFFE53E3E),
  };

  @override
  Widget build(BuildContext context) {
    final lv = level.clamp(0, 6);
    final senior = lv == 6 && isSeniorMember;
    if (expressive) return _buildExpressive(context, lv, senior);
    final badge = Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 4.5),
      decoration: BoxDecoration(
        color: senior ? null : _colors[lv],
        gradient: senior
            ? const LinearGradient(
                colors: [Color(0xFFE53935), Color(0xFFFF5252)],
              )
            : null,
        borderRadius: borderRadius ?? BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'LV',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: 8,
                    height: 1,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.5,
                  ),
                ),
                TextSpan(
                  text: '$lv',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    height: 1,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (senior) ...[
            const SizedBox(width: 2),
            const CustomPaint(size: Size(5.5, 9.5), painter: _BoltPainter()),
          ],
        ],
      ),
    );
    if (!senior) return badge;
    return Tooltip(message: '硬核会员 LV6', child: badge);
  }

  Widget _buildExpressive(BuildContext context, int lv, bool senior) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final neutral = lv < 4;
    final accent = neutral
        ? cs.onSurfaceVariant
        : switch (lv) {
            6 => dark ? const Color(0xFFF28B82) : const Color(0xFFC62828),
            5 => dark ? const Color(0xFFE6B566) : const Color(0xFF9A5B00),
            _ => dark ? const Color(0xFF7FD1BC) : const Color(0xFF2E7D6B),
          };
    final textColor = accent;
    final badge = Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: neutral
            ? cs.onSurface.withValues(alpha: 0.09)
            : accent.withValues(alpha: 0.16),
        borderRadius: borderRadius ?? BorderRadius.circular(6),
        border: Border.all(
          color: neutral
              ? cs.onSurface.withValues(alpha: 0.12)
              : accent.withValues(alpha: 0.25),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'LV',
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1,
                    fontWeight: FontWeight.w500,
                    color: textColor.withValues(alpha: 0.85),
                  ),
                ),
                TextSpan(
                  text: '$lv',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: textColor,
                  ),
                ),
              ],
            ),
          ),
          if (senior) ...[
            const SizedBox(width: 1),
            Icon(Icons.bolt_rounded, size: 11, color: textColor),
          ],
        ],
      ),
    );
    if (!senior) return badge;
    return Tooltip(message: '硬核会员 LV6', child: badge);
  }
}

class _BoltPainter extends CustomPainter {
  const _BoltPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(size.width * 0.62, 0)
      ..lineTo(size.width * 0.08, size.height * 0.54)
      ..lineTo(size.width * 0.46, size.height * 0.54)
      ..lineTo(size.width * 0.34, size.height)
      ..lineTo(size.width * 0.94, size.height * 0.42)
      ..lineTo(size.width * 0.54, size.height * 0.42)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BoltPainter oldDelegate) => false;
}
