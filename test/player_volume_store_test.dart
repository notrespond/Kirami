import 'dart:io';

import 'package:bilipure/core/storage/player_volume_store.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/player_volume_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlayerVolumeKeys builds isolated keys for video, anime, and live', () {
    expect(PlayerVolumeKeys.video(' BV1abc '), 'video:BV1abc');
    expect(PlayerVolumeKeys.video('  '), '');
    expect(PlayerVolumeKeys.anime('pgc:42'), 'anime:pgc:42');
    expect(PlayerVolumeKeys.anime('', seasonId: 99), 'anime:pgc:99');
    expect(PlayerVolumeKeys.anime('', title: ' 孤独摇滚 '), 'anime:title:孤独摇滚');
    expect(PlayerVolumeKeys.live(777), 'live:777');
    expect(PlayerVolumeKeys.live(0), '');
  });

  test('PlayerVolumeStore persists entries and trims oldest beyond LRU cap', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_vol_store_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final store = PlayerVolumeStore(directory: tempDir, maxEntries: 3);
    await store.save({
      'video:BV1': const PlayerVolumeEntry(volume: 120, muted: false),
      'video:BV2': const PlayerVolumeEntry(volume: -5, muted: true),
      'anime:pgc:1': const PlayerVolumeEntry(volume: 42.5, muted: false),
      'live:88': const PlayerVolumeEntry(volume: 65, muted: false),
    });

    final loaded = await store.load();
    expect(loaded.keys, ['video:BV2', 'anime:pgc:1', 'live:88']);
    expect(loaded['video:BV2'], const PlayerVolumeEntry(volume: 0, muted: true));
    expect(loaded['anime:pgc:1'], const PlayerVolumeEntry(volume: 42.5, muted: false));
    expect(loaded['live:88'], const PlayerVolumeEntry(volume: 65, muted: false));
  });

  test('PlayerVolumesController isolates video, anime, and live volumes without mutating global AppSettings', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_vol_ctrl_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final store = PlayerVolumeStore(directory: tempDir);
    final container = ProviderContainer(
      overrides: [
        playerVolumeStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(playerVolumesProvider.notifier);
    await notifier.setVolumeState('video:BV1A', volume: 22, muted: true);
    await notifier.setVolumeState('anime:pgc:100', volume: 45, muted: false);
    await notifier.setVolumeState('live:999', volume: 12, muted: false);

    // Each adjusted media item recalls its own level cleanly.
    expect(
      notifier.resolve('video:BV1A', fallbackVolume: 80, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 22, muted: true),
    );
    expect(
      notifier.resolve('anime:pgc:100', fallbackVolume: 80, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 45, muted: false),
    );
    expect(
      notifier.resolve('live:999', fallbackVolume: 80, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 12, muted: false),
    );

    // Unseen items in the same category inherit that category's last volume
    // without touching other categories or global AppSettings.
    expect(
      notifier.resolve('video:BV1NEW', fallbackVolume: 81, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 22, muted: true),
    );
    expect(
      notifier.resolve('anime:pgc:999', fallbackVolume: 81, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 45, muted: false),
    );
    expect(
      notifier.resolve('live:888', fallbackVolume: 81, fallbackMuted: false),
      const PlayerVolumeEntry(volume: 12, muted: false),
    );
    expect(container.read(appSettingsProvider).playerVolume, 80);
    expect(container.read(appSettingsProvider).playerMuted, isFalse);

    // Fresh container reads persisted per-item and category-default volumes back from disk.
    final persisted = await store.load();
    final container2 = ProviderContainer(
      overrides: [
        playerVolumeStoreProvider.overrideWithValue(store),
        initialPlayerVolumesProvider.overrideWithValue(persisted),
      ],
    );
    addTearDown(container2.dispose);
    final restored = container2.read(playerVolumesProvider.notifier);
    expect(restored.resolve('video:BV1A').volume, 22);
    expect(restored.resolve('video:BV1A').muted, isTrue);
    expect(
      restored.resolve('video:BV_NEXT_RESTART', fallbackVolume: 81).volume,
      22,
    );
    expect(restored.resolve('anime:pgc:100').volume, 45);
    expect(
      restored.resolve('anime:pgc:200', fallbackVolume: 81).volume,
      45,
    );
    expect(restored.resolve('live:999').volume, 12);
    expect(restored.resolve('live:1000', fallbackVolume: 81).volume, 12);
  });

  test('PlayerVolumesController migrates legacy per-item entries without category default', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_vol_legacy_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    final store = PlayerVolumeStore(directory: tempDir);
    await store.save({
      'video:BV_OLD': const PlayerVolumeEntry(volume: 36, muted: false),
    });
    final persisted = await store.load();
    final container = ProviderContainer(
      overrides: [
        playerVolumeStoreProvider.overrideWithValue(store),
        initialPlayerVolumesProvider.overrideWithValue(persisted),
      ],
    );
    addTearDown(container.dispose);
    final resolver = container.read(playerVolumesProvider.notifier);
    expect(resolver.resolve('video:BV_NEW', fallbackVolume: 81).volume, 36);
    expect(resolver.resolve('anime:pgc:1', fallbackVolume: 81).volume, 81);
  });

  test('AnimePlaybackSession respects explicit per-anime initial volume', () {
    final session = AnimePlaybackSession()
      ..setInitialVolume(volume: 33, muted: false);
    expect(session.volume, 33);
    expect(session.lastNonZeroVolume, 33);
    expect(session.muted, isFalse);

    session.setInitialVolume(volume: 48, muted: true);
    expect(session.volume, 0);
    expect(session.lastNonZeroVolume, 48);
    expect(session.muted, isTrue);
    session.dispose();
  });
}
