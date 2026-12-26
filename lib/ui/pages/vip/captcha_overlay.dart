import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../core/auth/captcha_local_server.dart';
import '../../../core/webview/vip_webview_service.dart';
import '../../widgets/video_buffering_pill.dart';

/// Thin controller abstraction over `webview_windows` so [CaptchaOverlay] can
/// run real WebView2 on Windows desktop and deterministic mocks in widget tests.
abstract class CaptchaWebviewBackend {
  Stream<dynamic> get webMessage;
  Stream<LoadingState> get loadingState;

  Future<void> initialize();
  Future<void> setBackgroundColor(Color color);
  Future<void> setPopupWindowPolicy(WebviewPopupWindowPolicy policy);
  Future<void> loadUrl(String url);
  Widget buildWidget();
  Future<void> dispose();
}

class WindowsCaptchaWebviewBackend implements CaptchaWebviewBackend {
  final WebviewController _controller = WebviewController();
  bool _disposed = false;

  @override
  Stream<dynamic> get webMessage => _controller.webMessage;

  @override
  Stream<LoadingState> get loadingState => _controller.loadingState;

  @override
  Future<void> initialize() async {
    await VipWebviewService.initialize();
    await _controller.initialize();
  }

  @override
  Future<void> setBackgroundColor(Color color) =>
      _controller.setBackgroundColor(color);

  @override
  Future<void> setPopupWindowPolicy(WebviewPopupWindowPolicy policy) =>
      _controller.setPopupWindowPolicy(policy);

  @override
  Future<void> loadUrl(String url) => _controller.loadUrl(url);

  @override
  Widget buildWidget() => Webview(_controller, width: 386, height: 418);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _controller.dispose();
    } catch (_) {}
  }
}

/// Matte scrim + `386 x 418` transparent WebView2 Geetest overlay rendered
/// directly inside the login dialog. Falls back cleanly to the system browser
/// if WebView2 Runtime is missing or initialization fails.
class CaptchaOverlay extends StatefulWidget {
  const CaptchaOverlay({
    super.key,
    required this.captchaUri,
    required this.nonce,
    required this.server,
    required this.onCancel,
    required this.onFallbackOpenBrowser,
    this.backendFactory,
  });

  final Uri captchaUri;
  final String nonce;
  final CaptchaLocalServer server;
  final VoidCallback onCancel;
  final Future<void> Function(Uri uri) onFallbackOpenBrowser;
  final CaptchaWebviewBackend Function()? backendFactory;

  @override
  State<CaptchaOverlay> createState() => CaptchaOverlayState();
}

class CaptchaOverlayState extends State<CaptchaOverlay> {
  CaptchaWebviewBackend? _backend;
  StreamSubscription<dynamic>? _messageSub;
  StreamSubscription<LoadingState>? _loadingSub;
  Timer? _revealFallbackTimer;

