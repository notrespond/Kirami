import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/webview/in_app_link_policy.dart';
import '../../../core/webview/vip_webview_service.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/kirami_refresh_button.dart';

/// Legacy entry retained for `/bangumi` while sharing [BiliWebViewPage].
class BangumiWebViewPage extends StatelessWidget {
  const BangumiWebViewPage({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return BiliWebViewPage(url: url, title: '官方番剧页面');
  }
}

/// Built-in Edge WebView2 page for Bilibili pages (notices, VIP, judgement,
/// security center, bangumi details) with automatic cookie sync and an
/// external-browser fallback action.
class BiliWebViewPage extends ConsumerStatefulWidget {
  const BiliWebViewPage({
    super.key,
    required this.url,
    this.title,
    this.syncBiliCookies = true,
  });

  final String url;
  final String? title;
  final bool syncBiliCookies;

  @override
  ConsumerState<BiliWebViewPage> createState() => _BiliWebViewPageState();
}

class _BiliWebViewPageState extends ConsumerState<BiliWebViewPage> {
  WebviewController? _controller;
  final _subscriptions = <StreamSubscription>[];
  bool _starting = true;
  bool _loading = true;
  String? _error;
  String? _pageTitle;
  Uri? _resolvedUri;

  String get _displayTitle {
    final live = _pageTitle?.trim();
    if (live != null && live.isNotEmpty) return live;
    final initial = widget.title?.trim();
    if (initial != null && initial.isNotEmpty) return initial;
    return '内置浏览';
  }

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    final parsed = Uri.tryParse(widget.url.trim());
    final uri = parsed == null ? null : normalizeBuiltInWebUri(parsed);
    _resolvedUri = uri;
    if (!isSupportedBuiltInWebUri(uri)) {
      setState(() {
        _starting = false;
        _loading = false;
        _error = '该页面暂不支持内置加载，请改用外部浏览器打开';
      });
      return;
    }
    try {
      await VipWebviewService.initialize();
      if (!mounted) return;
      if (widget.syncBiliCookies && shouldSyncBiliCookiesForHost(uri!.host)) {
        final client = await ref.read(networkProvider.future);
        await VipWebviewService.sync(client.cookies);
        if (!mounted) return;
      }
      final controller = WebviewController();
      _controller = controller;
      await controller.initialize();
      if (!mounted) return;
      await controller.setUserAgent(ApiConstants.userAgent);
      await controller.setPopupWindowPolicy(
        WebviewPopupWindowPolicy.sameWindow,
      );
      _subscriptions.add(
        controller.loadingState.listen((state) {
          if (mounted) {
            setState(
              () => _loading = state != LoadingState.navigationCompleted,
            );
          }
        }),
      );
      _subscriptions.add(
        controller.title.listen((value) {
          final next = value.trim();
          if (mounted && next.isNotEmpty && next != _pageTitle) {
            setState(() => _pageTitle = next);
          }
        }),
      );
      _subscriptions.add(
        controller.url.listen((value) {
          final next = Uri.tryParse(value.trim());
          if (mounted && next != null) {
            _resolvedUri = next;
          }
        }),
      );
      _subscriptions.add(
        controller.onLoadError.listen((_) {
          if (mounted) {
            setState(() {
              _loading = false;
              _error = '内置页面加载失败，请检查网络后重试或改用外部浏览器打开';
            });
          }
        }),
      );
      await controller.loadUrl(uri!.toString());
      if (mounted) setState(() => _starting = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _loading = false;
        _error = '无法启动内置网页视图：$error';
      });
    }
  }

  Future<void> _reload() async {
    final controller = _controller;
    final target = _resolvedUri;
    if (controller == null || target == null) {
      await _initialize();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    await controller.loadUrl(target.toString());
  }

  void _openExternal() {
    final target = _resolvedUri ?? Uri.tryParse(widget.url.trim());
    if (target == null) return;
    unawaited(launchExternalBrowserUri(target));
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    final controller = _controller;
    if (controller != null) unawaited(_disposeController(controller));
    super.dispose();
  }

  Future<void> _disposeController(WebviewController controller) async {
    try {
      await controller.ready;
    } catch (_) {
      return;
    }
    await controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canOpenExternal =
        _resolvedUri != null &&
        (_resolvedUri!.scheme == 'http' || _resolvedUri!.scheme == 'https');
    return Column(
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
          ),
          child: Row(
            children: [
              IconButton(
                onPressed: () {
                  if (context.canPop()) context.pop();
                },
                icon: const Icon(Icons.arrow_back_rounded, size: 19),
                tooltip: '返回',
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (canOpenExternal)
                IconButton(
                  key: const Key('webview-open-external'),
                  onPressed: _openExternal,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  tooltip: '在系统浏览器中打开',
                ),
              KiramiRefreshButton(
                loading: _loading,
                iconSize: 18,
                label: null,
                tooltip: '刷新',
                onPressed: _loading ? null : () => unawaited(_reload()),
              ),
            ],
          ),
        ),
        Expanded(child: _body(cs, canOpenExternal)),
      ],
    );
  }

  Widget _body(ColorScheme cs, bool canOpenExternal) {
    if (_starting) {
      return const Center(child: PiliLoader.page());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.public_off_rounded, size: 38, color: cs.error),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonal(
                    onPressed: () => unawaited(_reload()),
                    child: const Text('重试'),
                  ),
                  if (canOpenExternal)
                    OutlinedButton.icon(
                      onPressed: _openExternal,
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('在系统浏览器中打开'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final controller = _controller;
    if (controller == null) {
      return const Center(child: PiliLoader.page());
    }
    return Webview(controller);
  }
}
