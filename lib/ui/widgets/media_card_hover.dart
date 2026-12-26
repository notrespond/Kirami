import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../utils/cover_color_extractor.dart';

/// Shared hover motion tokens for home video cards and live room cards.
const Duration kMediaCardHoverDuration = Duration(milliseconds: 180);
const Duration kMediaCardTitleDuration = Duration(milliseconds: 160);
const Duration kMediaCardPlayDuration = Duration(milliseconds: 160);
const Curve kMediaCardHoverCurve = Curves.easeOutCubic;

/// Shared geometry keeps the outer hover frame concentric with the cover.
const double kMediaCardHoverPadding = 8;
const double kMediaCardBorderWidth = 1;
const double kMediaCardCoverRadius = 10;
const double kMediaCardOuterRadius =
    kMediaCardCoverRadius + kMediaCardHoverPadding;
/// BoxDecoration borders contribute their full width to Container padding even
/// with [BorderSide.strokeAlignInside], so grids must include it in their
/// intrinsic height math instead of hard-coding compensating offsets.
const double kMediaCardSurfaceInset =
    kMediaCardHoverPadding + kMediaCardBorderWidth;

const double kMediaCardPlayBadgeSize = 44;
const double kMediaCardCoverScrimAlpha = 0.14;

/// Mobile / touch-first platforms should not keep a sticky hover highlight after
/// a tap. Desktop Windows remains hover-enabled.
bool get isTouchDevice {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
}

bool acceptsCardHoverPointer(PointerEvent event) {
  // Touch/stylus input never owns a persistent desktop hover state. Checking
  // the event kind keeps mouse/trackpad hover working on Windows and in tests.
  return event.kind == PointerDeviceKind.mouse ||
      event.kind == PointerDeviceKind.trackpad;
}

/// Theme-aware hover palette shared by [BiliVideoCard] and live cards.
class MediaCardHoverTokens {
  const MediaCardHoverTokens({
    required this.isDark,
    required this.palette,
    required this.neutralBorder,
    required this.hoverBorder,
    required this.hoverBgStart,
    required this.hoverBgEnd,
    required this.hoverGlow,
    required this.titleHoverColor,
  });

  factory MediaCardHoverTokens.resolve({
    required ColorScheme cs,
    required bool isDark,
    required Color? accentColor,
  }) {
    final palette = CoverColorExtractor.paletteFor(
      accentColor ?? cs.primary,
      isDark: isDark,
    );
    // The light hover surface must be opaque: a translucent gradient lets the
    // dashboard canvas and any shadow behind it show through, which reads as a
    // second, vertically offset card layer. Blend the cover tint onto the same
    // canvas colour used by the floating main stage.
    final lightCanvas = cs.surfaceContainerLow;
    return MediaCardHoverTokens(
      isDark: isDark,
      palette: palette,
      neutralBorder: isDark
          ? Colors.white.withValues(alpha: 0.04)
          : cs.outlineVariant.withValues(alpha: 0.45),
      hoverBorder: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : palette.hoverBorder,
      hoverBgStart: isDark
          ? cs.surfaceContainerHighest
          : Color.alphaBlend(palette.hoverBgStart, lightCanvas),
      hoverBgEnd: isDark
          ? cs.surfaceContainerHighest
          : Color.alphaBlend(palette.hoverBgEnd, lightCanvas),
      hoverGlow: isDark ? Colors.transparent : palette.hoverGlow,
      titleHoverColor: palette.hoverTitleColor,
    );
  }

  final bool isDark;
  final CoverHoverPalette palette;
  final Color neutralBorder;
  final Color hoverBorder;
  final Color hoverBgStart;
  final Color hoverBgEnd;
  final Color hoverGlow;
  final Color titleHoverColor;

  BoxDecoration decoration({required bool hovered}) {
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          hovered ? hoverBgStart : hoverBgStart.withValues(alpha: 0),
          hovered ? hoverBgEnd : hoverBgEnd.withValues(alpha: 0),
        ],
      ),
      borderRadius: BorderRadius.circular(kMediaCardOuterRadius),
      border: Border.all(
        color: hovered ? hoverBorder : neutralBorder,
        width: kMediaCardBorderWidth,
        strokeAlign: BorderSide.strokeAlignInside,
      ),
      boxShadow: [
        BoxShadow(
          color: hovered ? hoverGlow : hoverGlow.withValues(alpha: 0),
          blurRadius: 20,
          offset: Offset.zero,
          blurStyle: BlurStyle.outer,
        ),
        BoxShadow(
          color: Colors.black.withValues(
            alpha: hovered ? (isDark ? 0.18 : 0.10) : 0,
          ),
          blurRadius: 20,
          offset: Offset.zero,
          blurStyle: BlurStyle.outer,
        ),
      ],
    );
  }
}