  bool _initialized = false;
  bool _canvasReady = false;
  bool _browserFallback = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_mountWebview());
  }

  @override
  void didUpdateWidget(covariant CaptchaOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nonce != widget.nonce ||
        oldWidget.captchaUri != widget.captchaUri) {
      unawaited(disposeCaptchaView().then((_) {
        if (mounted && !_disposed) unawaited(_mountWebview());
      }));
    }
  }

  Future<void> _mountWebview() async {
    final backend =
        (widget.backendFactory ?? () => WindowsCaptchaWebviewBackend())();
    _backend = backend;
    try {
      await backend.initialize();
      if (!mounted || _disposed || !identical(_backend, backend)) {
        await backend.dispose();
        return;
      }
      await backend.setBackgroundColor(Colors.transparent);
      await backend.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      _messageSub = backend.webMessage.listen(
        _handleMessage,
        onError: (_) {},
      );
      _loadingSub = backend.loadingState.listen((state) {
        if (state == LoadingState.navigationCompleted &&
            !_canvasReady &&
            _revealFallbackTimer == null) {
          _revealFallbackTimer = Timer(const Duration(milliseconds: 2200), () {
            if (mounted && !_disposed && !_canvasReady) {
              setState(() => _canvasReady = true);
            }
          });
        }
      });
      await backend.loadUrl(widget.captchaUri.toString());
      if (!mounted || _disposed || !identical(_backend, backend)) {
        await backend.dispose();
        return;
      }
      setState(() => _initialized = true);
    } catch (error) {
      debugPrint('[captcha] WebView2 fallback triggered: $error');
      await disposeCaptchaView();
      if (!mounted || _disposed) return;
      setState(() => _browserFallback = true);
      try {
        await widget.onFallbackOpenBrowser(widget.captchaUri);
      } catch (_) {}
    }
  }

  void _handleMessage(dynamic raw) {
    Map<dynamic, dynamic>? decoded;
    if (raw is Map) {
      decoded = raw;
    } else if (raw is String && raw.trim().isNotEmpty) {
      try {
        final value = jsonDecode(raw);
        if (value is Map) decoded = value;
      } catch (_) {}
    }
    if (decoded == null) return;
    final reqNonce = decoded['nonce']?.toString() ?? '';
    if (reqNonce != widget.nonce) return;

    final type = decoded['type']?.toString() ?? '';
    if (type == 'ready') {
      _revealFallbackTimer?.cancel();
      _revealFallbackTimer = null;
      if (mounted && !_canvasReady) {
        setState(() => _canvasReady = true);
      }
      return;
    }
    widget.server.handleWebMessage(decoded);
  }

  /// Disposes the underlying WebView2 controller and removes its platform view.
  Future<void> disposeCaptchaView() async {
    _revealFallbackTimer?.cancel();
    _revealFallbackTimer = null;
    final msgSub = _messageSub;
    _messageSub = null;
    final loadSub = _loadingSub;
    _loadingSub = null;
    final backend = _backend;
    _backend = null;
    _initialized = false;
    _canvasReady = false;
    if (msgSub != null) unawaited(msgSub.cancel());
    if (loadSub != null) unawaited(loadSub.cancel());
    if (backend != null) {
      await backend.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(disposeCaptchaView());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final backend = _backend;
    return Positioned.fill(
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const Key('captcha-overlay-scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCancel,
              child: const ColoredBox(color: Color(0x66000000)),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: SizedBox(
                      key: const Key('captcha-host'),
                      width: 386,
                      height: 418,
                      child: _browserFallback
                          ? _BrowserFallbackCard(
                              onReopen: () => unawaited(
                                widget.onFallbackOpenBrowser(widget.captchaUri),
                              ),
                            )
                          : Stack(
                              alignment: Alignment.center,
                              children: [
                                if (_initialized && backend != null)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      ignoring: !_canvasReady,
                                      child: AnimatedOpacity(
                                        opacity: _canvasReady ? 1 : 0,
                                        duration: const Duration(
                                          milliseconds: 160,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          child: backend.buildWidget(),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (!_canvasReady)
                                  Container(
                                    width: 64,
                                    height: 64,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: ElasticArcLoader(
                                      size: 26,
                                      strokeWidth: 2.5,
                                      color: cs.primary,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _M3eCancelChip(
                    key: const Key('captcha-overlay-cancel'),
                    onTap: widget.onCancel,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BrowserFallbackCard extends StatelessWidget {
  const _BrowserFallbackCard({required this.onReopen});

  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        width: 312,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.open_in_browser_rounded, size: 30, color: cs.primary),
            const SizedBox(height: 12),
            Text(
              '已在系统浏览器打开人机验证',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '当前环境未检测到内置 WebView2 运行时，请在浏览器完成后自动返回 Kirami。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextButton(
              key: const Key('captcha-fallback-reopen'),
              onPressed: onReopen,
              child: const Text('重新打开验证页'),
            ),
          ],
        ),
      ),
    );
  }
}

class _M3eCancelChip extends StatefulWidget {
  const _M3eCancelChip({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_M3eCancelChip> createState() => _M3eCancelChipState();
}

class _M3eCancelChipState extends State<_M3eCancelChip> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radiusValue = _pressed ? 10.0 : (_hover ? 12.0 : 18.0);
    final radius = BorderRadius.circular(radiusValue);
    final bg = _pressed || _hover
        ? Color.alphaBlend(
            cs.onSurface.withValues(alpha: _pressed ? 0.14 : 0.08),
            cs.surfaceContainerLow,
          )
        : cs.surfaceContainerLow;
    return AnimatedScale(
      scale: _pressed ? 0.96 : 1.0,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(color: bg, borderRadius: radius),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashColor: Colors.transparent,
            onHover: (v) {
              if (_hover != v) setState(() => _hover = v);
            },
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: widget.onTap,
            child: Center(
              widthFactor: 1,
              child: Text(
                '取消',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
