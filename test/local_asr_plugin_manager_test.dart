import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/asr/asr_error_messages.dart';
import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_plugin_manager.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_asr_test_helpers.dart';

typedef _RouteHandler =
    ResponseBody Function(RequestOptions options, Future<void>? cancelFuture);

class _FakeDioAdapter implements HttpClientAdapter {
  _FakeDioAdapter(this._routes, this.calls);

  final Map<String, _RouteHandler> _routes;
  final List<String> calls;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    calls.add(url);
    final handler = _routes[url] ?? _routes[options.uri.path];
    if (handler == null) {
      return ResponseBody.fromString('missing $url', 404);
    }
    return handler(options, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

Dio _fakeDio(Map<String, _RouteHandler> routes, List<String> calls) {
  final dio = Dio();
  dio.httpClientAdapter = _FakeDioAdapter(routes, calls);
  return dio;
}

ResponseBody _bytesBody(List<int> bytes, {int status = 200}) {
  return ResponseBody.fromBytes(
    bytes,
    status,
    headers: {
      Headers.contentLengthHeader: ['${bytes.length}'],
      Headers.contentTypeHeader: ['application/octet-stream'],
    },
  );
}

ResponseBody _jsonBody(String json) {
  return ResponseBody.fromBytes(
    utf8.encode(json),
    200,
    headers: {
      Headers.contentLengthHeader: ['${utf8.encode(json).length}'],
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

void main() {
  const manifestUrl = 'https://manifest.test/asr-manifest.json';
  const runtimeUrl = 'https://cdn.test/runtime.zip';
  const modelUrl = 'https://cdn.test/zh_en.zip';

  late Directory tempRoot;
  late Directory pluginDir;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('asr-plugin-test-');
    pluginDir = Directory('${tempRoot.path}/plugins/asr');
  });

  tearDown(() async {
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
  });

  Uint8List runtimeZip() => createZipBytes({
    'kirami-asr.exe': utf8.encode('rt-exe'),
    'sherpa-onnx-c-api.dll': utf8.encode('sherpa'),
    'onnxruntime.dll': utf8.encode('ort'),
    'onnxruntime_providers_shared.dll': utf8.encode('ort-prov'),
  });

  Uint8List modelZip() => createZipBytes({
    'encoder.int8.onnx': utf8.encode('encoder'),
    'decoder.onnx': utf8.encode('decoder'),
    'joiner.int8.onnx': utf8.encode('joiner'),
    'tokens.txt': utf8.encode('tokens'),
  });

  String validManifest({
    List<String>? runtimeUrls,
    List<String>? modelUrls,
    String? runtimeShaOverride,
    String? modelShaOverride,
    int? runtimeSizeOverride,
    int? modelSizeOverride,
    String runtimeId = 'sherpa-onnx-v2.0.4-win-x64-mt-cpu',
    String modelId = 'x-asr-480ms-zh-en-int8-2026-06-05',
  }) {
    final rt = runtimeZip();
    final md = modelZip();
    return manifestJson(
      runtimeUrl: runtimeUrl,
      modelUrl: modelUrl,
      runtimeUrls: runtimeUrls,
      modelUrls: modelUrls,
      runtimeId: runtimeId,
      modelId: modelId,
      runtimeSize: runtimeSizeOverride ?? rt.length,
      runtimeSha: runtimeShaOverride ?? _sha(rt),
      modelSize: modelSizeOverride ?? md.length,
      modelSha: modelShaOverride ?? _sha(md),
    );
  }

  test('downloads runtime then model, installs atomically and uninstalls', () async {
    final calls = <String>[];
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(validManifest()),
      runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    // Fresh manager starts in hydrating until disk state is loaded.
    expect(manager.hydrating, isTrue);
    expect(manager.phase, LocalAsrInstallPhase.hydrating);
    await manager.initialize();
    expect(manager.phase, LocalAsrInstallPhase.idle);

    await manager.startInstall();
    expect(manager.installed, isTrue);
    expect(manager.phase, LocalAsrInstallPhase.installed);
    expect(manager.progress, 1);
    expect(manager.receivedBytes, manager.totalBytes);
    expect(calls, [manifestUrl, runtimeUrl, modelUrl]);
    expect(manager.runtimeExePath, endsWith(r'kirami-asr.exe'));
    expect(File(manager.runtimeExePath!).readAsStringSync(), 'rt-exe');
    expect(File('${manager.modelDir}/tokens.txt').readAsStringSync(), 'tokens');
    expect(File('${pluginDir.path}/installed.json').existsSync(), isTrue);
    expect(Directory('${pluginDir.path}/staging').existsSync(), isFalse);
    expect(Directory('${pluginDir.path}/runtime').existsSync(), isTrue);

    final reloaded = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(reloaded.dispose);
    await reloaded.initialize();
    expect(reloaded.installed, isTrue);
    expect(reloaded.installedBytes, greaterThan(0));
    expect(reloaded.phase, LocalAsrInstallPhase.installed);

    final keep = File('${tempRoot.path}/keep.txt');
    await keep.writeAsString('keep');
    final freed = await reloaded.uninstall();
    expect(freed, greaterThan(0));
    expect(reloaded.installed, isFalse);
    expect(reloaded.phase, LocalAsrInstallPhase.idle);
    expect(await pluginDir.exists(), isFalse);
    expect(await keep.exists(), isTrue);
  });

  test('cold restart hydrates installed state offline and notifies listeners', () async {
    final calls = <String>[];
    final installerDio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(validManifest()),
      runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, calls);
    final first = LocalAsrPluginManager(
      dio: installerDio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    await first.initialize();
    await first.startInstall();
    expect(first.installed, isTrue);
    final expectedBytes = first.installedBytes;
    final expectedExe = first.runtimeExePath;
    final expectedModelDir = first.modelDir;
    first.dispose();

    // Instance B must not need any network or manifest fetch.
    final offlineCalls = <String>[];
    final offlineDio = _fakeDio({
      for (final url in [manifestUrl, runtimeUrl, modelUrl])
        url: (_, _) => throw StateError('unexpected network request: $url'),
    }, offlineCalls);
    final second = LocalAsrPluginManager(
      dio: offlineDio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(second.dispose);
    final phases = <LocalAsrInstallPhase>[];
    second.addListener(() => phases.add(second.phase));
    expect(second.hydrating, isTrue);
    expect(second.installed, isFalse);

    await second.initialize();
    expect(second.hydrating, isFalse);
    expect(second.installed, isTrue);
    expect(second.phase, LocalAsrInstallPhase.installed);
    expect(second.broken, isFalse);
    expect(second.installedBytes, expectedBytes);
    expect(second.runtimeExePath, expectedExe);
    expect(second.modelDir, expectedModelDir);
    expect(offlineCalls, isEmpty);
    expect(phases, contains(LocalAsrInstallPhase.installed));
    expect(second.manifest, isNull);
  });

  test('hydration uses a single resolved plugin directory handle', () async {
    var resolutions = 0;
    final first = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(validManifest()),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(modelZip()),
      }, []),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async {
        resolutions++;
        return pluginDir;
      },
    );
    await first.initialize();
    await first.startInstall();
    expect(resolutions, 1);
    expect(first.runtimeExePath, startsWith(pluginDir.path));
    expect(first.modelDir, startsWith(pluginDir.path));

    final second = LocalAsrPluginManager(
      pluginDirProvider: () async {
        resolutions++;
        return pluginDir;
      },
    );
    addTearDown(second.dispose);
    // Concurrent init/refresh/ensureReady share one directory resolution.
    await Future.wait([
      second.initialize(),
      second.refreshLocalState(),
      second.ensureReady(),
    ]);
    expect(resolutions, 2);
    expect(second.installed, isTrue);
    expect(second.runtimeExePath, first.runtimeExePath);
  });

  test('damaged model file after restart is reported as corrupted, not uninstalled', () async {
    final manager = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(validManifest()),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(modelZip()),
      }, []),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    final modelDir = manager.modelDir!;
    manager.dispose();

    File('$modelDir/encoder.int8.onnx').deleteSync();
    final broken = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(broken.dispose);
    await broken.initialize();
    expect(broken.installed, isFalse);
    expect(broken.hydrating, isFalse);
    expect(broken.corrupted, isTrue);
    expect(broken.broken, isTrue);
    expect(broken.phase, LocalAsrInstallPhase.corrupted);
    expect(broken.errorCode, 'INSTALL_BROKEN');
    expect(broken.error, AsrErrorMessages.corruptedInstall);
    expect(broken.hasFilesOnDisk, isTrue);
  });

  test('refreshLocalState rescans disk and reports corruption without network', () async {
    final calls = <String>[];
    var failNetwork = false;
    final manager = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(validManifest()),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(modelZip()),
      }, calls),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    final callsAfterInstall = calls.length;
    final modelDir = manager.modelDir!;

    File('$modelDir/decoder.onnx').deleteSync();
    var notified = 0;
    manager.addListener(() => notified++);
    await manager.refreshLocalState();
    expect(manager.installed, isFalse);
    expect(manager.corrupted, isTrue);
    expect(manager.error, AsrErrorMessages.corruptedInstall);
    expect(notified, greaterThan(0));
    expect(calls.length, callsAfterInstall);
    // network failure flag is kept referenced to document no fetch happens.
    expect(failNetwork, isFalse);
  });

  test('refreshLocalState preserves a transient install error', () async {
    final calls = <String>[];
    final manager = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _bytesBody(utf8.encode('missing'), status: 404),
      }, calls),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.phase, LocalAsrInstallPhase.error);
    expect(manager.error, AsrErrorMessages.manifestNotFound);
    await manager.refreshLocalState();
    expect(manager.phase, LocalAsrInstallPhase.error);
    expect(manager.error, AsrErrorMessages.manifestNotFound);
    expect(manager.errorCode, 'MANIFEST_FAILED');
  });

  test('missing installed.json with residual plugin files is corrupted', () async {
    final manager = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(validManifest()),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(modelZip()),
      }, []),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    await manager.initialize();
    await manager.startInstall();
    manager.dispose();
    File('${pluginDir.path}/installed.json').deleteSync();

    final reloaded = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(reloaded.dispose);
    await reloaded.initialize();
    expect(reloaded.installed, isFalse);
    expect(reloaded.corrupted, isTrue);
    expect(reloaded.error, AsrErrorMessages.corruptedInstall);
  });

  test('falls back across download sources on HTTP error and hash mismatch', () async {
    final calls = <String>[];
    const runtimeBad = 'https://mirror-bad.test/kirami/plugins/asr/runtime.zip';
    const runtimeGood = 'https://github.test/runtime.zip';
    const modelBad = 'https://mirror-bad.test/kirami/plugins/asr/zh_en.zip';
    const modelGood = 'https://github.test/zh_en.zip';
    final rt = runtimeZip();
    final md = modelZip();
    final badModel = Uint8List.fromList(md)..[0] ^= 0xFF;
    final manifest = manifestJson(
      runtimeUrl: runtimeBad,
      modelUrl: modelBad,
      runtimeUrls: const [runtimeBad, runtimeGood],
      modelUrls: const [modelBad, modelGood],
      runtimeSize: rt.length,
      runtimeSha: _sha(rt),
      modelSize: md.length,
      modelSha: _sha(md),
    );
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(manifest),
      runtimeBad: (_, _) => _bytesBody(utf8.encode('missing'), status: 404),
      runtimeGood: (_, _) => _bytesBody(rt),
      modelBad: (_, _) => _bytesBody(badModel),
      modelGood: (_, _) => _bytesBody(md),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    expect(calls, [
      manifestUrl,
      runtimeBad,
      runtimeGood,
      modelBad,
      modelGood,
    ]);
  });

  test('manifest source falls back to second HTTPS URL', () async {
    final calls = <String>[];
    final fallback = 'https://fallback.test/asr-manifest.json';
    final dio = _fakeDio({
      manifestUrl: (_, _) => _bytesBody(utf8.encode('missing'), status: 404),
      fallback: (_, _) => _jsonBody(validManifest()),
      runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: [manifestUrl, fallback],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    expect(calls.take(2), [manifestUrl, fallback]);
  });

  test('manifest primary SNI reset falls back to GitHub raw manifest', () async {
    final calls = <String>[];
    final dio = _fakeDio({
      AsrDistribution.manifestPrimaryUrl: (options, _) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          error: const HandshakeException('SNI reset by peer'),
          message: 'Connection was reset',
        );
      },
      AsrDistribution.manifestFallbackUrl: (_, _) =>
          _jsonBody(validManifest()),
      runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: AsrDistribution.manifestUrls,
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    expect(calls.take(2), [
      AsrDistribution.manifestPrimaryUrl,
      AsrDistribution.manifestFallbackUrl,
    ]);
  });

  test('hash mismatch on all sources fails cleanly and writes no install marker', () async {
    final calls = <String>[];
    final rt = runtimeZip();
    final manifest = validManifest(
      runtimeUrls: const [runtimeUrl, 'https://cdn2.test/runtime.zip'],
      runtimeShaOverride: _sha(utf8.encode('different')),
    );
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(manifest),
      runtimeUrl: (_, _) => _bytesBody(rt),
      'https://cdn2.test/runtime.zip': (_, _) => _bytesBody(rt),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isFalse);
    expect(manager.phase, LocalAsrInstallPhase.error);
    expect(manager.errorCode, 'HASH_MISMATCH');
    expect(manager.error, AsrErrorMessages.packageInvalid);
    expect(File('${pluginDir.path}/installed.json').existsSync(), isFalse);
    expect(
      Directory(pluginDir.path).existsSync() &&
          Directory('${pluginDir.path}/staging').existsSync(),
      isFalse,
    );
    expect(Directory('${pluginDir.path}/runtime').existsSync(), isFalse);
  });

  test('corrupt zip and missing required files fail extraction without install', () async {
    final rt = runtimeZip();
    final bad = Uint8List.fromList(utf8.encode('this is not a zip'));
    final manifest = manifestJson(
      runtimeUrl: runtimeUrl,
      modelUrl: modelUrl,
      runtimeSize: bad.length,
      runtimeSha: _sha(bad),
    );
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(manifest),
      runtimeUrl: (_, _) => _bytesBody(bad),
    }, []);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isFalse);
    expect(manager.phase, LocalAsrInstallPhase.error);
    expect(manager.errorCode, anyOf('EXTRACT_FAILED', 'EXTRACT_UNSAFE'));
    expect(manager.error, AsrErrorMessages.packageInvalid);
    expect(Directory('${pluginDir.path}/staging').existsSync(), isFalse);

    final missing = createZipBytes({'readme.txt': utf8.encode('hi')});
    final missingManifest = manifestJson(
      runtimeUrl: runtimeUrl,
      modelUrl: modelUrl,
      runtimeSize: missing.length,
      runtimeSha: _sha(missing),
      modelSize: modelZip().length,
      modelSha: _sha(modelZip()),
    );
    final dio2 = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(missingManifest),
      runtimeUrl: (_, _) => _bytesBody(missing),
    }, []);
    final manager2 = LocalAsrPluginManager(
      dio: dio2,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager2.dispose);
    await manager2.initialize();
    await manager2.startInstall();
    expect(manager2.installed, isFalse);
    expect(manager2.phase, LocalAsrInstallPhase.error);
    expect(manager2.errorCode, 'MISSING_FILES');
    expect(manager2.error, AsrErrorMessages.packageInvalid);
    expect(rt.isNotEmpty, isTrue);
  });

  test('cancel removes staging and returns to idle', () async {
    final controller = StreamController<Uint8List>();
    final rt = runtimeZip();
    final manifest = validManifest();
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(manifest),
      runtimeUrl: (_, _) {
        scheduleMicrotask(() {
          controller.add(Uint8List.sublistView(rt, 0, rt.length ~/ 2));
        });
        return ResponseBody(
          controller.stream,
          200,
          headers: {
            Headers.contentLengthHeader: ['${rt.length}'],
          },
        );
      },
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, []);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    addTearDown(controller.close);
    await manager.initialize();
    final progress = Completer<void>();
    manager.addListener(() {
      if (manager.receivedBytes > 0 && !progress.isCompleted) {
        progress.complete();
      }
    });
    final installFuture = manager.startInstall();
    await progress.future.timeout(const Duration(seconds: 3));
    expect(manager.bytesPerSecond, greaterThanOrEqualTo(0));
    manager.cancelInstall();
    expect(manager.busy, isFalse);
    expect(manager.phase, LocalAsrInstallPhase.idle);
    await installFuture.timeout(const Duration(seconds: 3));
    expect(manager.installed, isFalse);
    expect(manager.receivedBytes, 0);
    expect(manager.bytesPerSecond, 0);
    expect(Directory('${pluginDir.path}/staging').existsSync(), isFalse);
    expect(Directory('${pluginDir.path}/runtime').existsSync(), isFalse);
  });

  test('maps manifest HTTP/network exceptions to short Chinese hints in manager state', () async {
    Future<LocalAsrPluginManager> failingManager(_RouteHandler handler) async {
      final dio = _fakeDio({manifestUrl: handler}, []);
      final manager = LocalAsrPluginManager(
        dio: dio,
        manifestUrls: const [manifestUrl],
        pluginDirProvider: () async => pluginDir,
      );
      addTearDown(manager.dispose);
      await manager.initialize();
      return manager;
    }

    void expectSafeUiError(String? message, String expected) {
      expect(message, expected);
      expect(message!.contains('DioException'), isFalse);
      expect(message.contains('RequestOptions'), isFalse);
      expect(message.contains('developer.mozilla.org'), isFalse);
    }

    final notFound = await failingManager(
      (_, _) => _bytesBody(utf8.encode('not found'), status: 404),
    );
    await notFound.startInstall();
    expect(notFound.errorCode, 'MANIFEST_FAILED');
    expectSafeUiError(notFound.error, AsrErrorMessages.manifestNotFound);

    final serverError = await failingManager(
      (_, _) => _bytesBody(utf8.encode('bad gateway'), status: 503),
    );
    await serverError.startInstall();
    expectSafeUiError(serverError.error, AsrErrorMessages.mirrorUnavailable);

    final timeout = await failingManager((options, _) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    });
    await timeout.startInstall();
    expectSafeUiError(timeout.error, AsrErrorMessages.networkFailed);

    final reset = await failingManager((options, _) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: const SocketException('Connection reset by peer'),
        message: 'Connection reset',
      );
    });
    await reset.startInstall();
    expectSafeUiError(reset.error, AsrErrorMessages.networkFailed);

    final calls = <String>[];
    final runtimeNotFound = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(
          validManifest(runtimeUrls: const [runtimeUrl]),
        ),
        runtimeUrl: (_, _) => _bytesBody(utf8.encode('missing'), status: 404),
      }, calls),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(runtimeNotFound.dispose);
    await runtimeNotFound.initialize();
    await runtimeNotFound.startInstall();
    expect(runtimeNotFound.errorCode, 'DOWNLOAD_FAILED');
    expectSafeUiError(runtimeNotFound.error, AsrErrorMessages.manifestNotFound);
  });

  test('rejects install early when disk space is insufficient', () async {
    final calls = <String>[];
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(validManifest()),
    }, calls);
    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
      freeDiskBytesProvider: (_) async => 1024,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.phase, LocalAsrInstallPhase.error);
    expect(manager.errorCode, 'DISK_SPACE_INSUFFICIENT');
    expect(manager.installed, isFalse);
    expect(calls, [manifestUrl]);
    expect(Directory('${pluginDir.path}/staging').existsSync(), isFalse);
  });

  test('broken install is detected, can be reinstalled, and failure keeps old version', () async {
    final manifest = validManifest();
    Dio makeDio(List<String> calls, {String? overrideManifest}) => _fakeDio({
      manifestUrl: (_, _) => _jsonBody(overrideManifest ?? manifest),
      runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
      modelUrl: (_, _) => _bytesBody(modelZip()),
    }, calls);

    final manager = LocalAsrPluginManager(
      dio: makeDio([], overrideManifest: manifest),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();
    await manager.startInstall();
    expect(manager.installed, isTrue);
    final runtimeExe = manager.runtimeExePath!;
    final modelDir = manager.modelDir!;

    File('$modelDir/tokens.txt').deleteSync();
    final broken = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(broken.dispose);
    await broken.initialize();
    expect(broken.installed, isFalse);
    expect(broken.broken, isTrue);
    expect(broken.corrupted, isTrue);
    expect(broken.errorCode, 'INSTALL_BROKEN');
    expect(broken.hasFilesOnDisk, isTrue);

    final brokenModel = Uint8List.fromList(utf8.encode('not-a-zip'));
    final badManifest = validManifest(
      runtimeShaOverride: _sha(runtimeZip()),
      modelSizeOverride: brokenModel.length,
      modelShaOverride: _sha(brokenModel),
    );
    final failing = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(badManifest),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(brokenModel),
      }, []),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(failing.dispose);
    await failing.initialize();
    expect(failing.installed, isFalse);
    expect(failing.broken, isTrue);
    final retry = LocalAsrPluginManager(
      dio: makeDio([]),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(retry.dispose);
    await retry.initialize();
    await retry.startInstall();
    expect(retry.installed, isTrue);
    expect(File(runtimeExe).readAsStringSync(), 'rt-exe');
    expect(File('$modelDir/tokens.txt').readAsStringSync(), 'tokens');

    final failing2 = LocalAsrPluginManager(
      dio: _fakeDio({
        manifestUrl: (_, _) => _jsonBody(badManifest),
        runtimeUrl: (_, _) => _bytesBody(runtimeZip()),
        modelUrl: (_, _) => _bytesBody(brokenModel),
      }, []),
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(failing2.dispose);
    await failing2.initialize();
    expect(failing2.installed, isTrue);
    await failing2.startInstall();
    expect(failing2.phase, LocalAsrInstallPhase.installed);
    expect(failing2.installed, isTrue);
    expect(File(runtimeExe).readAsStringSync(), 'rt-exe');
    expect(File('$modelDir/tokens.txt').readAsStringSync(), 'tokens');
    expect(File('${pluginDir.path}/installed.json').existsSync(), isTrue);
  });

  test('dual profiles hydrate independently, lock serial downloads, and uninstall safely', () async {
    const gpuRuntimeUrl = 'https://cdn.test/gpu-runtime.zip';
    const gpuModelUrl = 'https://cdn.test/gpu-multi.zip';
    final gpuRt = createZipBytes({
      'kirami-asr-sensevoice.exe': utf8.encode('sv-exe'),
    });
    final gpuMd = createZipBytes({
      'sensevoice-small-q8.gguf': utf8.encode('sv-q8-gguf'),
      'fsmn-vad.gguf': utf8.encode('vad-gguf'),
    });
    final cpuRt = runtimeZip();
    final cpuMd = modelZip();
    final dualManifest = manifestJson(
      runtimeUrl: runtimeUrl,
      modelUrl: modelUrl,
      runtimeSize: cpuRt.length,
      runtimeSha: _sha(cpuRt),
      modelSize: cpuMd.length,
      modelSha: _sha(cpuMd),
      profiles: {
        'sensevoice_multi_vulkan': {
          'backend': 'vulkan',
          'markerFile': 'installed_sensevoice.json',
          'installedBytes': 24,
          'runtime': {
            'id': 'sensevoice-ggml-vulkan-win-x64',
            'version': '0.1.0-1',
            'entry': 'kirami-asr-sensevoice.exe',
            'archive': {
              'urls': [gpuRuntimeUrl],
              'size': gpuRt.length,
              'sha256': _sha(gpuRt),
            },
          },
          'model': {
            'pack': 'multi',
            'id': 'sensevoice-small-q8-2026-12-21',
            'version': '2026-12-21',
            'languages': ['auto', 'zh', 'en', 'ja', 'ko', 'yue'],
            'archive': {
              'urls': [gpuModelUrl],
              'size': gpuMd.length,
              'sha256': _sha(gpuMd),
            },
          },
          'requiredRuntimeFiles': ['kirami-asr-sensevoice.exe'],
          'requiredModelFiles': ['sensevoice-small-q8.gguf', 'fsmn-vad.gguf'],
        },
      },
    );

    final cpuGate = Completer<void>();
    final calls = <String>[];
    final dio = _fakeDio({
      manifestUrl: (_, _) => _jsonBody(dualManifest),
      runtimeUrl: (_, _) => ResponseBody(
        () async* {
          await cpuGate.future;
          yield cpuRt;
        }(),
        200,
        headers: {
          Headers.contentLengthHeader: ['${cpuRt.length}'],
          Headers.contentTypeHeader: ['application/octet-stream'],
        },
      ),
      modelUrl: (_, _) => _bytesBody(cpuMd),
      gpuRuntimeUrl: (_, _) => _bytesBody(gpuRt),
      gpuModelUrl: (_, _) => _bytesBody(gpuMd),
    }, calls);

    final manager = LocalAsrPluginManager(
      dio: dio,
      manifestUrls: const [manifestUrl],
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(manager.dispose);
    await manager.initialize();

    // Start CPU download; GPU download must be rejected by the global serial lock.
    final cpuInstall = manager.startInstall(
      profile: AsrProfileId.zipformerZhEnCpu,
    );
    await flushAsrMicrotasks();
    expect(manager.isBusy(AsrProfileId.zipformerZhEnCpu), isTrue);
    expect(
      manager.isBlockedByOtherDownload(AsrProfileId.sensevoiceMultiVulkan),
      isTrue,
    );
    await manager.startInstall(profile: AsrProfileId.sensevoiceMultiVulkan);
    expect(calls.contains(gpuRuntimeUrl), isFalse);

    cpuGate.complete();
    await cpuInstall;
    expect(manager.isInstalled(AsrProfileId.zipformerZhEnCpu), isTrue);
    expect(manager.isInstalled(AsrProfileId.sensevoiceMultiVulkan), isFalse);

    // Install GPU independently.
    await manager.startInstall(profile: AsrProfileId.sensevoiceMultiVulkan);
    expect(manager.isInstalled(AsrProfileId.sensevoiceMultiVulkan), isTrue);
    expect(File('${pluginDir.path}/installed.json').existsSync(), isTrue);
    expect(
      File('${pluginDir.path}/installed_sensevoice.json').existsSync(),
      isTrue,
    );

    // Cold-restart hydration with both intact.
    final hydrated = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(hydrated.dispose);
    await hydrated.initialize();
    expect(hydrated.isInstalled(AsrProfileId.zipformerZhEnCpu), isTrue);
    expect(hydrated.isInstalled(AsrProfileId.sensevoiceMultiVulkan), isTrue);

    // Uninstalling CPU must leave GPU completely intact.
    final freedCpu = await hydrated.uninstall(
      profile: AsrProfileId.zipformerZhEnCpu,
    );
    expect(freedCpu, greaterThan(0));
    expect(hydrated.isInstalled(AsrProfileId.zipformerZhEnCpu), isFalse);
    expect(hydrated.isInstalled(AsrProfileId.sensevoiceMultiVulkan), isTrue);
    expect(pluginDir.existsSync(), isTrue);

    // Cold-restart with GPU-only must keep CPU idle (NOT corrupted).
    final gpuOnly = LocalAsrPluginManager(
      pluginDirProvider: () async => pluginDir,
    );
    addTearDown(gpuOnly.dispose);
    await gpuOnly.initialize();
    expect(gpuOnly.phase, LocalAsrInstallPhase.idle);
    expect(gpuOnly.isCorrupted(AsrProfileId.zipformerZhEnCpu), isFalse);
    expect(gpuOnly.isInstalled(AsrProfileId.sensevoiceMultiVulkan), isTrue);

    // Corrupting GPU leaves CPU unaffected when reinstalled.
    File('${gpuOnly.modelDirFor(AsrProfileId.sensevoiceMultiVulkan)!}/fsmn-vad.gguf')
        .deleteSync();
    await gpuOnly.refreshLocalState();
    expect(gpuOnly.isCorrupted(AsrProfileId.sensevoiceMultiVulkan), isTrue);
    expect(gpuOnly.phase, LocalAsrInstallPhase.idle);

    // Uninstalling the last remaining profile cleans up plugins/asr root.
    await gpuOnly.uninstall(profile: AsrProfileId.sensevoiceMultiVulkan);
    expect(pluginDir.existsSync(), isFalse);
  });
}
