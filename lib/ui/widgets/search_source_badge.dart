import 'package:flutter/material.dart';

import 'search_semantic_colors.dart';

enum SearchSourceBadgeKind { bilibili, library, vod }

/// Low-saturation source badge shared by the unified search cards.
///
/// The badge is deliberately quiet: no heavy border, a 20px height, a 6px
/// radius and only a soft tinted fill, matching the account card's LV badge.
class SearchSourceBadge extends StatelessWidget {
  const SearchSourceBadge({
    super.key,
    required this.label,
    this.kind = SearchSourceBadgeKind.vod,
  });

  final String label;
  final SearchSourceBadgeKind kind;

  @override
  Widget build(BuildContext context) {
    final base = kind == SearchSourceBadgeKind.bilibili
        ? SearchSemanticColors.bili(context)
        : SearchSemanticColors.vod(context);
    final fill = kind == SearchSourceBadgeKind.bilibili
        ? SearchSemanticColors.biliFill(context)
        : SearchSemanticColors.vodFill(context);
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            height: 1,
            fontWeight: FontWeight.w500,
            color: base,
          ),
        ),
      ),
    );
  }
}
