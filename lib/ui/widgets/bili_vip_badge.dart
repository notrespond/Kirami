import 'package:flutter/material.dart';

enum BiliVipBadgeKind { vip, dolby }

/// Compact membership badge used next to restricted video qualities.
class BiliVipBadge extends StatelessWidget {
  const BiliVipBadge({super.key, this.kind = BiliVipBadgeKind.vip});

  final BiliVipBadgeKind kind;

  @override
  Widget build(BuildContext context) {
    final vip = kind == BiliVipBadgeKind.vip;
    return Container(
      height: 15,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: vip
              ? const [Color(0xFFFB7299), Color(0xFFFF5C8A)]
              : const [Color(0xFFF59E0B), Color(0xFFD97706)],
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        vip ? '大会员' : '杜比',
        style: TextStyle(
          color: vip ? Colors.white : const Color(0xFF3B1E00),
          fontSize: 9.5,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
