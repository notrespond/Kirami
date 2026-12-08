# Kirami local patches

This directory vendors `canvas_danmaku` 0.3.4 (MIT, Copyright (c) 2024 Predidit)
from the pub cache so the danmaku renderer can be tuned without patching the
global pub cache. The original `LICENSE` is kept unchanged.

Patches applied for Kirami:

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

Upstream `fontFamily` was already used for the eager paragraph path; the lazy
path and fallback list were not. Keep this file updated if the patch is
re-applied against a newer upstream version.
