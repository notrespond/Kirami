import 'dart:async';
import 'dart:convert';

import 'package:bilipure/core/content/vip_privilege_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/core/window/player_fullscreen_controller.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/vip_privilege.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

class _VipAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    final path = options.uri.path;
    final Map<String, Object?> payload;
    if (path == '/x/vip/privilege/my') {
      payload = {
        'code': 0,
        'message': '0',
        'data': {
          'is_vip': true,
          'list': [
            {'type': 1, 'state': 0, 'next_receive_days': 12},
            {'type': 2, 'state': 1},
          ],
        },
      };
    } else if (path == '/x/vip/privilege/receive') {
      payload = {'code': 0, 'message': '0', 'ttl': 1};
    } else {
      throw StateError('unexpected request $path');
    }
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('VipInfo', () {
    test('keeps the real nav label and annual semantics', () {
      final vip = VipInfo.fromJson({
        'type': 2,
        'status': 1,
        'due_date': DateTime(2027, 1, 11).millisecondsSinceEpoch,
        'label': {
          'text': '十年大会员',
          'label_theme': 'ten_annual_vip',
        },
      });
      expect(vip.isActive, isTrue);
      expect(vip.isAnnual, isTrue);
      expect(vip.label, '十年大会员');
      expect(vip.badgeLabel, '十年大会员');
      expect(vip.remainingDays(DateTime(2027, 1, 1)), 10);
    });

    test('monthly membership never claims annual wording', () {
      final vip = VipInfo.fromJson({'vipType': 1, 'vipStatus': 1});
      expect(vip.isAnnual, isFalse);
      expect(vip.label, '大会员');
      expect(vip.badgeLabel, '大会员');
    });

    test('top-level vip_label is a fallback when vip.label is absent', () {
      final vip = VipInfo.fromJson({
        'vipType': 2,
        'vipStatus': 1,
        'vip_label': {'text': '年度大会员'},
      });
      expect(vip.badgeLabel, '年度大会员');
    });

    test('inactive membership has a compact neutral label', () {
      final vip = VipInfo.fromJson({
        'type': 2,
        'status': 0,
        'due_date': DateTime(2026, 1, 1).millisecondsSinceEpoch,
      });
      expect(vip.isActive, isFalse);
      expect(vip.badgeLabel, '未开通');
      expect(vip.label, '未开通大会员');
      expect(vip.remainingDays(DateTime(2026, 6, 1)), isNull);
    });

    test('account cache round-trips the VIP label', () {
      final account = Account(
        mid: 7,
        name: '测试',
        avatarUrl: '',
        vip: VipInfo(
          type: 2,
          status: 1,
          expiresAt: DateTime(2027, 8, 19),
          labelText: '十年大会员',
          labelTheme: 'ten_annual_vip',
        ),
      );
      final restored = Account.fromCache(account.toJson());
      expect(restored.vip, account.vip);
      expect(restored, account);
    });

    test('a fresh inactive nav wins over a cached active membership', () {
      final cached = Account(
        mid: 7,
        name: '测试',
        avatarUrl: '',
        vip: const VipInfo(type: 2, status: 1),
      );
      final fresh = Account(
        mid: 7,
        name: '测试',
        avatarUrl: '',
        vip: VipInfo(
          type: 2,
          status: 0,
          expiresAt: DateTime(2025, 1, 1),
        ),
      );
      expect(fresh.mergedWith(cached).vip.isActive, isFalse);
    });
  });

  test('privilege snapshot exposes the B coin entry', () {
    final snapshot = VipPrivilegeSnapshot.fromJson({
      'is_vip': true,
      'list': [
        {
          'type': 1,
          'state': 0,
          'expire_time': 1735689600,
          'next_receive_days': 12,
        },
        {'type': 2, 'state': 1},
      ],
    });
    expect(snapshot.isVip, isTrue);
    expect(snapshot.entries, hasLength(2));
    expect(snapshot.bcoin?.claimable, isTrue);
    expect(snapshot.bcoin?.nextReceiveDays, 12);
    expect(snapshot.bcoin?.expiresAt?.isUtc, isFalse);
  });

  test('service queries and claims the B coin coupon with CSRF', () async {
    final jar = CookieJar();
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('bili_jct', 'test-csrf')
        ..domain = '.bilibili.com'
        ..path = '/',
    ]);
    final adapter = _VipAdapter();
    final client = BiliDioClient(
      cookies: CookieService(jar),
      adapter: adapter,
    );
    addTearDown(client.close);
    final service = BiliVipPrivilegeService(client);

    final snapshot = await service.status();
    expect(snapshot.bcoin?.claimable, isTrue);

    await service.receiveBcoin();
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.uri.path, '/x/vip/privilege/receive');
    final body = adapter.requests.last.data;
    expect(body, isA<Map>());
    final form = body as Map;
    expect(form['type'], 1);
    expect(form['csrf'], 'test-csrf');
  });

  test('receive without a session fails before any request', () async {
    final adapter = _VipAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    final service = BiliVipPrivilegeService(client);
    await expectLater(service.receiveBcoin(), throwsStateError);
    expect(adapter.requests, isEmpty);
  });

  test('fullscreen controller toggles UI on a disabled window', () async {
    final states = <bool>[];
    final controller = PlayerFullscreenController(
      window: const DesktopWindow.disabled(),
      onUiFullscreen: states.add,
      themeBackground: () => Colors.white,
    )..attach();
    addTearDown(controller.dispose);

    await controller.enter();
    expect(controller.isUiFullscreen, isTrue);
    await controller.enter();
    expect(states, [true]);
    await controller.toggle();
    expect(controller.isUiFullscreen, isFalse);
    expect(states, [true, false]);
    await controller.exit();
    expect(states, [true, false]);
  });

  testWidgets(
    'fullscreen controller syncs background, avoids intermediate shrunk black frame, and skips redundant restore resize',
    (tester) async {
      final log = <String>[];
      const channel = MethodChannel('bilipure/window_lifecycle');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'setWindowBackgroundColor') {
              log.add('bg:${call.arguments}');
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final fakeWindow = _FakeDesktopWindow(
        log: log,
        initialBounds: const Rect.fromLTWH(100, 80, 1120, 720),
      );
      final controller = PlayerFullscreenController(
        window: fakeWindow,
        onUiFullscreen: (value) => log.add('ui:$value'),
        themeBackground: () => const Color(0xFFFAFAFC),
      )..attach();
      addTearDown(controller.dispose);

      await tester.pumpWidget(const SizedBox());

      Future<void> drive(Future<void> task) async {
        var done = false;
        unawaited(task.whenComplete(() => done = true));
        for (var i = 0; i < 6 && !done; i++) {
          await tester.pump();
        }
        await task;
      }

      await drive(controller.enter());
      expect(fakeWindow.isFullScreen, isTrue);
      expect(
        log,
        [
          'bg:${const Color(0xFF0B0B0E).toARGB32()}',
          'native:full:true',
          'ui:true',
        ],
      );

      log.clear();
      await drive(controller.exit());
      expect(fakeWindow.isFullScreen, isFalse);
      // Native placement already restored original bounds, so setBounds/maximize
      // must not fire a redundant second native resize.
      expect(
        log,
        [
          'bg:${const Color(0xFFFAFAFC).toARGB32()}',
          'native:full:false',
          'ui:false',
        ],
      );
    },
  );
}