/// Single source of truth for a media card's visible shell.
///
/// Background, border, shadow, clipping radius, padding and any hover lift all
/// live on this one [AnimatedContainer]. Callers only supply child content, so
/// there is no separate backdrop/foreground layer that can drift out of sync.
class MediaCardSurface extends StatelessWidget {
  const MediaCardSurface({
    super.key,
    this.surfaceKey,
    required this.decoration,
    required this.child,
    this.duration = kMediaCardHoverDuration,
    this.curve = kMediaCardHoverCurve,
    this.padding,
    this.clipBehavior = Clip.antiAlias,
    this.transform,
  });

  /// Key attached to the inner [AnimatedContainer] so widget tests and callers
  /// can inspect the single surface directly.
  final Key? surfaceKey;
  final BoxDecoration decoration;
  final Widget child;
  final Duration duration;
  final Curve curve;
  final EdgeInsetsGeometry? padding;
  final Clip clipBehavior;
  final Matrix4? transform;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      key: surfaceKey,
      duration: duration,
      curve: curve,
      padding: padding,
      decoration: decoration,
      clipBehavior: clipBehavior,
      transform: transform,
      transformAlignment: Alignment.center,
      child: child,
    );
  }
}

/// Extracts and caches the hover accent from a card cover with stale-result
/// guarding. Shared by the home video card and live cards.
mixin CoverHoverAccentMixin<T extends StatefulWidget> on State<T> {
  Color? _cardHoverAccent;
  String? _cardHoverCoverUrl;
  int _cardHoverExtractGeneration = 0;

  Color? get cardHoverAccent => _cardHoverAccent;

  void syncCardHoverCover(String? coverUrl) {
    if (_cardHoverCoverUrl == coverUrl) return;
    _cardHoverCoverUrl = coverUrl;
    _cardHoverAccent = null;
    _cardHoverExtractGeneration++;
  }

  /// Returns a cached accent immediately, or starts an async extraction and
  /// updates the card when it completes. Callers rebuild for the hover state.
  Color? prepareCardHoverAccent(
    String? coverUrl, {
    required Color fallbackColor,
  }) {
    if (_cardHoverCoverUrl != coverUrl) {
      _cardHoverAccent = null;
      _cardHoverExtractGeneration++;
      _cardHoverCoverUrl = coverUrl;
    }
    final cover = coverUrl?.trim() ?? '';
    if (cover.isEmpty) return null;
    final cached = CoverColorExtractor.cachedColor(cover);
    if (cached != null) {
      _cardHoverAccent = cached;
      return cached;
    }
    final generation = ++_cardHoverExtractGeneration;
    unawaited(
      CoverColorExtractor.extract(
        cover,
        fallbackColor: fallbackColor,
      ).then((color) {
        if (!mounted || generation != _cardHoverExtractGeneration) return;
        setState(() => _cardHoverAccent = color);
      }),
    );
    return null;
  }
}

/// Faint scrim placed above the cover and below the centered play badge and
/// live metric pills so white controls stay readable on bright covers.
class CardCoverHoverScrim extends StatelessWidget {
  const CardCoverHoverScrim({
    super.key,
    required this.hovered,
    this.opacityKey,
  });

  final bool hovered;
  final Key? opacityKey;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        key: opacityKey,
        opacity: hovered ? 1 : 0,
        duration: kMediaCardPlayDuration,
        curve: kMediaCardHoverCurve,
        child: ColoredBox(
          color: Colors.black.withValues(alpha: kMediaCardCoverScrimAlpha),
        ),
      ),
    );
  }
}

/// Circular matte play indicator shared with the home video card.
class CardHoverPlayBadge extends StatelessWidget {
  const CardHoverPlayBadge({
    super.key,
    required this.hovered,
    required this.tokens,
  });

  final bool hovered;
  final MediaCardHoverTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: kMediaCardPlayBadgeSize,
      height: kMediaCardPlayBadgeSize,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        shape: BoxShape.circle,
        border: Border.all(
          color: hovered
              ? tokens.hoverBorder
              : Colors.white.withValues(alpha: 0.22),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: const Icon(
        Icons.play_arrow_rounded,
        color: Colors.white,
        size: 26,
      ),
    );
  }
}

/// Pure fade hover layer for live covers: scrim + centered play badge. No
/// ScaleTransition is used, avoiding Windows glyph/SVG jitter.
class CardCoverHoverOverlay extends StatelessWidget {
  const CardCoverHoverOverlay({
    super.key,
    required this.hovered,
    required this.tokens,
    this.scrimKey,
    this.opacityKey,
    this.badgeKey,
  });

  final bool hovered;
  final MediaCardHoverTokens tokens;
  final Key? scrimKey;
  final Key? opacityKey;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CardCoverHoverScrim(hovered: hovered, opacityKey: scrimKey),
        IgnorePointer(
          child: Center(
            child: AnimatedOpacity(
              key: opacityKey,
              opacity: hovered ? 1 : 0,
              duration: kMediaCardPlayDuration,
              curve: kMediaCardHoverCurve,
              child: CardHoverPlayBadge(
                key: badgeKey,
                hovered: hovered,
                tokens: tokens,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
