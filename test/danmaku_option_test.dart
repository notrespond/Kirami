import 'dart:ui' show StrokeCap, StrokeJoin;

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/danmaku_style.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('player danmaku uses the sharp Bilibili font profile', () {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });

    final option = session.danmakuOption;
    expect(option.fontSize, kDanmakuFontStandard);
    expect(
      option.strokeWidth,
      danmakuStrokeWidthForFontSize(kDanmakuFontStandard),
    );
    expect(option.strokeWidth, 2.0);
    expect(option.fontWeight, 5);
    expect(option.fontFamily, 'HarmonyOSSansSC');
    expect(
      option.fontFamilyFallback,
      containsAll(<String>[
        'Yu Gothic UI',
        'Microsoft YaHei UI',
        'Segoe UI Emoji',
      ]),
    );
    expect(option.strokeJoin, StrokeJoin.round);
    expect(option.strokeCap, StrokeCap.round);
    expect(option.strokeColor.a, closeTo(0.75, 0.01));
    expect(option.shadowBlurRadius, 2.2);
    expect(option.shadowOffset.dx, 0);
    expect(option.shadowOffset.dy, 1);
    expect(option.shadowColor.a, closeTo(0.55, 0.01));
  });
}
