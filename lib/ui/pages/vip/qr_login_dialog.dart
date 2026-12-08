import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/auth/password_auth_service.dart';
import '../../../core/auth/qr_login_controller.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../models/account.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import 'captcha_overlay.dart';
import 'password_login_panel.dart';

enum _LoginTab { qr, sms, password }

class _ActiveCaptchaRequest {
  const _ActiveCaptchaRequest({
    required this.purpose,
    required this.uri,
    required this.nonce,
    required this.service,
  });

  final CaptchaPurpose purpose;
  final Uri uri;
  final String nonce;
  final PasswordAuthService service;
}

Future<bool?> showQrLogin(BuildContext context) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const QrLoginDialog(),
);

class QrLoginDialog extends ConsumerStatefulWidget {
  const QrLoginDialog({
    super.key,
    @visibleForTesting this.passwordServiceOverride,
    @visibleForTesting this.captchaBackendFactoryOverride,
    @visibleForTesting this.captchaServerOverride,
  });

  @visibleForTesting
  final PasswordAuthService? passwordServiceOverride;

  @visibleForTesting
  final CaptchaWebviewBackend Function()? captchaBackendFactoryOverride;

  @visibleForTesting
  final CaptchaLocalServer? captchaServerOverride;

  @override
  ConsumerState<QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends ConsumerState<QrLoginDialog> {
  var _smsPanelKey = GlobalKey<PasswordLoginPanelState>();
  var _passwordPanelKey = GlobalKey<PasswordLoginPanelState>();
  final _captchaOverlayKey = GlobalKey<CaptchaOverlayState>();
  int _qrVisit = 0;
  int _smsVisit = 0;
  int _passwordVisit = 0;

  QrLoginController? _controller;
  Object? _error;
  bool _initializing = false;
  int _attempt = 0;
  Timer? _initializationTimer;
  _LoginTab _tab = _LoginTab.qr;
  _ActiveCaptchaRequest? _activeCaptcha;

  CaptchaLocalServer get _captchaServer =>
      widget.captchaServerOverride ?? CaptchaLocalServer.instance;

  bool get _allowDesktopAuthTabs =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  PasswordLoginPanelState? get _currentFormPanel => switch (_tab) {
    _LoginTab.sms => _smsPanelKey.currentState,
    _LoginTab.password => _passwordPanelKey.currentState,
    _LoginTab.qr => null,
  };

  bool get _isCommitting =>
      (_controller?.committing ?? false) ||
      (_smsPanelKey.currentState?.isCommitting ?? false) ||
      (_passwordPanelKey.currentState?.isCommitting ?? false);

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize({bool retry = false}) async {
    if (_initializing) return;
    final attempt = ++_attempt;
    setState(() {
      _error = null;
      _initializing = true;
    });
    try {
      if (retry) {
        final container = ProviderScope.containerOf(context, listen: false);
        if (container.read(biliClientProvider.exists)) {
          final client = container.read(biliClientProvider);
          if (client.hasError || client.isLoading) {
            ref.invalidate(biliClientProvider);
          }
        }
        ref.invalidate(authServiceProvider);
      }
      final deadline = Completer<Never>();
      _initializationTimer = Timer(const Duration(seconds: 10), () {
        deadline.completeError(
          TimeoutException('初始化登录环境超时，请检查本地数据目录权限'),
        );
      });
      final auth = await Future.any([
        ref.read(authServiceProvider.future),
        deadline.future,
      ]);
      _initializationTimer?.cancel();
      if (!mounted || attempt != _attempt) return;
      final controller = QrLoginController(
        auth: auth,
        onAuthenticated: (account) {
          if (mounted) {
            ref.read(accountProvider.notifier).authenticated(account);
          }
        },
      );
      _controller = controller;
      controller.addListener(_changed);
      if (_tab != _LoginTab.qr) {
        controller.pausePolling();
      } else {
        await controller.start();
      }
    } catch (error) {
      if (mounted && attempt == _attempt) setState(() => _error = error);
    } finally {
      _initializationTimer?.cancel();
      if (mounted && attempt == _attempt) setState(() => _initializing = false);
    }
  }

  void _changed() {
    if (!mounted) return;
    if (_controller!.status == QrStatus.success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _attempt++;
    _initializationTimer?.cancel();
    _cancelActiveCaptcha();
    _controller?.removeListener(_changed);
    _controller?.dispose();
    super.dispose();
  }

  Future<GeetestResult> _requestCaptcha({
    required CaptchaPurpose purpose,
    required CaptchaChallenge challenge,
    required PasswordAuthService service,
  }) async {
    final handle = await _captchaServer.startChallenge(
      gt: challenge.gt,
      challenge: challenge.challenge,
      onBrowserCallbackReceived: service.onBringAppToFront,
    );
    if (!mounted) {
      _captchaServer.cancelChallenge(handle.nonce);
      throw const GeetestCancelledException();
    }
    setState(() {
      _activeCaptcha = _ActiveCaptchaRequest(
        purpose: purpose,
        uri: handle.uri,
        nonce: handle.nonce,
        service: service,
      );
    });
    try {
      return await handle.future;
    } finally {
      await _disposeAndClearCaptcha(handle.nonce);
    }
  }

  Future<void> _disposeAndClearCaptcha(String nonce) async {
    final overlay = _captchaOverlayKey.currentState;
    if (mounted && _activeCaptcha?.nonce == nonce) {
      setState(() => _activeCaptcha = null);
    }
    if (overlay != null) {
      unawaited(overlay.disposeCaptchaView());
    }
  }

  void _cancelActiveCaptcha() {
    final active = _activeCaptcha;
    unawaited(_captchaOverlayKey.currentState?.disposeCaptchaView());
    _captchaServer.cancelChallenge(active?.nonce);
    if (active != null) {
      _currentFormPanel?.cancelOngoingVerification();
    }
    if (mounted && _activeCaptcha != null) {
      setState(() => _activeCaptcha = null);
    }
  }

  void _selectTab(_LoginTab next) {
    final activeTab = _allowDesktopAuthTabs ? next : _LoginTab.qr;
    if (_tab == activeTab) return;
    _cancelActiveCaptcha();
    _currentFormPanel?.cancelOngoingVerification();
    if (_tab == _LoginTab.qr) {
      _controller?.pausePolling();
    } else if (activeTab == _LoginTab.qr) {
      _controller?.resumePolling();
    }
    setState(() {
      if (activeTab == _LoginTab.qr) {
        _qrVisit++;
      } else if (activeTab == _LoginTab.sms) {
        _smsVisit++;
        _smsPanelKey = GlobalKey<PasswordLoginPanelState>();
      } else if (activeTab == _LoginTab.password) {
        _passwordVisit++;
        _passwordPanelKey = GlobalKey<PasswordLoginPanelState>();
      }
      _tab = activeTab;
    });
  }

  void _closeDialog() {
    if (_isCommitting) return;
    _cancelActiveCaptcha();
    _currentFormPanel?.cancelOngoingVerification();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(false);
    }
  }

  void _handleEscOrClose() {
    if (_activeCaptcha != null) {
      _cancelActiveCaptcha();
      return;
    }
    if (_currentFormPanel?.isWaitingCaptcha ?? false) {
      _currentFormPanel?.cancelOngoingVerification();
      return;
    }
    _closeDialog();
  }

  void _onDesktopAuthSuccess(Account account) {
    if (!mounted) return;
    ref.read(accountProvider.notifier).authenticated(account);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final controller = _controller;
    final status = controller?.status ?? QrStatus.generating;
    final failed = _error != null || status == QrStatus.error;
    final showSwitcher = _allowDesktopAuthTabs;
    final activeTab = showSwitcher ? _tab : _LoginTab.qr;
    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth = showSwitcher
        ? math.min(448.0, math.max(320.0, screenSize.width - 32))
        : math.min(400.0, math.max(280.0, screenSize.width - 48));
    final captcha = _activeCaptcha;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _handleEscOrClose,
      },
      child: FocusScope(
        autofocus: true,
        child: PopScope(
          canPop: !_isCommitting,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) {
              _cancelActiveCaptcha();
              _currentFormPanel?.cancelOngoingVerification();
            }
          },
          child: Dialog(
            backgroundColor: scheme.surfaceContainerLow,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
            child: SizedBox(
              width: dialogWidth,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    constraints: BoxConstraints(
                      minHeight: captcha != null ? 510 : 0,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: FocusTraversalGroup(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  switch (activeTab) {
                                    _LoginTab.qr =>
                                      Icons.qr_code_scanner_rounded,
                                    _LoginTab.sms => Icons.sms_outlined,
                                    _LoginTab.password =>
                                      Icons.lock_outline_rounded,
                                  },
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    switch (activeTab) {
                                      _LoginTab.qr => '哔哩哔哩扫码登录',
                                      _LoginTab.sms => '哔哩哔哩短信登录',
                                      _LoginTab.password => '哔哩哔哩密码登录',
                                    },
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '关闭登录',
                                  onPressed: _isCommitting ? null : _closeDialog,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                            if (showSwitcher) ...[
                              const SizedBox(height: 14),
                              _LoginModeSwitcher(
                                selected: activeTab,
                                onChanged: _selectTab,
                              ),
                            ],
                            const SizedBox(height: 16),
                            ClipRect(
                              child: AnimatedSize(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                alignment: Alignment.topCenter,
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 200),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  layoutBuilder:
                                      (currentChild, previousChildren) => Stack(
                                        alignment: Alignment.topCenter,
                                        children: [
                                          for (final child in previousChildren)
                                            Positioned(
                                              left: 0,
                                              right: 0,
                                              top: 0,
                                              child: IgnorePointer(child: child),
                                            ),
                                          ?currentChild,
                                        ],
                                      ),
                                  transitionBuilder: (child, anim) =>
                                      FadeTransition(
                                        opacity: anim,
                                        child: child,
                                      ),
                                  child: switch (activeTab) {
                                    _LoginTab.qr => RepaintBoundary(
                                      key: ValueKey('qr-login-tab-$_qrVisit'),
                                      child: _buildQrBody(
                                        scheme,
                                        controller,
                                        status,
                                        failed,
                                      ),
                                    ),
                                    _LoginTab.sms => RepaintBoundary(
                                      key: ValueKey('sms-login-tab-$_smsVisit'),
                                      child: PasswordLoginPanel(
                                        key: _smsPanelKey,
                                        mode: DesktopAuthMode.sms,
                                        serviceOverride:
                                            widget.passwordServiceOverride,
                                        isCaptchaActive: () =>
                                            _activeCaptcha != null,
                                        onRequestCaptcha: _requestCaptcha,
                                        onSuccess: _onDesktopAuthSuccess,
                                        onSwitchToQr: () =>
                                            _selectTab(_LoginTab.qr),
                                        onCancelRequested: _handleEscOrClose,
                                      ),
                                    ),
                                    _LoginTab.password => RepaintBoundary(
                                      key: ValueKey(
                                        'password-login-tab-$_passwordVisit',
                                      ),
                                      child: PasswordLoginPanel(
                                        key: _passwordPanelKey,
                                        mode: DesktopAuthMode.password,
                                        serviceOverride:
                                            widget.passwordServiceOverride,
                                        isCaptchaActive: () =>
                                            _activeCaptcha != null,
                                        onRequestCaptcha: _requestCaptcha,
                                        onSuccess: _onDesktopAuthSuccess,
                                        onSwitchToQr: () =>
                                            _selectTab(_LoginTab.qr),
                                        onCancelRequested: _handleEscOrClose,
                                      ),
                                    ),
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (captcha != null)
                    CaptchaOverlay(
                      key: _captchaOverlayKey,
                      captchaUri: captcha.uri,
                      nonce: captcha.nonce,
                      server: _captchaServer,
                      backendFactory: widget.captchaBackendFactoryOverride,
                      onCancel: _cancelActiveCaptcha,
                      onFallbackOpenBrowser: (uri) =>
                          captcha.service.openCaptchaInBrowser(uri),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQrBody(
    ColorScheme scheme,
    QrLoginController? controller,
    QrStatus status,
    bool failed,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 204,
          height: 204,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (controller?.hasValidQr == true)
                QrImageView(
                  key: ValueKey(controller!.qr!.key),
                  size: 184,
                  data: controller.qr!.url,
                  version: QrVersions.auto,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.all(6),
                  semanticsLabel: '哔哩哔哩登录二维码',
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Colors.black,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Colors.black,
                  ),
                  errorStateBuilder: (_, _) => const Center(
                    child: Text(
                      '二维码绘制失败\n请刷新重试',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black87, fontSize: 12),
                    ),
                  ),
                )
              else if (!failed && status != QrStatus.expired)
                const PiliLoader.page(size: 30)
              else
                Icon(
                  status == QrStatus.expired
                      ? Icons.qr_code_2_rounded
                      : Icons.cloud_off_rounded,
                  color: Colors.blueGrey,
                  size: 68,
                ),
              if (status == QrStatus.scanned || status == QrStatus.verifying)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        color: scheme.primary,
                        size: 40,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        status == QrStatus.scanned
                            ? '扫码成功\n请在手机上确认'
                            : '正在确认登录…',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.black87,
                          fontSize: 12,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          failed
              ? loginError(_error ?? controller?.error)
              : switch (status) {
                  QrStatus.generating => '正在获取二维码…',
                  QrStatus.scanned => '已扫码，等待手机确认',
                  QrStatus.verifying => '正在登录…',
                  QrStatus.expired => '二维码已过期，请刷新后重新扫码',
                  _ => '等待扫码 · 二维码约 3 分钟内有效',
                },
          textAlign: TextAlign.center,
          style: TextStyle(
            color: failed ? scheme.error : scheme.onSurfaceVariant,
            fontSize: 12,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 14),
        TextButton.icon(
          onPressed:
              controller?.committing == true ||
                  (!failed && status == QrStatus.generating)
              ? null
              : () {
                  if (controller != null) {
                    controller.start();
                  } else {
                    _initialize(retry: true);
                  }
                },
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('刷新二维码'),
        ),
      ],
    );
  }
}

class _LoginModeSwitcher extends StatefulWidget {
  const _LoginModeSwitcher({
    required this.selected,
    required this.onChanged,
  });

  final _LoginTab selected;
  final ValueChanged<_LoginTab> onChanged;

  @override
  State<_LoginModeSwitcher> createState() => _LoginModeSwitcherState();
}

class _LoginModeSwitcherState extends State<_LoginModeSwitcher> {
  static const _springCurve = Cubic(0.34, 1.26, 0.64, 1.0);
  _LoginTab? _pressedTab;
  _LoginTab? _hoveredTab;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selectedIndex = switch (widget.selected) {
      _LoginTab.qr => 0,
      _LoginTab.sms => 1,
      _LoginTab.password => 2,
    };
    final isPressed = _pressedTab != null;
    // Inner track height = 38 - 3*2 = 32, full pill radius = 16.
    final indicatorRadius = isPressed ? 11.0 : 16.0;

    return Container(
      key: const Key('login-mode-switcher'),
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(19),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segWidth = constraints.maxWidth / 3;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 300),
                curve: _springCurve,
                left: selectedIndex * segWidth,
                top: 0,
                bottom: 0,
                width: segWidth,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(indicatorRadius),
                  ),
                ),
              ),
              Row(
                children: [
                  _buildOption(
                    tab: _LoginTab.qr,
                    label: '扫码登录',
                    scheme: scheme,
                  ),
                  _buildOption(
                    tab: _LoginTab.sms,
                    label: '验证码登录',
                    scheme: scheme,
                  ),
                  _buildOption(
                    tab: _LoginTab.password,
                    label: '密码登录',
                    scheme: scheme,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOption({
    required _LoginTab tab,
    required String label,
    required ColorScheme scheme,
  }) {
    final active = widget.selected == tab;
    final hovered = _hoveredTab == tab && !active;
    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoveredTab = tab),
        onExit: (_) {
          if (_hoveredTab == tab) setState(() => _hoveredTab = null);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressedTab = tab),
          onTapUp: (_) => setState(() => _pressedTab = null),
          onTapCancel: () => setState(() => _pressedTab = null),
          onTap: () => widget.onChanged(tab),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: hovered
                  ? scheme.onSurface.withValues(alpha: 0.06)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active
                      ? scheme.onSecondaryContainer
                      : scheme.onSurfaceVariant,
                ),
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String loginError(Object? error) => switch (error) {
  TimeoutException(:final message) => '$message，请刷新重试',
  DioException() => '网络连接失败，请检查网络后刷新二维码',
  FileSystemException(:final message) => '本地登录数据无法保存：$message',
  FormatException(:final message) => message,
  _ => '暂时无法完成登录，请刷新二维码重试',
};
