import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

class GeetestCancelledException implements Exception {
  const GeetestCancelledException({this.reason});

  /// Non-null when the verification widget itself emitted `close` rather than
  /// the user cancelling the Kirami overlay explicitly.
  final String? reason;
}

class GeetestErrorException implements Exception {
  const GeetestErrorException(this.message);

  final String message;

  @override
  String toString() => message;
}

class GeetestResult {
  const GeetestResult({
    required this.challenge,
    required this.validate,
    required this.seccode,
  });

  final String challenge;
  final String validate;
  final String seccode;
}

enum CaptchaPurpose { sms, pwd, safeVerify }

class _ActiveChallenge {
  _ActiveChallenge({
    required this.nonce,
    required this.gt,
    required this.challenge,
    required this.completer,
    required this.timeoutTimer,
    this.onBrowserCallbackReceived,
  });

  final String nonce;
  final String gt;
  final String challenge;
  final Completer<GeetestResult> completer;
  final Timer timeoutTimer;
  final void Function()? onBrowserCallbackReceived;
}

class CaptchaChallengeHandle {
  const CaptchaChallengeHandle({
    required this.uri,
    required this.nonce,
    required this.future,
  });

  final Uri uri;
  final String nonce;
  final Future<GeetestResult> future;
}

/// Process-wide lazy HTTP loopback server (`127.0.0.1` random port) giving
/// Geetest `gt.0.4.9.js` a valid `http://127.0.0.1:{port}` origin inside both
/// embedded WebView2 (`webMessage`) and fallback system browsers (`POST /callback`).
class CaptchaLocalServer {
  CaptchaLocalServer._({Random? random}) : _random = random ?? Random.secure();

  factory CaptchaLocalServer.isolated({Random? random}) =>
      CaptchaLocalServer._(random: random);

  static final CaptchaLocalServer instance = CaptchaLocalServer._();

  final Random _random;
  HttpServer? _server;
  Future<HttpServer>? _binding;
  _ActiveChallenge? _active;

  int? get port => _server?.port;
  String? get activeNonce => _active?.nonce;

  Future<HttpServer> ensureStarted() async {
    final existing = _server;
    if (existing != null) return existing;
    final inflight = _binding;
    if (inflight != null) return inflight;

    final pending = HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((
      server,
    ) {
      _server = server;
      server.listen(
        _handleRequest,
        onError: (_) {},
        cancelOnError: false,
      );
      return server;
    });
    _binding = pending;
    try {
      return await pending;
    } finally {
      if (identical(_binding, pending)) _binding = null;
    }
  }

