import 'dart:async';
import 'dart:io';

import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class _FakeService implements UpdateService {
  _FakeService({
    this.available = true,
    this.throwOnCheck,
    this.cachedPath,
  });

  final bool available;
  final Object? throwOnCheck;
  String? cachedPath;
  Completer<void>? verifyGate;
  bool canceled = false;
  String? lastChannel;
  String? lastSource;
  int cleanupCalls = 0;

  static const release = UpdateRelease(
    version: '0.2.0',
    date: '2026-12-01',
    notes: ['新增更新状态机'],
    downloadUrl: 'https://example.com/Kirami-Setup-0.2.0-x64.exe',
    fallbackUrl: 'https://example.com/fallback/Kirami-Setup-0.2.0-x64.exe',
    sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    buildNumber: 2,
    fileSize: 2048,
  );

  @override
  bool get configured => true;

  @override
  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  }) async {
    lastChannel = channel;
    if (throwOnCheck != null) throw throwOnCheck!;
    return UpdateCheckResult(
      manifest: const UpdateManifest(latest: release, releases: [release]),
      release: release,
      available: available,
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
    final source = preferFallback ? 'fallback' : 'primary';
    lastSource = source;
    onSource?.call(source);
    onProgress(0.4);
    onBytes?.call(819, 2048);
    onVerifying?.call();
    await verifyGate?.future;
    if (cancelToken?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: release.downloadUrl),
        reason: 'test cancel',
      );
    }
    onProgress(1);
    onBytes?.call(2048, 2048);
    return 'C:\\Temp\\KiramiUpdate\\Kirami-Setup-0.2.0-x64.exe';
  }

  @override
  Future<String?> cachedInstaller(UpdateRelease release) async => cachedPath;

  @override
  Future<void> cleanupStaleCache({required String currentVersion}) async {
    cleanupCalls++;
  }

  @override
  Future<void> launch(String path) async {}
}

Future<(ProviderContainer, _FakeService)> _container({
  bool available = true,
  Object? throwOnCheck,
  String? cachedPath,
}) async {
  final directory = await Directory.systemTemp.createTemp(
    'kirami-update-state-',
  );
  addTearDown(() => directory.delete(recursive: true));
  final service = _FakeService(
    available: available,
    throwOnCheck: throwOnCheck,
    cachedPath: cachedPath,
  );
  final container = ProviderContainer(
    overrides: [
      settingsStoreProvider.overrideWithValue(
        SettingsStore(directory: directory),
      ),
      initialSettingsProvider.overrideWithValue(const AppSettings()),
      updateServiceProvider.overrideWithValue(service),
      appVersionProvider.overrideWithValue(
        const AppVersionInfo(version: '0.1.0', buildNumber: 1),
      ),
    ],
  );
  addTearDown(container.dispose);
  return (container, service);
}

void main() {
  test('check moves idle → available and restores cached installer', () async {
    final (container, service) = await _container(cachedPath: 'C:\\cached.exe');
    await container.read(updateProvider.notifier).check();
    final state = container.read(updateProvider);
    expect(state.phase, UpdatePhase.readyToInstall);
    expect(state.downloadedPath, 'C:\\cached.exe');
    expect(state.downloadSource, 'cache');
    expect(state.release?.version, '0.2.0');
    expect(service.cleanupCalls, greaterThan(0));
  });

  test('check reports upToDate without an available release', () async {
    final (container, _) = await _container(available: false);
    await container.read(updateProvider.notifier).check();
    final state = container.read(updateProvider);
    expect(state.phase, UpdatePhase.upToDate);
    expect(state.available, isFalse);
    expect(state.release?.version, '0.2.0');
  });

  test('check classifies a hash-mismatch failure', () async {
    final (container, _) = await _container(
      throwOnCheck: UpdateException(
        UpdateErrorKind.hashMismatch,
        '安装包 SHA-256 完整性校验失败',
      ),
    );
    await container.read(updateProvider.notifier).check();
    final state = container.read(updateProvider);
    expect(state.phase, UpdatePhase.error);
    expect(state.errorKind, UpdateErrorKind.hashMismatch);
    expect(state.error, contains('SHA-256'));
  });

  test('download exposes verifying then readyToInstall', () async {
    final (container, service) = await _container();
    await container.read(updateProvider.notifier).check();
    expect(container.read(updateProvider).phase, UpdatePhase.available);
    final gate = service.verifyGate = Completer<void>();
    final future = container.read(updateProvider.notifier).download();
    await Future<void>.delayed(Duration.zero);
    final verifying = container.read(updateProvider);
    expect(verifying.phase, UpdatePhase.verifying);
    expect(verifying.downloadSource, 'primary');
    gate.complete();
    await future;
    final ready = container.read(updateProvider);
    expect(ready.phase, UpdatePhase.readyToInstall);
    expect(ready.progress, 1);
    expect(service.lastSource, 'primary');
  });

  test('fallback download reports the fallback source', () async {
    final (container, service) = await _container();
    await container.read(updateProvider.notifier).check();
    service.verifyGate = Completer<void>()..complete();
    await container.read(updateProvider.notifier).download(preferFallback: true);
    expect(service.lastSource, 'fallback');
    expect(container.read(updateProvider).phase, UpdatePhase.readyToInstall);
  });

  test('cancel returns to available and clears the download state', () async {
    final (container, service) = await _container();
    await container.read(updateProvider.notifier).check();
    final gate = service.verifyGate = Completer<void>();
    final future = container.read(updateProvider.notifier).download();
    await Future<void>.delayed(Duration.zero);
    container.read(updateProvider.notifier).cancelDownload();
    gate.complete();
    await future;
    final state = container.read(updateProvider);
    expect(state.phase, UpdatePhase.available);
    expect(state.canceled, isTrue);
    expect(state.downloadedPath, isNull);
    expect(state.progress, 0);
  });
}
