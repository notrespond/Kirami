import 'dart:io';

import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:bilipure/ui/widgets/update_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUpdateService implements UpdateService {
  @override
  bool get configured => true;

  @override
  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  }) async {
    const release = UpdateRelease(
      version: '0.2.0',
      date: '2026-11-30',
      notes: ['修复加载动画', '新增自动更新'],
      downloadUrl: 'https://example.com/Kirami-Setup-0.2.0-x64.exe',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      buildNumber: 2,
      fallbackUrl: 'https://example.com/fallback.exe',
      fileSize: 1024,
    );
    return const UpdateCheckResult(
      manifest: UpdateManifest(latest: release, releases: [release]),
      release: release,
      available: true,
    );
  }

  @override
  Future<String> download(
    UpdateRelease release, {
    required void Function(double progress) onProgress,
    void Function(int received, int total)? onBytes,
    void Function()? onVerifying,
    void Function(String source)? onSource,
    CancelToken? cancelToken,
    bool preferFallback = false,
  }) async {
    onSource?.call(preferFallback ? 'fallback' : 'primary');
    onProgress(0.5);
    onBytes?.call(512, 1024);
    onVerifying?.call();
    onProgress(1);
    onBytes?.call(1024, 1024);
    return 'C:\\Temp\\KiramiUpdate\\Kirami-Setup-0.2.0-x64.exe';
  }

  @override
  Future<String?> cachedInstaller(UpdateRelease release) async => null;

  @override
  Future<void> cleanupStaleCache({required String currentVersion}) async {}

  @override
  Future<void> launch(String path) async {}
}

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-update-ui-');
  });
  tearDown(() => directory.delete(recursive: true));

  testWidgets('update dialog shows versions, notes and matte card', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(
          SettingsStore(directory: directory),
        ),
        initialSettingsProvider.overrideWithValue(const AppSettings()),
        updateServiceProvider.overrideWithValue(_FakeUpdateService()),
        appVersionProvider.overrideWithValue(
          const AppVersionInfo(version: '0.1.0', buildNumber: 1),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(updateProvider.notifier).check();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: UpdateDialog())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('软件更新'), findsOneWidget);
    expect(find.text('v0.1.0'), findsOneWidget);
    expect(find.text('v0.2.0'), findsOneWidget);
    expect(find.text('2026-11-30 · build 2'), findsOneWidget);
    expect(find.text('修复加载动画'), findsOneWidget);
    expect(find.text('忽略此版本'), findsOneWidget);
    expect(find.text('稍后再说'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    final card = tester.widget<Container>(
      find.byKey(const Key('update-dialog-card')),
    );
    final decoration = card.decoration! as BoxDecoration;
    expect(decoration.color, const Color(0xFF1B1B1F));
    expect(
      (decoration.border! as Border).top.color,
      Colors.white.withValues(alpha: 0.08),
    );

    await tester.tap(find.byKey(const Key('update-dialog-primary')));
    await tester.pumpAndSettle();
    expect(find.text('立即安装'), findsOneWidget);
    expect(find.text('安装包已下载并通过 SHA-256 校验。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
