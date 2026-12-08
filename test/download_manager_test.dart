import 'dart:io';

import 'package:bilipure/core/download/download_service.dart';
import 'package:bilipure/core/download/download_store.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/storage/storage_service.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/download_provider.dart';
import 'package:bilipure/ui/widgets/download_manager_modal.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeDownloadService implements DownloadService {
  _FakeDownloadService(this.defaultDir);

  final Directory defaultDir;

  @override
  Future<Directory> directory({String? customDirectory}) async {
    final trimmed = customDirectory?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final dir = Directory(trimmed);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    if (!await defaultDir.exists()) await defaultDir.create(recursive: true);
    return defaultDir;
  }

  @override
  Future<int> download({
    required DownloadTask task,
    required String videoUrl,
    required String audioUrl,
    required void Function(int) onProgress,
    List<String> videoBackups = const [],
    List<String> audioBackups = const [],
    CancelToken? cancelToken,
  }) async => 0;
}

class _FakeDownloadController extends DownloadController {
  _FakeDownloadController(this._defaultPath);

  final String _defaultPath;
  int resetCalls = 0;

  @override
  DownloadState build() => DownloadState(
    loaded: true,
    directory: _defaultPath,
    isCustomDirectory: false,
  );

  @override
  Future<void> setCustomDirectory(String rawPath) async {
    state = state.copyWith(directory: rawPath, isCustomDirectory: true);
  }

  @override
  Future<void> resetDirectory() async {
    resetCalls++;
    state = state.copyWith(directory: _defaultPath, isCustomDirectory: false);
  }
}

