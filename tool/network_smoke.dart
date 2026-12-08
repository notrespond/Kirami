import 'dart:io';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('real buvid3 initialization and WBI-signed feed', () async {
    final directory = await Directory.systemTemp.createTemp(
      'bilipure-api-smoke-',
    );
    final client = BiliDioClient(
      cookies: await CookieService.create(directory: directory),
    );
    try {
      await client.initialize();
      stdout.writeln('buvid3: acquired and persisted; WBI keys: loaded');
      final data = await client.getData(
        ApiConstants.recommendedFeed,
        parameters: {'ps': 1, 'fresh_idx': 1},
        wbi: true,
      );
      final items = data['item'];
      if (items is! List || items.isEmpty) {
        throw StateError('No real feed items returned');
      }
      stdout.writeln(
        'Signed recommendation request: code=0, ${items.length} real items',
      );
    } finally {
      client.close();
      await directory.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 70)));
}
