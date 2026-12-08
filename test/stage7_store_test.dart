import 'dart:io';

import 'package:bilipure/core/download/download_store.dart';
import 'package:bilipure/core/history/history_store.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-stage7-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  group('HistoryStore', () {
    test('saves and loads entries atomically', () async {
      final store = HistoryStore(directory: directory);
      final entry = HistoryEntry(
        bvid: 'BV1xx411c7mD',
        aid: 1,
        title: '测试视频',
        coverUrl: 'https://example.com/c.jpg',
        ownerName: 'UP',
        duration: const Duration(minutes: 3),
        position: const Duration(minutes: 1),
        qualityLabel: '720P',
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        completed: false,
      );

      await store.save([entry]);
      final loaded = await store.load();
      expect(loaded, hasLength(1));
      expect(loaded.first.bvid, entry.bvid);
      expect(loaded.first.position, const Duration(minutes: 1));
      expect(loaded.first.completed, isFalse);
      expect(
        File('${directory.path}${Platform.pathSeparator}history.json')
            .existsSync(),
        isTrue,
      );

      await store.save(const []);
      expect(await store.load(), isEmpty);
    });

    test('missing and corrupt files load as empty', () async {
      final store = HistoryStore(directory: directory);
      expect(await store.load(), isEmpty);
      await File('${directory.path}${Platform.pathSeparator}history.json')
          .writeAsString('{"items": "bad"}');
      expect(await store.load(), isEmpty);
    });
  });

  group('HistoryController', () {
    test('records newest first and merges repeats', () async {
      final store = HistoryStore(directory: directory);
      final container = ProviderContainer(
        overrides: [historyStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      await container.read(historyProvider.future);

      final controller = container.read(historyProvider.notifier);
      await controller.record(
        bvid: 'BV1',
        aid: 1,
        title: '第一个',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 10),
        position: const Duration(minutes: 1),
        qualityLabel: '1080P',
      );
      await controller.record(
        bvid: 'BV2',
        aid: 2,
        title: '第二个',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 10),
        position: const Duration(minutes: 2),
        qualityLabel: '1080P',
      );
      expect(container.read(historyProvider).asData?.value.map((e) => e.bvid), [
        'BV2',
        'BV1',
      ]);

      await controller.record(
        bvid: 'BV1',
        aid: 1,
        title: '第一个',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 10),
        position: const Duration(minutes: 9),
        qualityLabel: '1080P',
        completed: true,
      );
      final list = container.read(historyProvider).asData?.value ?? [];
      expect(list.map((e) => e.bvid), ['BV1', 'BV2']);
      expect(list.first.position, const Duration(minutes: 9));
      expect(list.first.completed, isTrue);

      await controller.record(
        bvid: 'BV1',
        aid: 1,
        title: '第一个',
        coverUrl: '',
        ownerName: 'UP',
        duration: const Duration(minutes: 10),
        position: const Duration(minutes: 9),
        qualityLabel: '1080P',
      );
      expect(
        container.read(historyProvider).asData?.value.first.completed,
        isTrue,
        reason: 'Earlier completion is not cleared by a later position write.',
      );

      final persisted = await store.load();
      expect(persisted.map((e) => e.bvid), ['BV1', 'BV2']);

      await controller.remove('BV1');
      expect(container.read(historyProvider).asData?.value, hasLength(1));
      expect((await store.load()).single.bvid, 'BV2');

      await controller.clear();
      expect(container.read(historyProvider).asData?.value, isEmpty);
      expect(await store.load(), isEmpty);
    });

    test('records before initial load keeps existing history', () async {
      final store = HistoryStore(directory: directory);
      await store.save([
        HistoryEntry(
          bvid: 'BVold',
          aid: 9,
          title: '旧记录',
          coverUrl: '',
          ownerName: 'UP',
          duration: const Duration(minutes: 2),
          position: const Duration(minutes: 1),
          qualityLabel: '720P',
          updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
          completed: false,
        ),
      ]);
      final container = ProviderContainer(
        overrides: [historyStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      await container
          .read(historyProvider.notifier)
          .record(
            bvid: 'BVnew',
            aid: 10,
            title: '新记录',
            coverUrl: '',
            ownerName: 'UP',
            duration: const Duration(minutes: 3),
            position: const Duration(minutes: 1),
            qualityLabel: '1080P',
          );
      final items = container.read(historyProvider).asData?.value ?? [];
      expect(items.map((e) => e.bvid), ['BVnew', 'BVold']);
      expect((await store.load()).map((e) => e.bvid), ['BVnew', 'BVold']);
    });

    test('ignores records without bvid or title', () async {
      final container = ProviderContainer(
        overrides: [
          historyStoreProvider.overrideWithValue(
            HistoryStore(directory: directory),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(historyProvider.future);
      await container
          .read(historyProvider.notifier)
          .record(
            bvid: '',
            aid: 0,
            title: '无 BV',
            coverUrl: '',
            ownerName: '',
            duration: Duration.zero,
            position: Duration.zero,
            qualityLabel: '',
          );
      expect(container.read(historyProvider).asData?.value, isEmpty);
    });
  });

  group('DownloadStore', () {
    test('saves and loads queued tasks', () async {
      final store = DownloadStore(directory: directory);
      final task = DownloadTask(
        id: 'BV1_80',
        bvid: 'BV1',
        aid: 1,
        title: '缓存视频',
        coverUrl: '',
        ownerName: 'UP',
        qualityLabel: '1080P',
        codec: 'HEVC',
        estimatedBytes: 10,
        downloadedBytes: 5,
        status: DownloadStatus.queued,
        videoPath: 'video.m4s',
        audioPath: 'audio.m4s',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      await store.save([task]);
      final loaded = await store.load();
      expect(loaded, hasLength(1));
      expect(loaded.first.id, 'BV1_80');
      expect(loaded.first.status, DownloadStatus.queued);
      expect(loaded.first.codec, 'HEVC');
    });

    test('missing and corrupt files load as empty', () async {
      final store = DownloadStore(directory: directory);
      expect(await store.load(), isEmpty);
      await File('${directory.path}${Platform.pathSeparator}downloads.json')
          .writeAsString('{"items": 3}');
      expect(await store.load(), isEmpty);
    });
  });
}