void main() {
  test('formatStorageBytes displays accurate units across B, KB, MB, GB', () {
    expect(formatStorageBytes(0), '0 B');
    expect(formatStorageBytes(512), '512 B');
    expect(formatStorageBytes(1536), '1.5 KB');
    expect(formatStorageBytes(2 * 1024 * 1024), '2.0 MB');
    expect(formatStorageBytes((1.5 * 1024 * 1024 * 1024).round()), '1.50 GB');
  });

  test('StorageService measures categories accurately and preserves WebView cookies during selective cleanup', () async {
    final tempRoot = await Directory.systemTemp.createTemp('kirami_storage_');
    addTearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    final coverDir = Directory(p.join(tempRoot.path, 'covers'))..createSync();
    final webviewDir = Directory(p.join(tempRoot.path, 'vip_webview'))..createSync();
    final shaderDir = Directory(p.join(tempRoot.path, 'mpv_shader_cache'))..createSync();
    final appTempDir = Directory(p.join(tempRoot.path, 'temp'))..createSync();
    final sysTempRoot = Directory(p.join(tempRoot.path, 'sys_temp'))..createSync();
    final kiramiUpdateDir = Directory(p.join(sysTempRoot.path, 'KiramiUpdate'))..createSync();

    File(p.join(coverDir.path, 'a.jpg')).writeAsBytesSync(List.filled(2048, 1));
    final wvCache = Directory(p.join(webviewDir.path, 'EBWebView', 'Default', 'Cache'))
      ..createSync(recursive: true);
    File(p.join(wvCache.path, 'data_0')).writeAsBytesSync(List.filled(4096, 2));
    final wvCodeCache = Directory(
      p.join(webviewDir.path, 'EBWebView', 'Default', 'Code Cache', 'js'),
    )..createSync(recursive: true);
    File(p.join(wvCodeCache.path, 'index')).writeAsBytesSync(List.filled(1024, 6));
    // Non-cache Chromium runtime/profile files should be preserved and excluded.
    final wvWidevine = Directory(p.join(webviewDir.path, 'EBWebView', 'WidevineCdm'))
      ..createSync(recursive: true);
    final widevineFile = File(p.join(wvWidevine.path, 'widevine.dll'))
      ..writeAsBytesSync(List.filled(8192, 7));
    final wvNetwork = Directory(p.join(webviewDir.path, 'EBWebView', 'Default', 'Network'))
      ..createSync(recursive: true);
    final cookiesFile = File(p.join(wvNetwork.path, 'Cookies'))
      ..writeAsBytesSync(List.filled(512, 9));
    File(p.join(shaderDir.path, 'shader.bin')).writeAsBytesSync(List.filled(1024, 3));
    File(p.join(appTempDir.path, 'tmp.dat')).writeAsBytesSync(List.filled(700, 4));
    File(p.join(kiramiUpdateDir.path, 'Kirami-0.1.4.exe')).writeAsBytesSync(List.filled(300, 5));

    var clearedImageMgr = false;
    final service = StorageService(
      resolveAppSubdir: (name) async => Directory(p.join(tempRoot.path, name)),
      resolveCoverDirsForTest: () async => [coverDir],
      resolveSystemTempDirForTest: () async => sysTempRoot,
      clearImageCacheManagersForTest: () async {
        clearedImageMgr = true;
      },
    );

    final stats = await service.stats();
    expect(stats.coverBytes, 2048);
    expect(stats.webviewBytes, 5120); // Only real cache dirs; WidevineCdm & Cookies excluded.
    expect(stats.shaderBytes, 1024);
    expect(stats.tempBytes, 1000);
    expect(stats.totalBytes, 9192);

    // Clear only webview + temp.
    final result = await service.clearCategories({
      StorageCacheCategory.webview,
      StorageCacheCategory.temp,
    });
    expect(clearedImageMgr, isFalse);
    expect(result.clearedBytes, 6120);
    expect(await cookiesFile.exists(), isTrue);
    expect(await widevineFile.exists(), isTrue);

    final after = await service.stats();
    expect(after.coverBytes, 2048);
    expect(after.webviewBytes, 0);
    expect(after.shaderBytes, 1024);
    expect(after.tempBytes, 0);
  });

  test('DownloadController persists custom directory and resets back to default', () async {
    final tempRoot = await Directory.systemTemp.createTemp('kirami_dl_ctrl_');
    addTearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    final defaultDir = Directory(p.join(tempRoot.path, 'default_dl'));
    final customDir = Directory(p.join(tempRoot.path, 'custom_dl'));
    final container = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(SettingsStore(directory: tempRoot)),
        downloadStoreProvider.overrideWithValue(DownloadStore(directory: tempRoot)),
        downloadServiceProvider.overrideWith((_) async => _FakeDownloadService(defaultDir)),
      ],
    );
    addTearDown(container.dispose);

    // Wait for _load() to finish.
    container.read(downloadProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(container.read(downloadProvider).directory, defaultDir.path);
    expect(container.read(downloadProvider).isCustomDirectory, isFalse);

    await container
        .read(downloadProvider.notifier)
        .setCustomDirectory(customDir.path);

    expect(container.read(downloadProvider).directory, customDir.path);
    expect(container.read(downloadProvider).isCustomDirectory, isTrue);
    expect(container.read(appSettingsProvider).downloadDirectory, customDir.path);

    await container.read(downloadProvider.notifier).resetDirectory();
    expect(container.read(downloadProvider).directory, defaultDir.path);
    expect(container.read(downloadProvider).isCustomDirectory, isFalse);
    expect(container.read(appSettingsProvider).downloadDirectory, isEmpty);
  });

  test('BiliDownloadService resolves explicit customDirectory cleanly', () async {
    final tempRoot = await Directory.systemTemp.createTemp('kirami_dl_svc_');
    addTearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });
    final target = p.join(tempRoot.path, 'nested', 'downloads');
    final service = BiliDownloadService(
      BiliDioClient(cookies: CookieService(CookieJar())),
    );
    final dir = await service.directory(customDirectory: target);
    expect(dir.path, target);
    expect(await dir.exists(), isTrue);
  });

  testWidgets('DownloadManagerModal renders M3E directory controls without BackdropFilter or InkWell', (
    tester,
  ) async {
    final fakeController = _FakeDownloadController(r'D:\Kirami\default_dl');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadProvider.overrideWith(() => fakeController),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDownloadManager(context),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final modalFinder = find.byKey(const Key('download-manager'));
    expect(modalFinder, findsOneWidget);
    expect(
      find.descendant(of: modalFinder, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.descendant(of: modalFinder, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(find.byKey(const Key('download-dir-change-btn')), findsOneWidget);
    expect(find.byKey(const Key('download-dir-open-btn')), findsOneWidget);
    expect(find.byKey(const Key('download-dir-reset-btn')), findsNothing);
    expect(find.text('默认'), findsOneWidget);

    await fakeController.setCustomDirectory(r'E:\Movies\Kirami');
    await tester.pumpAndSettle();

    expect(find.text('自定义'), findsOneWidget);
    expect(find.byKey(const Key('download-dir-reset-btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-dir-reset-btn')));
    await tester.pumpAndSettle();
    // Flush any toast auto-dismiss timer before test exit.
    await tester.pump(const Duration(seconds: 3));

    expect(fakeController.resetCalls, 1);
    expect(find.text('默认'), findsOneWidget);
    expect(find.byKey(const Key('download-dir-reset-btn')), findsNothing);
  });
}
