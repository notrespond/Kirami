import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/content/bili_emote_parser.dart';
import '../../core/webview/in_app_link_policy.dart';

typedef ExternalBrowserOpenCallback = Future<void> Function(Uri uri);

/// Allows widget tests to intercept external browser launches cleanly.
@visibleForTesting
ExternalBrowserOpenCallback? debugExternalLinkOpenerOverride;

class ExternalLinkPopconfirmSession {
  ExternalLinkPopconfirmSession._(this._onDismiss);

  final VoidCallback _onDismiss;
  bool _open = true;

  bool get isOpen => _open;

  void dismiss() {
    if (!_open) return;
    _open = false;
    _onDismiss();
  }
}

ExternalLinkPopconfirmSession? _activePopconfirmSession;

/// Dismisses any currently visible external link Popconfirm.
void dismissExternalLinkPopconfirm() {
  _activePopconfirmSession?.dismiss();
  _activePopconfirmSession = null;
}

/// Shows an anchored, scroll-safe Popconfirm before opening [rawUrl] in the
/// user's external browser.
///
/// The overlay renders without a full-screen blocking scrim so wheel/trackpad
/// scrolling inside comment feeds still engages immediately, and listens to
/// all ancestor [ScrollPosition]s, window metrics changes, Escape keys, and
/// outside taps to dismiss cleanly without stranding or detaching errors.
ExternalLinkPopconfirmSession? showExternalLinkPopconfirm(
  BuildContext context, {
  required String rawUrl,
  Offset? anchorPosition,
  ExternalBrowserOpenCallback? onConfirmOpen,
}) {
  final normalized = BiliEmoteParser.normalizeLinkUrl(rawUrl);
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;

  dismissExternalLinkPopconfirm();

  Offset resolvedAnchor;
  if (anchorPosition != null) {
    resolvedAnchor = anchorPosition;
  } else {
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox &&
        renderObject.hasSize &&
        renderObject.attached) {
      resolvedAnchor = renderObject.localToGlobal(
        renderObject.size.center(Offset.zero),
      );
    } else {
      final size = MediaQuery.sizeOf(context);
      resolvedAnchor = Offset(size.width / 2, size.height / 2);
    }
  }

  final scrollBindings = <
    ({
      ScrollPosition position,
      VoidCallback posListener,
      ValueListenable<bool> scrollingNotifier,
      VoidCallback scrollingListener,
    })
  >[];

  late final ExternalLinkPopconfirmSession session;
  late final OverlayEntry entry;

  void cleanup() {
    if (identical(_activePopconfirmSession, session)) {
      _activePopconfirmSession = null;
    }
    for (final binding in scrollBindings) {
      binding.position.removeListener(binding.posListener);
      binding.scrollingNotifier.removeListener(binding.scrollingListener);
    }
    scrollBindings.clear();
    if (entry.mounted) entry.remove();
    entry.dispose();
  }

  session = ExternalLinkPopconfirmSession._(cleanup);

  context.visitAncestorElements((element) {
    if (element is StatefulElement && element.state is ScrollableState) {
      final position = (element.state as ScrollableState).position;
      final startPixels = position.pixels;
      void onPosChanged() {
        if ((position.pixels - startPixels).abs() > 0.5) {
          session.dismiss();
        }
      }

      void onScrollingChanged() {
        if (position.isScrollingNotifier.value) {
          session.dismiss();
        }
      }

      position.addListener(onPosChanged);
      position.isScrollingNotifier.addListener(onScrollingChanged);
      scrollBindings.add((
        position: position,
        posListener: onPosChanged,
        scrollingNotifier: position.isScrollingNotifier,
        scrollingListener: onScrollingChanged,
      ));
    }
    return true;
  });

  final opener =
      onConfirmOpen ??
      debugExternalLinkOpenerOverride ??
      launchExternalBrowserUri;

  entry = OverlayEntry(
    builder: (overlayContext) => _ExternalLinkPopconfirmOverlay(
      uri: uri,
      anchor: resolvedAnchor,
      onDismiss: session.dismiss,
      onConfirm: () {
        session.dismiss();
        unawaited(opener(uri));
      },
    ),
  );

  _activePopconfirmSession = session;
  overlay.insert(entry);
  return session;
}

class _ExternalLinkPopconfirmOverlay extends StatefulWidget {
  const _ExternalLinkPopconfirmOverlay({
    required this.uri,
    required this.anchor,
    required this.onDismiss,
    required this.onConfirm,
  });

  final Uri uri;
  final Offset anchor;
  final VoidCallback onDismiss;
  final VoidCallback onConfirm;

  @override
  State<_ExternalLinkPopconfirmOverlay> createState() =>
      _ExternalLinkPopconfirmOverlayState();
}

class _ExternalLinkPopconfirmOverlayState
    extends State<_ExternalLinkPopconfirmOverlay>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    widget.onDismiss();
  }

  bool _handleKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onDismiss();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 120);

    return CustomSingleChildLayout(
      delegate: _PopconfirmLayoutDelegate(anchor: widget.anchor),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, opacity, child) => Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: child,
        ),
        child: TapRegion(
          onTapOutside: (_) => widget.onDismiss(),
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                widget.onDismiss();
              }
            },
            child: Material(
              key: const Key('external-link-popconfirm'),
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.45),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.38 : 0.14),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.open_in_new_rounded,
                      size: 14,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '外部打开？',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('external-link-popconfirm-cancel'),
                      onPressed: widget.onDismiss,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text(
                        '取消',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      key: const Key('external-link-popconfirm-confirm'),
                      onPressed: widget.onConfirm,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text(
                        '打开',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PopconfirmLayoutDelegate extends SingleChildLayoutDelegate {
  _PopconfirmLayoutDelegate({required this.anchor});

  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 12.0;
    const gap = 10.0;
    final maxLeft = (size.width - childSize.width - margin).clamp(
      margin,
      double.infinity,
    );
    final left = (anchor.dx - childSize.width / 2).clamp(margin, maxLeft);

    final aboveTop = anchor.dy - gap - childSize.height;
    final belowTop = anchor.dy + gap;
    final maxTop = (size.height - childSize.height - margin).clamp(
      margin,
      double.infinity,
    );
    final preferredTop = aboveTop >= margin ? aboveTop : belowTop;
    final top = preferredTop.clamp(margin, maxTop);
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _PopconfirmLayoutDelegate oldDelegate) =>
      oldDelegate.anchor != anchor;
}
