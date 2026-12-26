import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/password_auth_service.dart';
import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_text_context_menu.dart';
import '../../../models/account.dart';
import '../../../providers/account_provider.dart';
import '../../widgets/video_buffering_pill.dart';

enum DesktopAuthMode { sms, password }

enum _PanelStage { form, verifyingCaptcha, submittingLogin, riskSmsVerify }

typedef CaptchaRequestCallback = Future<GeetestResult> Function({
  required CaptchaPurpose purpose,
  required CaptchaChallenge challenge,
  required PasswordAuthService service,
});

const _countryDialCodes = <(int cid, String label)>[
  (86, '+86 中国大陆'),
  (852, '+852 中国香港'),
  (853, '+853 中国澳门'),
  (886, '+886 中国台湾'),
  (1, '+1 美国 / 加拿大'),
  (81, '+81 日本'),
  (82, '+82 韩国'),
  (44, '+44 英国'),
  (65, '+65 新加坡'),
  (60, '+60 马来西亚'),
  (61, '+61 澳大利亚'),
];

/// Windows desktop SMS & password login panel integrated with Kirami's built-in
/// Geetest overlay. Defers IME focus until after tab transitions settle so
/// switching tabs never stutters on Windows.
class PasswordLoginPanel extends ConsumerStatefulWidget {
  const PasswordLoginPanel({
    super.key,
    this.mode = DesktopAuthMode.password,
    required this.onSuccess,
    required this.onSwitchToQr,
    required this.onCancelRequested,
    required this.onRequestCaptcha,
    this.isCaptchaActive,
    this.serviceOverride,
  });

  final DesktopAuthMode mode;
  final ValueChanged<Account> onSuccess;
  final VoidCallback onSwitchToQr;
  final VoidCallback onCancelRequested;
  final CaptchaRequestCallback onRequestCaptcha;
  final bool Function()? isCaptchaActive;
  final PasswordAuthService? serviceOverride;

  @override
  ConsumerState<PasswordLoginPanel> createState() => PasswordLoginPanelState();
}

class PasswordLoginPanelState extends ConsumerState<PasswordLoginPanel> {
  final _accountCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _smsLoginCodeCtrl = TextEditingController();
  final _riskSmsCodeCtrl = TextEditingController();

  final _accountFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _phoneFocus = FocusNode();
  final _smsLoginCodeFocus = FocusNode();
  final _riskSmsFocus = FocusNode();
  final _cidKey = GlobalKey();

  _PanelStage _stage = _PanelStage.form;
  int _cid = 86;
  bool _obscurePassword = true;
  bool _busySmsSend = false;
  bool _busySmsVerify = false;
  String? _error;

  CancelToken? _cancelToken;
  Timer? _focusTimer;

  // Direct SMS login state
  String _smsLoginCaptchaKey = '';
  int _smsLoginCountdown = 0;
  Timer? _smsLoginTimer;

  // Risk-control secondary SMS state (after password login status == 2)
  SmsRiskContext? _risk;
  String _riskCaptchaKey = '';
  int _riskCountdown = 0;
  Timer? _riskTimer;

  bool get isWaitingCaptcha => _stage == _PanelStage.verifyingCaptcha;
  bool get isCommitting =>
      _stage == _PanelStage.submittingLogin || _busySmsVerify;

  @override
  void initState() {
    super.initState();
    for (final ctrl in [
      _accountCtrl,
      _passwordCtrl,
      _phoneCtrl,
      _smsLoginCodeCtrl,
      _riskSmsCodeCtrl,
    ]) {
      ctrl.addListener(_onFieldChanged);
    }
    _scheduleDeferredFocus();
  }