class _FakeDesktopWindow implements DesktopWindow {
  _FakeDesktopWindow({
    required this.log,
    required Rect initialBounds,
  }) : _bounds = initialBounds;

  final List<String> log;
  final List<FutureOr<void> Function(WindowEvent)> _listeners = [];
  Rect _bounds;
  Rect? _savedBounds;
  bool _isFullScreen = false;
  bool _isMaximized = false;

  @override
  bool get enabled => true;

  @override
  bool get isFullScreen => _isFullScreen;

  @override
  bool get isMaximized => _isMaximized;

  @override
  Rect? get bounds => _bounds;

  @override
  ListenerId? addWindowListener(
    FutureOr<void> Function(WindowEvent event) listener,
  ) {
    _listeners.add(listener);
    return null;
  }

  @override
  void removeWindowListener(ListenerId listener) {}

  @override
  void setFullScreen(bool value) {
    _isFullScreen = value;
    log.add('native:full:$value');
    if (value) {
      _savedBounds = _bounds;
      _bounds = const Rect.fromLTWH(0, 0, 1920, 1080);
    } else if (_savedBounds != null) {
      _bounds = _savedBounds!;
      _savedBounds = null;
    }
    final event = value
        ? const WindowEnteredFullScreenEvent(windowId: 1)
        : const WindowExitedFullScreenEvent(windowId: 1);
    for (final listener in List.of(_listeners)) {
      listener(event);
    }
  }

  @override
  void maximize() {
    _isMaximized = true;
    log.add('native:maximize');
  }

  @override
  void setBounds(Rect bounds) {
    _bounds = bounds;
    log.add('native:bounds');
  }

  @override
  void bringToFront() {}

  @override
  void close() {}

  @override
  void drag() {}

  @override
  void minimize() {}

  @override
  void show() {}

  @override
  void toggleMaximize() {}

  @override
  void unmaximize() {
    _isMaximized = false;
  }

  bool _isAlwaysOnTop = false;
  bool _isFrameless = false;
  bool _isResizable = true;
  Size _minimumSize = const Size(360, 560);
  double _aspectRatio = 0;

  @override
  bool get isAlwaysOnTop => _isAlwaysOnTop;

  @override
  void setAlwaysOnTop(bool value) {
    _isAlwaysOnTop = value;
  }

  @override
  bool get isFrameless => _isFrameless;

  @override
  void setFrameless(bool value) {
    _isFrameless = value;
  }

  @override
  bool get isResizable => _isResizable;

  @override
  void setResizable(bool value) {
    _isResizable = value;
  }

  @override
  Size get minimumSize => _minimumSize;

  @override
  void setMinimumSize(Size size) {
    _minimumSize = size;
  }

  @override
  double get aspectRatio => _aspectRatio;

  @override
  void setAspectRatio(double value) {
    _aspectRatio = value;
  }

  @override
  TitleBarStyle? get titleBarStyle => null;

  @override
  void setTitleBarStyle(TitleBarStyle style) {}
}