  Future<CaptchaChallengeHandle> startChallenge({
    required String gt,
    required String challenge,
    Duration timeout = const Duration(seconds: 120),
    void Function()? onBrowserCallbackReceived,
  }) async {
    cancelChallenge();
    final server = await ensureStarted();
    final nonce = _generateNonce(_random);
    final completer = Completer<GeetestResult>();
    final timer = Timer(timeout, () {
      final current = _active;
      if (current == null || current.nonce != nonce) return;
      _active = null;
      if (!completer.isCompleted) {
        completer.completeError(TimeoutException('人机验证已超时，请重试'));
      }
    });
    _active = _ActiveChallenge(
      nonce: nonce,
      gt: gt,
      challenge: challenge,
      completer: completer,
      timeoutTimer: timer,
      onBrowserCallbackReceived: onBrowserCallbackReceived,
    );
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
      path: '/captcha.html',
      queryParameters: {
        'gt': gt,
        'ch': challenge,
        'nonce': nonce,
      },
    );
    return CaptchaChallengeHandle(
      uri: uri,
      nonce: nonce,
      future: completer.future,
    );
  }

  /// Resolves or cancels the active challenge from WebView2 `webMessage`.
  /// Returns `true` when the message belonged to the active session.
  bool handleWebMessage(dynamic raw) {
    final Map<dynamic, dynamic> map;
    if (raw is Map) {
      map = raw;
    } else if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return false;
        map = decoded;
      } catch (_) {
        return false;
      }
    } else {
      return false;
    }

    final current = _active;
    if (current == null) return false;
    final reqNonce = map['nonce']?.toString() ?? '';
    if (reqNonce != current.nonce) return false;

    final type = map['type']?.toString() ?? '';
    if (type == 'success') {
      final ch = map['challenge']?.toString() ?? '';
      final val = map['validate']?.toString() ?? '';
      final sec = map['seccode']?.toString() ?? '';
      if (ch.isEmpty || val.isEmpty || sec.isEmpty) {
        failChallenge(reqNonce, '验证返回数据不完整，请重试');
        return true;
      }
      _completeSuccess(
        reqNonce,
        GeetestResult(challenge: ch, validate: val, seccode: sec),
        fromBrowser: false,
      );
      return true;
    }
    if (type == 'error') {
      final msg = map['message']?.toString().trim() ?? '';
      failChallenge(
        reqNonce,
        msg.isNotEmpty ? msg : '验证组件加载失败，请检查网络后重试',
      );
      return true;
    }
    if (type == 'close') {
      debugPrint('[captcha] webMessage close received');
      cancelChallenge(reqNonce, 'widget_closed');
      return true;
    }
    return false;
  }

  void failChallenge(String nonce, String message) {
    final current = _active;
    if (current == null || current.nonce != nonce) return;
    _active = null;
    current.timeoutTimer.cancel();
    if (!current.completer.isCompleted) {
      current.completer.completeError(GeetestErrorException(message));
    }
  }

  void cancelChallenge([String? nonce, String? reason]) {
    final current = _active;
    if (current == null) return;
    if (nonce != null && current.nonce != nonce) return;
    _active = null;
    current.timeoutTimer.cancel();
    if (!current.completer.isCompleted) {
      current.completer.completeError(
        GeetestCancelledException(reason: reason),
      );
    }
  }

  void _completeSuccess(
    String nonce,
    GeetestResult result, {
    required bool fromBrowser,
  }) {
    final current = _active;
    if (current == null || current.nonce != nonce) return;
    _active = null;
    current.timeoutTimer.cancel();
    debugPrint(
      '[captcha] verified via ${fromBrowser ? 'callback' : 'webMessage'}',
    );
    if (!current.completer.isCompleted) {
      current.completer.complete(result);
    }
    if (fromBrowser) {
      current.onBrowserCallbackReceived?.call();
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' &&
          (path == '/captcha.html' || path == '/captcha')) {
        final reqNonce = request.uri.queryParameters['nonce'];
        final active = _active;
        if (active == null || reqNonce == null || reqNonce != active.nonce) {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write('Invalid nonce');
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.write(
          buildCaptchaHtml(
            gt: active.gt,
            challenge: active.challenge,
            nonce: active.nonce,
          ),
        );
        await request.response.close();
        return;
      }

      if (request.method == 'POST' && path == '/callback') {
        final bodyBytes = await _readLimitedBytes(request, 8192);
        final decoded = jsonDecode(utf8.decode(bodyBytes));
        if (decoded is! Map) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        final reqNonce = decoded['nonce']?.toString();
        final active = _active;
        if (active == null || reqNonce == null || reqNonce != active.nonce) {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write('Invalid nonce');
          await request.response.close();
          return;
        }
        final ch = decoded['challenge']?.toString() ?? '';
        final val = decoded['validate']?.toString() ?? '';
        final sec = decoded['seccode']?.toString() ?? '';
        if (ch.isEmpty || val.isEmpty || sec.isEmpty) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"ok":true}');
        await request.response.close();

        _completeSuccess(
          reqNonce,
          GeetestResult(challenge: ch, validate: val, seccode: sec),
          fromBrowser: true,
        );
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> shutdown() async {
    cancelChallenge();
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  static Future<Uint8List> _readLimitedBytes(
    HttpRequest request,
    int maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (builder.length + chunk.length > maxBytes) {
        throw const FormatException('Payload too large');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _generateNonce(Random random) {
    final bytes = Uint8List(16);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return [
      for (final b in bytes) b.toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static String buildCaptchaHtml({
    required String gt,
    required String challenge,
    required String nonce,
  }) {
    String safeJsJson(String value) => jsonEncode(value)
        .replaceAll('<', r'\u003c')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
    final gtJson = safeJsJson(gt);
    final chJson = safeJsJson(challenge);
    final nonceJson = safeJsJson(nonce);
    return '''
<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Kirami 安全验证</title>
  <style>
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      background: transparent;
      overflow: hidden;
      font-family: "Microsoft YaHei", system-ui, sans-serif;
    }
    body {
      display: flex;
      align-items: center;
      justify-content: center;
    }
    #box {
      width: 386px;
      min-height: 418px;
      display: flex;
      align-items: center;
      justify-content: center;
      opacity: 0;
      transition: opacity 160ms ease;
    }
    .fallback-msg {
      color: #e6ebe8;
      background: #1b201d;
      padding: 16px 20px;
      border-radius: 16px;
      font-size: 13px;
      line-height: 1.5;
      text-align: center;
      max-width: 320px;
    }
  </style>
  <script>
    window.__kiramiSend = function (payload) {
      try {
        if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function') {
          window.chrome.webview.postMessage(JSON.stringify(payload));
          return true;
        }
      } catch (_) {}
      return false;
    };
  </script>
  <script src="https://static.geetest.com/static/js/gt.0.4.9.js" onerror="window.__kiramiScriptFailed=true"></script>
</head>
<body>
  <div id="box"></div>
  <script>
    (function () {
      var box = document.getElementById('box');
      var nonce = $nonceJson;
      var revealed = false;

      function reveal() {
        if (revealed) return;
        revealed = true;
        box.style.opacity = '1';
        window.__kiramiSend({ type: 'ready', nonce: nonce });
      }

      function showFallbackText(text) {
        box.innerHTML = '<div class="fallback-msg"></div>';
        box.firstChild.textContent = text;
        reveal();
      }

      if (window.__kiramiScriptFailed || typeof initGeetest !== 'function') {
        var errMsg = '极验验证脚本加载失败，请检查网络连接';
        if (!window.__kiramiSend({ type: 'error', nonce: nonce, message: errMsg })) {
          showFallbackText(errMsg);
        }
        return;
      }

      function isCanvasLargeEnough() {
        var nodes = document.querySelectorAll('#box canvas, #box img, .geetest_panel_box, .geetest_item_img, .geetest_slice_bg, .geetest_widget');
        for (var i = 0; i < nodes.length; i++) {
          var rect = nodes[i].getBoundingClientRect();
          if (rect.width > 120 && rect.height > 120) {
            return true;
          }
        }
        return false;
      }

      function isPanelOpen() {
        var panels = document.querySelectorAll('.geetest_panel, .geetest_panel_box');
        for (var i = 0; i < panels.length; i++) {
          var el = panels[i];
          var style = window.getComputedStyle ? window.getComputedStyle(el) : el.style;
          var rect = el.getBoundingClientRect();
          if (style && style.display !== 'none' && style.visibility !== 'hidden' && rect.width > 120 && rect.height > 120) {
            return true;
          }
        }
        return false;
      }

      function autoClickTrigger() {
        var btn = document.querySelector('#box .geetest_radar_btn, #box .geetest_btn');
        if (btn && typeof btn.click === 'function') {
          try { btn.click(); } catch (_) {}
        }
      }

      initGeetest({
        gt: $gtJson,
        challenge: $chJson,
        offline: false,
        new_captcha: true,
        https: true,
        width: '380px'
      }, function (captchaObj) {
        captchaObj.appendTo('#box');
        var timer = null;
        var startedAt = Date.now();
        var finished = false;

        function pollCanvas() {
          if (revealed) return;
          if (isCanvasLargeEnough() || Date.now() - startedAt > 2400) {
            if (timer) clearInterval(timer);
            reveal();
          }
        }

        captchaObj.onReady(function () {
          var verifyCalled = false;
          try {
            if (typeof captchaObj.verify === 'function') {
              captchaObj.verify();
              verifyCalled = true;
            }
          } catch (_) {}
          setTimeout(function () {
            if (!finished && !isPanelOpen() && (!verifyCalled || !isCanvasLargeEnough())) {
              autoClickTrigger();
            }
          }, verifyCalled ? 220 : 60);
          startedAt = Date.now();
          timer = setInterval(pollCanvas, 50);
        });

        function postCallback(payload, silent) {
          return fetch('/callback', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(payload)
          }).then(function (r) {
            if (silent) return;
            if (r.ok) {
              showFallbackText('验证已提交，正在返回 Kirami...');
              setTimeout(function () { window.close(); }, 500);
            } else {
              showFallbackText('验证回传校验失败，请关闭并在 Kirami 重试。');
            }
          }).catch(function () {
            if (!silent) {
              showFallbackText('无法连接 Kirami 本地服务，请重试。');
            }
          });
        }

        function readValidResult() {
          try {
            var res = (typeof captchaObj.getValidate === 'function'
              ? captchaObj.getValidate()
              : null) || null;
            if (res && res.geetest_challenge && res.geetest_validate && res.geetest_seccode) {
              return {
                challenge: res.geetest_challenge,
                validate: res.geetest_validate,
                seccode: res.geetest_seccode
              };
            }
          } catch (_) {}
          return null;
        }

        function emitSuccess(res) {
          if (finished) return;
          finished = true;
          if (timer) clearInterval(timer);
          var payload = {
            type: 'success',
            nonce: nonce,
            challenge: res.challenge || '',
            validate: res.validate || '',
            seccode: res.seccode || ''
          };
          if (window.__kiramiSend(payload)) {
            setTimeout(function () { postCallback(payload, true); }, 120);
            return;
          }
          postCallback(payload, false);
        }

        captchaObj.onSuccess(function () {
          var res = readValidResult();
          if (res) {
            emitSuccess(res);
            return;
          }
          setTimeout(function () {
            var retryRes = readValidResult() || { challenge: '', validate: '', seccode: '' };
            emitSuccess(retryRes);
          }, 80);
        });

        captchaObj.onError(function () {
          finished = true;
          if (timer) clearInterval(timer);
          if (!window.__kiramiSend({ type: 'error', nonce: nonce, message: '人机验证加载异常，请重试' })) {
            showFallbackText('人机验证加载异常，请关闭重试。');
          }
        });

        if (typeof captchaObj.onClose === 'function') {
          captchaObj.onClose(function () {
            if (finished) return;
            var res = readValidResult();
            if (res) {
              emitSuccess(res);
              return;
            }
            setTimeout(function () {
              if (finished) return;
              var lateRes = readValidResult();
              if (lateRes) {
                emitSuccess(lateRes);
                return;
              }
              if (timer) clearInterval(timer);
              window.__kiramiSend({ type: 'close', nonce: nonce });
            }, 450);
          });
        }
      });
    })();
  </script>
</body>
</html>
''';
  }
}