  @override
  void didUpdateWidget(covariant PasswordLoginPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _cleanupAsync();
      if (oldWidget.mode == DesktopAuthMode.password) {
        _passwordCtrl.clear();
        _obscurePassword = true;
      }
      _stage = _PanelStage.form;
      _busySmsSend = false;
      _busySmsVerify = false;
      _error = null;
      _scheduleDeferredFocus();
    }
  }

  void _scheduleDeferredFocus() {
    _focusTimer?.cancel();
    // Wait until the 220ms tab height/fade transition completes before waking
    // up the Windows IME so switching tabs stays smooth at 60/120fps.
    _focusTimer = Timer(const Duration(milliseconds: 240), () {
      if (!mounted) return;
      if (widget.isCaptchaActive?.call() == true || isWaitingCaptcha) return;
      if (_stage == _PanelStage.riskSmsVerify) {
        _riskSmsFocus.requestFocus();
        return;
      }
      if (widget.mode == DesktopAuthMode.sms) {
        _phoneFocus.requestFocus();
      } else {
        _accountFocus.requestFocus();
      }
    });
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _cleanupAsync();
    for (final ctrl in [
      _accountCtrl,
      _passwordCtrl,
      _phoneCtrl,
      _smsLoginCodeCtrl,
      _riskSmsCodeCtrl,
    ]) {
      ctrl.removeListener(_onFieldChanged);
    }
    _accountCtrl.dispose();
    _passwordCtrl
      ..clear()
      ..dispose();
    _phoneCtrl.dispose();
    _smsLoginCodeCtrl.dispose();
    _riskSmsCodeCtrl.dispose();
    _accountFocus.dispose();
    _passwordFocus.dispose();
    _phoneFocus.dispose();
    _smsLoginCodeFocus.dispose();
    _riskSmsFocus.dispose();
    super.dispose();
  }

  void cancelOngoingVerification() {
    _cleanupAsync();
    if (!mounted) return;
    setState(() {
      _stage = _PanelStage.form;
      _busySmsSend = false;
      _error = null;
    });
  }

  void _cleanupAsync() {
    _smsLoginTimer?.cancel();
    _smsLoginTimer = null;
    _riskTimer?.cancel();
    _riskTimer = null;
    _cancelToken?.cancel('auth_panel_dispose');
    _cancelToken = null;
  }

  Future<PasswordAuthService> _service() async {
    final override = widget.serviceOverride;
    if (override != null) return override;
    return ref.read(passwordAuthServiceProvider.future);
  }

  bool _isValidPhone(String digits) {
    if (_cid == 86) {
      return RegExp(r'^1[3-9]\d{9}$').hasMatch(digits);
    }
    return RegExp(r'^\d{5,15}$').hasMatch(digits);
  }

  bool get _canSubmitPassword =>
      _accountCtrl.text.trim().isNotEmpty &&
      _passwordCtrl.text.isNotEmpty &&
      _stage == _PanelStage.form;

  bool get _canSubmitDirectSms =>
      _isValidPhone(_phoneCtrl.text.trim()) &&
      _smsLoginCodeCtrl.text.trim().length >= 6 &&
      _stage == _PanelStage.form &&
      !_busySmsVerify;

  Future<void> _pickCountryCode() async {
    if (_stage != _PanelStage.form || _busySmsSend) return;
    final box = _cidKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final origin = box.localToGlobal(Offset(0, box.size.height + 6));
    final picked = await showPiliContextMenu<int>(
      context: context,
      globalPosition: origin,
      width: 180,
      items: [
        for (final entry in _countryDialCodes)
          PiliPopoverMenuItem<int>(
            value: entry.$1,
            label: entry.$2,
            selected: entry.$1 == _cid,
          ),
      ],
    );
    if (picked != null && mounted) {
      setState(() => _cid = picked);
    }
  }

  Future<void> _sendDirectSms() async {
    if (_busySmsSend || _smsLoginCountdown > 0 || _stage != _PanelStage.form) {
      return;
    }
    final phone = _phoneCtrl.text.trim();
    if (!_isValidPhone(phone)) {
      setState(() => _error = '手机号格式不正确，请核对后重试');
      _phoneFocus.requestFocus();
      return;
    }

    _cancelToken?.cancel('new_sms_send');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _busySmsSend = true;
      _stage = _PanelStage.verifyingCaptcha;
      _error = null;
    });

    try {
      final service = await _service();
      final challenge = await service.fetchGeetestChallenge(cancelToken: token);
      if (!mounted || token.isCancelled) return;

      final geetest = await widget.onRequestCaptcha(
        purpose: CaptchaPurpose.sms,
        challenge: challenge,
        service: service,
      );
      if (!mounted || token.isCancelled) return;

      final captchaKey = await service.sendSmsCode(
        cid: _cid,
        tel: phone,
        captchaToken: challenge.token,
        geetest: geetest,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;

      _startDirectSmsCountdown();
      setState(() {
        _smsLoginCaptchaKey = captchaKey;
        _stage = _PanelStage.form;
      });
      _smsLoginCodeFocus.requestFocus();
    } on GeetestCancelledException catch (err) {
      if (!mounted || token.isCancelled) return;
      debugPrint('[auth-sms] captcha cancelled reason=${err.reason ?? 'manual'}');
      setState(() {
        _stage = _PanelStage.form;
        if (err.reason == 'widget_closed') {
          _error = '未完成人机验证或验证窗口已提前关闭，请重试';
        }
      });
    } on GeetestErrorException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message;
      });
    } on TimeoutException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message ?? '人机验证超时，请重试';
      });
    } on PasswordAuthException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message;
      });
    } on DioException {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '发送验证码失败，请检查网络连接';
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '发送验证码失败：$err';
      });
    } finally {
      if (mounted && identical(_cancelToken, token)) {
        setState(() => _busySmsSend = false);
      }
    }
  }

  void _startDirectSmsCountdown() {
    _smsLoginTimer?.cancel();
    setState(() => _smsLoginCountdown = 60);
    _smsLoginTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_smsLoginCountdown <= 1) {
        timer.cancel();
        setState(() => _smsLoginCountdown = 0);
      } else {
        setState(() => _smsLoginCountdown--);
      }
    });
  }

  Future<void> _submitDirectSmsLogin() async {
    if (_stage != _PanelStage.form || _busySmsVerify) return;
    final phone = _phoneCtrl.text.trim();
    final code = _smsLoginCodeCtrl.text.trim();
    if (!_isValidPhone(phone)) {
      setState(() => _error = '手机号格式不正确，请核对后重试');
      _phoneFocus.requestFocus();
      return;
    }
    if (_smsLoginCaptchaKey.isEmpty) {
      setState(() => _error = '请先获取短信验证码');
      return;
    }
    if (code.length < 6) {
      setState(() => _error = '请输入 6 位短信验证码');
      _smsLoginCodeFocus.requestFocus();
      return;
    }

    _cancelToken?.cancel('new_sms_login');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _busySmsVerify = true;
      _stage = _PanelStage.submittingLogin;
      _error = null;
    });

    try {
      final service = await _service();
      final outcome = await service.loginWithSms(
        cid: _cid,
        tel: phone,
        code: code,
        captchaKey: _smsLoginCaptchaKey,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      _handleOutcome(outcome);
    } on PasswordAuthException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message;
      });
    } on DioException {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '网络连接失败，请检查网络后重试';
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '登录失败：$err';
      });
    } finally {
      if (mounted && identical(_cancelToken, token)) {
        setState(() => _busySmsVerify = false);
      }
    }
  }

  Future<void> _submitPassword() async {
    if (!_canSubmitPassword) return;
    final username = _accountCtrl.text.trim();
    final password = _passwordCtrl.text;

    _cancelToken?.cancel('new_login_attempt');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _error = null;
      _stage = _PanelStage.verifyingCaptcha;
    });

    try {
      final service = await _service();
      final challenge = await service.fetchGeetestChallenge(cancelToken: token);
      if (!mounted || token.isCancelled) return;

      final geetest = await widget.onRequestCaptcha(
        purpose: CaptchaPurpose.pwd,
        challenge: challenge,
        service: service,
      );
      if (!mounted || token.isCancelled) return;

      setState(() => _stage = _PanelStage.submittingLogin);
      final rsaKey = await service.fetchRsaKey(cancelToken: token);
      if (!mounted || token.isCancelled) return;

      final outcome = await service.submitPasswordLogin(
        username: username,
        password: password,
        rsaKey: rsaKey,
        captchaToken: challenge.token,
        geetest: geetest,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      _handleOutcome(outcome);
    } on GeetestCancelledException catch (err) {
      if (!mounted || token.isCancelled) return;
      debugPrint('[auth-pwd] captcha cancelled reason=${err.reason ?? 'manual'}');
      setState(() {
        _stage = _PanelStage.form;
        if (err.reason == 'widget_closed') {
          _error = '未完成人机验证或验证窗口已提前关闭，请重试';
        }
      });
    } on GeetestErrorException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message;
      });
    } on TimeoutException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message ?? '验证超时，请重试';
      });
    } on PasswordAuthException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = err.message;
      });
    } on DioException {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '网络连接失败，请检查网络后重试';
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stage = _PanelStage.form;
        _error = '登录失败：$err';
      });
    }
  }

  void _handleOutcome(PasswordLoginOutcome outcome) {
    switch (outcome) {
      case PasswordLoginSuccess(:final account):
        _passwordCtrl.clear();
        widget.onSuccess(account);
      case PasswordLoginNeedsSms(:final risk):
        _passwordCtrl.clear();
        setState(() {
          _risk = risk;
          _stage = _PanelStage.riskSmsVerify;
          _riskCaptchaKey = '';
          _error = null;
        });
        _scheduleDeferredFocus();
    }
  }

  Future<void> _sendRiskSms() async {
    final risk = _risk;
    if (risk == null || _busySmsSend || _riskCountdown > 0) return;
    setState(() {
      _busySmsSend = true;
      _error = null;
    });
    try {
      final service = await _service();
      final key = await service.sendRiskSms(
        risk: risk,
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      _startRiskCountdown();
      setState(() => _riskCaptchaKey = key);
    } on PasswordAuthException catch (err) {
      if (mounted) setState(() => _error = err.message);
    } on DioException {
      if (mounted) setState(() => _error = '发送验证码失败，请检查网络');
    } finally {
      if (mounted) setState(() => _busySmsSend = false);
    }
  }

  void _startRiskCountdown() {
    _riskTimer?.cancel();
    setState(() => _riskCountdown = 60);
    _riskTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_riskCountdown <= 1) {
        timer.cancel();
        setState(() => _riskCountdown = 0);
      } else {
        setState(() => _riskCountdown--);
      }
    });
  }

  Future<void> _verifyRiskSms() async {
    final risk = _risk;
    final code = _riskSmsCodeCtrl.text.trim();
    if (risk == null || code.length < 6 || _busySmsVerify) return;
    if (_riskCaptchaKey.isEmpty) {
      setState(() => _error = '请先获取短信验证码');
      return;
    }
    setState(() {
      _busySmsVerify = true;
      _error = null;
    });
    try {
      final service = await _service();
      final account = await service.verifyRiskSms(
        risk: risk,
        smsCode: code,
        captchaKey: _riskCaptchaKey,
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      widget.onSuccess(account);
    } on PasswordAuthException catch (err) {
      if (mounted) setState(() => _error = err.message);
    } on DioException {
      if (mounted) setState(() => _error = '验证请求失败，请检查网络');
    } finally {
      if (mounted) setState(() => _busySmsVerify = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the autoDispose auth service (and its isolated cookie jar/Dio)
    // alive while the user solves the captcha and submits the form.
    if (widget.serviceOverride == null) {
      ref.watch(passwordAuthServiceProvider);
    }
    final cs = Theme.of(context).colorScheme;
    if (_stage == _PanelStage.riskSmsVerify) {
      return _buildRiskSmsView(cs);
    }
    return _buildMorphingFormView(cs);
  }

  Widget _buildMorphingFormView(ColorScheme cs) {
    final isSms = widget.mode == DesktopAuthMode.sms;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final morphDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final fadeDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final inProgress =
        _stage == _PanelStage.verifyingCaptcha ||
        _stage == _PanelStage.submittingLogin;
    final primaryLabel = switch (_stage) {
      _PanelStage.verifyingCaptcha => '正在进行人机验证...',
      _PanelStage.submittingLogin => '正在登录...',
      _ => '登录',
    };
    final activeRow1Ctrl = isSms ? _phoneCtrl : _accountCtrl;
    final activeRow1Focus = isSms ? _phoneFocus : _accountFocus;

    return Column(
      key: const ValueKey('auth-morph-form-view'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _M3eAuthTextField(
          fieldKey: Key(isSms ? 'sms-login-phone' : 'password-login-account'),
          controller: activeRow1Ctrl,
          focusNode: activeRow1Focus,
          hintText: isSms ? '手机号' : '手机号 / 邮箱',
          enabled: !inProgress,
          keyboardType: isSms ? TextInputType.phone : TextInputType.text,
          inputFormatters: isSms
              ? [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(15),
                ]
              : const [],
          textInputAction: TextInputAction.next,
          onSubmitted: (_) =>
              (isSms ? _smsLoginCodeFocus : _passwordFocus).requestFocus(),
          contentLeftPadding: isSms ? 8 : 14,
          morphDuration: morphDuration,
          leading: ClipRect(
            child: AnimatedAlign(
              duration: morphDuration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              widthFactor: isSms ? 1.0 : 0.0,
              child: AnimatedOpacity(
                duration: fadeDuration,
                curve: Curves.easeOutCubic,
                opacity: isSms ? 1.0 : 0.0,
                child: AnimatedScale(
                  duration: morphDuration,
                  curve: isSms
                      ? const Cubic(0.34, 1.26, 0.64, 1.0)
                      : Curves.easeInCubic,
                  scale: isSms ? 1.0 : 0.82,
                  alignment: Alignment.centerLeft,
                  child: IgnorePointer(
                    ignoring: !isSms,
                    child: ExcludeSemantics(
                      excluding: !isSms,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _DialCodePill(
                          buttonKey: _cidKey,
                          cid: _cid,
                          enabled: isSms && !inProgress && !_busySmsSend,
                          onTap: _pickCountryCode,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          trailing: activeRow1Ctrl.text.isNotEmpty && !inProgress
              ? _TrailingFieldIconButton(
                  buttonKey: Key(
                    isSms
                        ? 'sms-login-clear-phone'
                        : 'password-login-clear-account',
                  ),
                  icon: Icons.close_rounded,
                  tooltip: isSms ? '清空手机号' : '清空账号',
                  onTap: () {
                    activeRow1Ctrl.clear();
                    activeRow1Focus.requestFocus();
                  },
                )
              : null,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _M3eAuthTextField(
                fieldKey: Key(
                  isSms ? 'sms-login-code' : 'password-login-password',
                ),
                controller: isSms ? _smsLoginCodeCtrl : _passwordCtrl,
                focusNode: isSms ? _smsLoginCodeFocus : _passwordFocus,
                hintText: isSms ? '6 位短信验证码' : '密码',
                enabled: !inProgress,
                obscureText: !isSms && _obscurePassword,
                keyboardType: isSms
                    ? TextInputType.number
                    : TextInputType.visiblePassword,
                inputFormatters: isSms
                    ? [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ]
                    : const [],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) =>
                    isSms ? _submitDirectSmsLogin() : _submitPassword(),
                morphDuration: morphDuration,
                trailing: ClipRect(
                  child: AnimatedAlign(
                    duration: morphDuration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.centerRight,
                    widthFactor: isSms ? 0.0 : 1.0,
                    child: AnimatedOpacity(
                      duration: fadeDuration,
                      curve: Curves.easeOutCubic,
                      opacity: isSms ? 0.0 : 1.0,
                      child: AnimatedScale(
                        duration: morphDuration,
                        curve: Curves.easeOutCubic,
                        scale: isSms ? 0.72 : 1.0,
                        child: IgnorePointer(
                          ignoring: isSms,
                          child: ExcludeSemantics(
                            excluding: isSms,
                            child: _TrailingFieldIconButton(
                              key: const ValueKey('row2-trail-eye'),
                              buttonKey: const Key(
                                'password-login-toggle-obscure',
                              ),
                              icon: _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                              onTap: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ClipRect(
              child: AnimatedAlign(
                duration: morphDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerRight,
                widthFactor: isSms ? 1.0 : 0.0,
                child: AnimatedOpacity(
                  duration: fadeDuration,
                  curve: Curves.easeOutCubic,
                  opacity: isSms ? 1.0 : 0.0,
                  child: AnimatedScale(
                    duration: morphDuration,
                    curve: isSms
                        ? const Cubic(0.34, 1.26, 0.64, 1.0)
                        : Curves.easeInCubic,
                    scale: isSms ? 1.0 : 0.72,
                    alignment: Alignment.centerRight,
                    child: IgnorePointer(
                      ignoring: !isSms,
                      child: ExcludeSemantics(
                        excluding: !isSms,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: _SmsCountdownButton(
                            buttonKey: const Key('sms-login-send'),
                            countdown: _smsLoginCountdown,
                            busy: _busySmsSend,
                            enabled: isSms && (!inProgress || _busySmsSend),
                            onTap: _sendDirectSms,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: TextStyle(color: cs.error, fontSize: 12, height: 1.4),
          ),
        ],
        const SizedBox(height: 18),
        _M3eMorphingPrimaryButton(
          buttonKey: Key(isSms ? 'sms-login-submit' : 'password-login-submit'),
          label: primaryLabel,
          enabled: isSms ? _canSubmitDirectSms : _canSubmitPassword,
          loading: inProgress,
          onTap: isSms ? _submitDirectSmsLogin : _submitPassword,
        ),
      ],
    );
  }

  Widget _buildRiskSmsView(ColorScheme cs) {
    final phone = _risk?.maskedPhone ?? '已绑定手机号';
    final smsReady =
        _riskSmsCodeCtrl.text.trim().length >= 6 && !_busySmsVerify;
    return Column(
      key: const ValueKey('password-sms-view'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(Icons.shield_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '需要安全短信验证',
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '验证手机：$phone',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _M3eAuthTextField(
                fieldKey: const Key('password-sms-code'),
                controller: _riskSmsCodeCtrl,
                focusNode: _riskSmsFocus,
                hintText: '6 位短信验证码',
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _verifyRiskSms(),
              ),
            ),
            const SizedBox(width: 8),
            _SmsCountdownButton(
              buttonKey: const Key('password-sms-send'),
              countdown: _riskCountdown,
              busy: _busySmsSend,
              onTap: _sendRiskSms,
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: TextStyle(color: cs.error, fontSize: 12, height: 1.4),
          ),
        ],
        const SizedBox(height: 16),
        _M3eMorphingPrimaryButton(
          buttonKey: const Key('password-sms-verify-submit'),
          label: _busySmsVerify ? '正在验证登录...' : '确认登录',
          enabled: smsReady,
          loading: _busySmsVerify,
          onTap: _verifyRiskSms,
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            key: const Key('password-sms-fallback-qr'),
            onPressed: widget.onSwitchToQr,
            child: const Text('改用扫码登录', style: TextStyle(fontSize: 12.5)),
          ),
        ),
      ],
    );
  }
}

class _DialCodePill extends StatefulWidget {
  const _DialCodePill({
    required this.buttonKey,
    required this.cid,
    required this.enabled,
    required this.onTap,
  });

  final Key buttonKey;
  final int cid;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_DialCodePill> createState() => _DialCodePillState();
}

class _DialCodePillState extends State<_DialCodePill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: widget.buttonKey,
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover && widget.enabled
                ? cs.onSurface.withValues(alpha: 0.08)
                : cs.onSurface.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '+${widget.cid}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 15,
                color: cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _M3eAuthTextField extends StatefulWidget {
  const _M3eAuthTextField({
    required this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    this.obscureText = false,
    this.enabled = true,
    this.keyboardType,
    this.inputFormatters,
    this.textInputAction,
    this.onSubmitted,
    this.leading,
    this.trailing,
    this.contentLeftPadding,
    this.morphDuration = const Duration(milliseconds: 240),
  });

  final Key fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final bool obscureText;
  final bool enabled;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? leading;
  final Widget? trailing;
  final double? contentLeftPadding;
  final Duration morphDuration;

  @override
  State<_M3eAuthTextField> createState() => _M3eAuthTextFieldState();
}

class _M3eAuthTextFieldState extends State<_M3eAuthTextField> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focused = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_handleFocus);
  }

  @override
  void didUpdateWidget(covariant _M3eAuthTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocus);
      _focused = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_handleFocus);
    }
  }

  void _handleFocus() {
    if (!mounted) return;
    final next = widget.focusNode.hasFocus;
    if (_focused != next) setState(() => _focused = next);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_handleFocus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(_focused ? 12 : 16);
    final leftPad = widget.contentLeftPadding ?? (widget.leading != null ? 8.0 : 14.0);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      height: 46,
      decoration: BoxDecoration(
        color: _focused ? cs.surfaceContainerHighest : cs.surfaceContainerHigh,
        borderRadius: radius,
        border: _focused
            ? Border.all(color: cs.primary, width: 1.5)
            : Border.all(color: Colors.transparent, width: 1.5),
      ),
      child: AnimatedPadding(
        duration: widget.morphDuration,
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(left: leftPad, right: 8),
        child: Row(
          children: [
            if (widget.leading != null) widget.leading!,
            Expanded(
              child: TextField(
                key: widget.fieldKey,
                controller: widget.controller,
                focusNode: widget.focusNode,
                enabled: widget.enabled,
                obscureText: widget.obscureText,
                keyboardType: widget.keyboardType,
                inputFormatters: widget.inputFormatters,
                textInputAction: widget.textInputAction,
                onSubmitted: widget.onSubmitted,
                contextMenuBuilder: buildPiliEditableContextMenu,
                style: TextStyle(color: cs.onSurface, fontSize: 13.5),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: widget.hintText,
                  hintStyle: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                    fontSize: 13.5,
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 4),
              widget.trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

class _TrailingFieldIconButton extends StatefulWidget {
  const _TrailingFieldIconButton({
    super.key,
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_TrailingFieldIconButton> createState() =>
      _TrailingFieldIconButtonState();
}

class _TrailingFieldIconButtonState extends State<_TrailingFieldIconButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(_hover ? 10 : 16);
    return Tooltip(
      message: widget.tooltip,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: _hover
                ? cs.onSurface.withValues(alpha: 0.08)
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: widget.buttonKey,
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
              child: Icon(widget.icon, size: 17, color: cs.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

class _M3eMorphingPrimaryButton extends StatefulWidget {
  const _M3eMorphingPrimaryButton({
    required this.buttonKey,
    required this.label,
    required this.enabled,
    required this.loading,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final bool enabled;
  final bool loading;
  final VoidCallback onTap;

  @override
  State<_M3eMorphingPrimaryButton> createState() =>
      _M3eMorphingPrimaryButtonState();
}

class _M3eMorphingPrimaryButtonState extends State<_M3eMorphingPrimaryButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final interactive = widget.enabled && !widget.loading;
    final radiusValue = interactive
        ? (_pressed ? 11.0 : (_hover ? 14.0 : 22.0))
        : 22.0;
    final radius = BorderRadius.circular(radiusValue);
    final bg = widget.loading
        ? cs.primary.withValues(alpha: 0.85)
        : widget.enabled
        ? cs.primary
        : cs.onSurface.withValues(alpha: 0.12);
    final fg = (widget.enabled || widget.loading)
        ? cs.onPrimary
        : cs.onSurface.withValues(alpha: 0.38);

    return AnimatedScale(
      scale: interactive && _pressed ? 0.98 : 1.0,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 44,
        decoration: BoxDecoration(color: bg, borderRadius: radius),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: widget.buttonKey,
            borderRadius: radius,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashColor: Colors.transparent,
            onHover: interactive
                ? (v) {
                    if (_hover != v) setState(() => _hover = v);
                  }
                : null,
            onHighlightChanged: interactive
                ? (v) {
                    if (_pressed != v) setState(() => _pressed = v);
                  }
                : null,
            onTap: interactive ? widget.onTap : null,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.loading) ...[
                    ElasticArcLoader(size: 16, strokeWidth: 2.0, color: fg),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SmsCountdownButton extends StatefulWidget {
  const _SmsCountdownButton({
    required this.buttonKey,
    required this.countdown,
    required this.busy,
    required this.onTap,
    this.enabled = true,
  });

  final Key buttonKey;
  final int countdown;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_SmsCountdownButton> createState() => _SmsCountdownButtonState();
}

class _SmsCountdownButtonState extends State<_SmsCountdownButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final interactive = widget.enabled && widget.countdown == 0 && !widget.busy;
    final radius = BorderRadius.circular(interactive && _hover ? 14 : 23);
    final label = widget.countdown > 0 ? '${widget.countdown}s' : '获取验证码';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: interactive
            ? Color.alphaBlend(
                cs.primary.withValues(alpha: _hover ? 0.20 : 0.14),
                cs.surfaceContainerHigh,
              )
            : cs.surfaceContainerHigh,
        borderRadius: radius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: widget.buttonKey,
          borderRadius: radius,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: Colors.transparent,
          onHover: interactive
              ? (v) {
                  if (_hover != v) setState(() => _hover = v);
                }
              : null,
          onTap: interactive ? widget.onTap : null,
          child: Center(
            child: widget.busy
                ? ElasticArcLoader(size: 15, strokeWidth: 2, color: cs.primary)
                : Text(
                    label,
                    style: TextStyle(
                      color: interactive ? cs.primary : cs.onSurfaceVariant,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
