import 'dart:io';

import 'package:bilipure/core/search/search_history_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('persists only the newest twelve searches', () async {
    final directory = await Directory.systemTemp.createTemp('bilipure-search-');
    addTearDown(() => directory.delete(recursive: true));
    final store = SearchHistoryStore(directory: directory);
    await store.save([for (var i = 0; i < 18; i++) '词$i']);
    final restored = await store.load();
    expect(restored, hasLength(12));
    expect(restored.first, '词0');
    expect(restored.last, '词11');

    await store.save(['动画', '音乐']);
    expect(await store.load(), ['动画', '音乐']);
  });
}
