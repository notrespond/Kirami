# PiliPala local patches

This directory vendors `canvas_danmaku` 0.3.4 (MIT, Copyright (c) 2024 Predidit)
from the pub cache so the danmaku renderer can be tuned without patching the
global pub cache. The original `LICENSE` is kept unchanged.

Patches applied for PiliPala:

- `DanmakuOption`: added `fontFamilyFallback`, `strokeColor`, `strokeJoin`,
  `strokeCap`, `shadowColor`, `shadowOffset` and `shadowBlurRadius`.
- `DmUtils.generateParagraph` / `recordDanmakuImage` /
  `recordSpecialDanmakuImg`: forward the font family fallback list; draw the
  stroke with the configured color, round joins and round caps; apply the
  configured shadow to the fill paragraph.
- `DanmakuItem.drawParagraphIfNeeded`: accepts and forwards the font, fallback,
  shadow and stroke options on the lazy cache path.
- Painters: expose the same options through `ScrollDanmakuPainter`,
  `StaticDanmakuPainter` and `SpecialDanmakuPainter`; use
  `FilterQuality.low` on pre-DPR-scaled bitmaps, draw directly onto the layer
  canvas without per-frame wrapper `PictureRecorder` allocation, and isolate
  `SpecialDanmakuPainter` updates on a dedicated tick notifier; align the drawn
  image's y position to a physical pixel using the device pixel ratio.
- `DanmakuScreen`: passes the option values to every painter and rebuilds the
  paragraph caches when fallback/shadow/stroke options change.
- `DanmakuScreen`: track positions now start empty and `addDanmaku` calls that
  arrive before the first layout (e.g. from `createdController` during
  `initState`) are ignored instead of throwing `LateInitializationError`.
- `DanmakuScreen`: scrolling/top tracks honor `area` immediately and prune
  in-flight items that fall outside the new area; bottom-fixed danmaku use a
  separate track list starting at the 18% subtitle-safe line; toggling
  `safeArea` moves existing bottom items above the line; font changes
  invalidate bitmap caches and recalculate tracks.
- `DanmakuScreen` / `DanmakuController`: added `removeWhere` so text/regex/user
  filter changes can remove matching in-flight danmaku without clearing and
  replaying the whole screen.
- `DanmakuScreen`: removed the full-screen `Opacity` wrapper (an offscreen
  composite every frame). `_opacityNotifier` now feeds the painters, and
  `BaseDanmakuPainter.paintImg` applies the alpha through `Paint.color`, the
  same image-opacity path Flutter's `paintImage` uses.
- `ScrollDanmakuPainter`: the per-frame advance is capped at 50 ms so a
  stalled frame cannot teleport every comment across the screen.
- `DanmakuScreen`: at most 80 simultaneous non-self comments; self-sent
  comments always pass; pre-check saturated tracks before paragraph shaping,
  enforce a per-tick raster time budget guard, and cache repeated bitmaps in a
  ref-counted bounded LRU cache backed by `DanmakuImageDisposer`.
- `DanmakuScreen` / `DanmakuController` / painters: advance scroll positions in
  microseconds inside `_tick` before notifying `tickListenable`, drive
  `ScrollDanmakuPainter` and `SpecialDanmakuPainter` via `CustomPainter.repaint`
  without per-frame widget rebuilds, and tighten the per-tick raster budget to
  4 ms so high-refresh playback stays smooth and synchronized with overlays.
- `BaseDanmakuPainter.paintImg`: map `drawImageRect` destination width/height
  to `img.width / devicePixelRatio` and `img.height / devicePixelRatio` so
  fractional Windows DPR scaling renders cached textures 1:1 without resampling
  shimmer while keeping subpixel scroll velocity uniform.
- `DanmakuScreen`: scale `_rasterTimeBudgetUs` (~20% of frame interval,
  clamped `1200..3000 us`) and `_rasterBudgetPerTick` (`2` at `>=100 Hz`, `3`
  below) from the display refresh rate so entering bursts do not stall
  120Hz/144Hz frames.
- `DanmakuContentItem` / `DmUtils` / `DanmakuScreen`: added optional
  `DanmakuEmote` image entries keyed by their text token. Paragraph layout
  reserves placeholder boxes (`addPlaceholder`) and `recordDanmakuImage`
  draws decoded emote images into those boxes; bitmap cache keys include the
  emote URL signature. Entries without a decoded image fall back to the
  original text token.
- `DanmakuScreen`: added optional `videoRect` so the subtitle-safe area is
  based on the actual video picture (letterbox bars excluded). When
  `safeArea` is on, `subtitleReserve = max(videoHeight * 0.18, trackHeight * 2.2)`,
  `safeBottomY = videoRect.bottom - subtitleReserve`, and
  `effectiveBottomY = min(displayAreaBottomY, safeBottomY)` applies to every
  danmaku type (scroll, top, bottom, merged `×N`, high-like). Scroll/top
  tracks must satisfy `trackTop + trackHeight <= effectiveBottomY`.
  Bottom-fixed rows start at `effectiveBottomY` and are capped at 2 stacked
  tracks (overflow dropped, never falling back into the subtitle band);
  `hideBottom` filters mode 4. Option changes via `controller.updateOption`
  or via a rebuilt `DanmakuScreen` (`didUpdateWidget`) recalculate tracks
  immediately, shift in-flight bottom rows, and prune items still inside
  `[safeBottomY, videoRect.bottom]`.
- `BaseDanmakuPainter` / `ScrollDanmakuPainter` / `StaticDanmakuPainter` /
  `SpecialDanmakuPainter`: accept `safeBottomY`; `paint()` skips items whose
  bottom edge exceeds `safeBottomY + 0.5` and wraps each draw in
  `save()/clipRect(0, 0, width, safeBottomY)/restore()` as a final guard
  without changing the stage size or smart-mask coordinates.
- `DanmakuContentItem` / `DmUtils` / `DanmakuScreen`: high-like danmaku
  (`likeCount >= 100`) now render an inline `👍 N` capsule inside the same
  cached bitmap. Its width is part of `DanmakuItem.width` (`totalWidth`) so
  scroll collision checks, same-track gaps, exit-at-left-edge timing and
  fixed top/bottom centering all use `totalWidth`. The badge height is
  `0.78 * textHeight`, centered on the text vertical center at 6px to the
  right of the text, and shares the bitmap opacity / device pixel ratio.
  `DanmakuController.syncHighLikeCounts` re-rasterizes active entries when
  late like stats arrive; `_HighLikeDanmakuPainter` was removed.
- `DanmakuScreen` typography: track pitch is measured from the shaped line
  height plus stroke and a proportional vertical gap; the first track starts
  at `topPadding = max(6.0, strokeWidth * 2 + 2.0)` and every item is
  vertically centered in its slot. `DanmakuContentItem.protocolFontSize`
  scales the selected tier by `protocolFontSize / 25.0`. On font/stroke/
  family/line-height changes, active scroll and fixed items are re-measured
  in place, reassigned to valid tracks and overlap-pruned. Scroll collision
  checks require `prevEnd + minGap <= viewWidth` plus a speed-aware
  no-catch-up test; top-fixed and scroll tracks are mutually exclusive.

Upstream `fontFamily` was already used for the eager paragraph path; the lazy
path and fallback list were not. Keep this file updated if the patch is
re-applied against a newer upstream version.
