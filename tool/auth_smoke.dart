import 'dart:io';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('anonymous official QR generate, poll and nav', () async {
    final directory = await Directory.systemTemp.createTemp(
      'bilipure-auth-smoke-',
    );
    final client = BiliDioClient(
      cookies: await CookieService.create(directory: directory),
    );
    QrSession? session;
    try {
      final auth = AuthService(client);
      expect(await auth.account(), isNull);
      session = await auth.generate(CancelToken());
      expect(Uri.parse(session.qr.url).host, 'account.bilibili.com');
      final result = await auth.poll(session, CancelToken());
      expect(result.status, QrStatus.waiting);
      stdout.writeln(
        'Official anonymous nav + QR generation + unscanned poll: passed (86101).',
      );
    } finally {
      session?.close();
      client.close();
      await directory.delete(recursive: true);
    }
  });
}
