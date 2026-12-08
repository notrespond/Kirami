import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:webview_windows/webview_windows.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/network/cookie_service.dart';
import '../../../core/webview/vip_webview_service.dart';

class VipCheckoutDialog extends StatefulWidget {
  const VipCheckoutDialog({
    super.key,
    required this.cookies,
    required this.onRefresh,
  });
  final CookieService cookies;
  final Future<void> Function() onRefresh;
  @override
  State<VipCheckoutDialog> createState() => _VipCheckoutDialogState();
}

class _VipCheckoutDialogState extends State<VipCheckoutDialog> {
  WebviewController? _controller;
  final _subscriptions = <StreamSubscription>[];
  Timer? _timer;
  bool _starting = true;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _refresh() async {
    if (_refreshing || !mounted) return;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _initialize() async {
    try {
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) {
        throw UnsupportedError('官方收银台当前支持 Windows');
      }
      await VipWebviewService.initialize();
      if (!mounted) return;
      final controller = WebviewController();
      _controller = controller;
      await controller.initialize();
      if (!mounted) return;
      await controller.setUserAgent(ApiConstants.userAgent);
      await controller.setPopupWindowPolicy(
        WebviewPopupWindowPolicy.sameWindow,
      );
      await VipWebviewService.sync(widget.cookies);
      if (!mounted) return;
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
        controller.onLoadError.listen((_) {
          if (mounted) {
            setState(() {
              _loading = false;
              _error = '官方页面加载失败，请检查网络后重试';
            });
          }
        }),
      );
      await controller.loadUrl(ApiConstants.vipCheckout);
      if (mounted) {
        _timer = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
        setState(() => _starting = false);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _starting = false;
          _loading = false;
          _error = error.code == 'runtime_missing'
              ? '未安装 Microsoft Edge WebView2 Runtime，无法打开官方收银台'
              : '无法初始化内置浏览器：${error.message ?? error.code}';
        });
      }
    } on FileSystemException catch (error) {
      if (mounted) {
        setState(() {
          _starting = false;
          _loading = false;
          _error = '无法创建内置浏览器数据目录：${error.message}';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _starting = false;
          _loading = false;
          _error = '无法打开官方收银台，请检查网络后重试';
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    final controller = _controller;
    if (controller != null) unawaited(_disposeController(controller));
    super.dispose();
  }

  Future<void> _disposeController(WebviewController controller) async {
    // initialize() may still be completing after the dialog was closed.
    try {
      await controller.ready;
    } catch (_) {
      return;
    }
    await controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      child: SizedBox(
        width: 1060,
        height: size.height - 60,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    color: scheme.primary,
                    size: 19,
                  ),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      '大会员续费',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新会员状态',
                    onPressed: _refreshing ? null : _refresh,
                    icon: const Icon(Icons.sync_rounded, size: 19),
                  ),
                  IconButton(
                    tooltip: '关闭收银台',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                '哔哩哔哩官方页面 · 支付后自动更新会员状态',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 40,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () async {
                                final controller = _controller;
                                if (controller?.value.isInitialized == true) {
                                  setState(() {
                                    _error = null;
                                    _loading = true;
                                  });
                                  try {
                                    await VipWebviewService.sync(
                                      widget.cookies,
                                    );
                                    if (!mounted) return;
                                    await controller!.loadUrl(
                                      ApiConstants.vipCheckout,
                                    );
                                    _timer ??= Timer.periodic(
                                      const Duration(seconds: 15),
                                      (_) => _refresh(),
                                    );
                                  } catch (_) {
                                    if (mounted) {
                                      setState(() {
                                        _loading = false;
                                        _error = '登录状态同步或官方页面加载失败，请重新打开收银台';
                                      });
                                    }
                                  }
                                } else {
                                  Navigator.of(context).pop();
                                }
                              },
                              child: const Text('重试 / 返回'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _starting
                  ? const Center(child: PiliLoader.page(size: 30))
                  : ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(24),
                      ),
                      child: Webview(_controller!),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
