import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../storage/app_storage.dart';
import 'asr_error_messages.dart';
import 'asr_manifest.dart';
import 'disk_space.dart';
import 'local_asr_installer.dart';

enum LocalAsrInstallPhase {
  /// Reading local marker files and verifying files before any network or disk
  /// write. UI shows a lightweight transitional state until this ends.
  hydrating,
  idle,
  loadingManifest,
  downloading,
  verifying,
  extracting,
  installing,
  installed,
  corrupted,
  error,
}

bool isAsrInstallPhaseBusy(LocalAsrInstallPhase phase) =>
    phase == LocalAsrInstallPhase.loadingManifest ||
    phase == LocalAsrInstallPhase.downloading ||
    phase == LocalAsrInstallPhase.verifying ||
    phase == LocalAsrInstallPhase.extracting ||
    phase == LocalAsrInstallPhase.installing;

/// Immutable snapshot of one independently managed ASR plugin slot.
@immutable
class AsrProfileState {
  const AsrProfileState({
    required this.profile,
    this.phase = LocalAsrInstallPhase.hydrating,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.installedBytes = 0,
    this.error,
    this.errorCode,
    this.runtime,
    this.model,
  });

  final AsrProfileId profile;
  final LocalAsrInstallPhase phase;
  final double progress;
  final int receivedBytes;
  final int totalBytes;
  final int bytesPerSecond;
  final int installedBytes;
  final String? error;
  final String? errorCode;
  final AsrRuntimeSpec? runtime;
  final AsrModelSpec? model;

  bool get installed => runtime != null && model != null;
  bool get hydrating => phase == LocalAsrInstallPhase.hydrating;
  bool get corrupted => phase == LocalAsrInstallPhase.corrupted;
  bool get broken => corrupted;
  bool get busy => isAsrInstallPhaseBusy(phase);
  bool get hasFilesOnDisk => installedBytes > 0;
  bool get hasError => error != null;
}

class _MutableProfileSlot {
  _MutableProfileSlot(this.profile);

  final AsrProfileId profile;
  AsrRuntimeSpec? runtime;
  AsrModelSpec? model;
  LocalAsrInstallPhase phase = LocalAsrInstallPhase.hydrating;
  double progress = 0;
  int receivedBytes = 0;
  int totalBytes = 0;
  int bytesPerSecond = 0;
  int installedBytes = 0;
  String? error;
  String? errorCode;

  bool get installed => runtime != null && model != null;
  bool get busy => isAsrInstallPhaseBusy(phase);

  AsrProfileState snapshot() => AsrProfileState(
    profile: profile,
    phase: phase,
    progress: progress.clamp(0.0, 1.0),
    receivedBytes: receivedBytes,
    totalBytes: totalBytes,
    bytesPerSecond: bytesPerSecond,
    installedBytes: installedBytes,
    error: error,
    errorCode: errorCode,
    runtime: runtime,
    model: model,
  );
}

class _AsrCancelled implements Exception {
  const _AsrCancelled();
}

class _StagedPackage {
  const _StagedPackage({
    required this.extractDir,
    required this.fileSizes,
  });

  final Directory extractDir;
  final Map<String, int> fileSizes;
}

class _AppliedSwap {
  const _AppliedSwap({required this.targetPath, this.backupPath});

  final String targetPath;
  final String? backupPath;
}

class LocalAsrPluginManager extends ChangeNotifier {
  LocalAsrPluginManager({
    Dio? dio,
    List<String>? manifestUrls,
    Future<Directory> Function()? pluginDirProvider,
    String? manifestJson,
    this.freeDiskBytesProvider,
  }) : _dio = dio ?? Dio(),
       _manifestUrls = manifestUrls ?? AsrDistribution.manifestUrls,
       _pluginDirProvider = pluginDirProvider ?? _defaultPluginDir,
       _manifestJsonOverride = manifestJson,
       _slots = {
         for (final id in AsrProfileId.values) id: _MutableProfileSlot(id),
       };

  final Dio _dio;
  final List<String> _manifestUrls;
  final Future<Directory> Function() _pluginDirProvider;
  final String? _manifestJsonOverride;
  final Future<int?> Function(String path)? freeDiskBytesProvider;
  final Map<AsrProfileId, _MutableProfileSlot> _slots;

  static const runtimeFiles = <String>[
    'sherpa-onnx-c-api.dll',
    'onnxruntime.dll',
    'onnxruntime_providers_shared.dll',
  ];
  static const modelFiles = <String>[
    'encoder.int8.onnx',
    'decoder.onnx',
    'joiner.int8.onnx',
    'tokens.txt',
  ];

  Future<void>? _initializeFuture;
  Future<Directory>? _pluginDirFuture;
  Directory? _pluginDir;
  AsrManifest? _manifest;
  AsrProfileId? _activeInstallProfile;
  CancelToken? _cancelToken;
  int _generation = 0;
  Future<void>? _activeInstall;
  bool _disposed = false;
  final Stopwatch _downloadWatch = Stopwatch();

  static bool _isLoopbackHost(String host) =>
      host == '127.0.0.1' || host == 'localhost' || host == '::1';

  static Future<Directory> _defaultPluginDir() async {
    final root = await AppStorage.resolveRoot();
    final dir = Directory(p.join(root.path, 'plugins', 'asr'));
    if (!await dir.exists()) {
      await AppStorage.retryFileSystem(() => dir.create(recursive: true));
    }
    return dir;
  }

  /// Resolves the plugin directory exactly once per manager instance so
  /// startup hydration, install, uninstall and runtime lookups all share the
  /// same directory handle (single source of truth).
  Future<Directory> _resolvePluginDir() {
    final resolved = _pluginDir;
    if (resolved != null) return Future<Directory>.value(resolved);
    return _pluginDirFuture ??= () async {
      try {
        final dir = await _pluginDirProvider();
        _pluginDir = dir;
        return dir;
      } catch (_) {
        _pluginDirFuture = null;
        rethrow;
      }
    }();
  }

  AsrProfileState stateOf(AsrProfileId profile) => _slots[profile]!.snapshot();

  AsrProfileId? get activeDownloadProfile => _activeInstallProfile;

  bool get anyBusy =>
      _activeInstallProfile != null ||
      _slots.values.any((slot) => slot.busy);

  bool get anyInstalled => _slots.values.any((slot) => slot.installed);

  bool isInstalled(AsrProfileId profile) => stateOf(profile).installed;
  bool isBusy(AsrProfileId profile) => stateOf(profile).busy;
  bool isHydrating(AsrProfileId profile) => stateOf(profile).hydrating;
  bool isCorrupted(AsrProfileId profile) => stateOf(profile).corrupted;
  bool isBlockedByOtherDownload(AsrProfileId profile) {
    final active = activeDownloadProfile;
    return active != null && active != profile;
  }

  int estimatedDownloadBytesFor(AsrProfileId profile) =>
      _manifest?.estimatedDownloadBytesFor(profile) ??
      profile.defaultEstimatedDownloadBytes;

  String? runtimeExePathFor(AsrProfileId profile) {
    final runtime = _slots[profile]!.runtime;
    final dir = _pluginDir;
    if (runtime == null || dir == null) return null;
    return p.join(dir.path, 'runtime', runtime.id, runtime.entry);
  }

  String? modelDirFor(AsrProfileId profile) {
    final model = _slots[profile]!.model;
    final dir = _pluginDir;
    if (model == null || dir == null) return null;
    return p.join(dir.path, 'models', model.pack, model.id);
  }

  // Legacy single-profile getters delegating to the lightweight CPU profile.
  LocalAsrInstallPhase get phase =>
      stateOf(AsrProfileId.zipformerZhEnCpu).phase;
  double get progress => stateOf(AsrProfileId.zipformerZhEnCpu).progress;
  int get receivedBytes =>
      stateOf(AsrProfileId.zipformerZhEnCpu).receivedBytes;
  int get totalBytes => stateOf(AsrProfileId.zipformerZhEnCpu).totalBytes;
  int get bytesPerSecond =>
      stateOf(AsrProfileId.zipformerZhEnCpu).bytesPerSecond;
  int get installedBytes =>
      stateOf(AsrProfileId.zipformerZhEnCpu).installedBytes;
  String? get error => stateOf(AsrProfileId.zipformerZhEnCpu).error;
  String? get errorCode => stateOf(AsrProfileId.zipformerZhEnCpu).errorCode;
  AsrManifest? get manifest => _manifest;
  bool get installed => isInstalled(AsrProfileId.zipformerZhEnCpu);
  bool get hydrating => _slots.values.any((slot) => slot.phase == LocalAsrInstallPhase.hydrating);
  bool get corrupted => stateOf(AsrProfileId.zipformerZhEnCpu).corrupted;
  bool get broken => corrupted;
  bool get hasFilesOnDisk =>
      stateOf(AsrProfileId.zipformerZhEnCpu).hasFilesOnDisk;
  bool get busy => isBusy(AsrProfileId.zipformerZhEnCpu);
  bool get hasError => stateOf(AsrProfileId.zipformerZhEnCpu).hasError;
  int get estimatedDownloadBytes =>
      estimatedDownloadBytesFor(AsrProfileId.zipformerZhEnCpu);
  /// Legacy internal label retained for diagnostics/tests; user-facing UI must
  /// not render raw storage paths.
  String get installLocationLabel => 'plugins/asr';
  String? get pluginDirPath => _pluginDir?.path;
  String? get runtimeExePath =>
      runtimeExePathFor(AsrProfileId.zipformerZhEnCpu);
  String? get modelDir => modelDirFor(AsrProfileId.zipformerZhEnCpu);

  Future<void> initialize() => _initializeFuture ??= _initialize();

  /// Re-scans local disk state. Used when entering settings/player surfaces so
  /// externally changed files are picked up without any network request.
  Future<void> refreshLocalState() async {
    if (_disposed) return;
    if (_initializeFuture == null) {
      await initialize();
      return;
    }
    if (hydrating) {
      await initialize();
      return;
    }
    if (anyBusy) return;
    try {
      final dir = await _resolvePluginDir();
      await _cleanupStaging(dir);
      await _loadAllInstalled(dir);
      _notify();
    } catch (error) {
      debugPrint('[asr] plugin local refresh failed: $error');
    }
  }

  /// Ensures local disk hydration finished before checking [installed] or
  /// [isInstalled]. Never touches the network, and repeated calls share the
  /// same in-flight future.
  Future<void> ensureReady() async {
    if (_disposed) return;
    if (hydrating) await initialize();
  }

  Future<void> _initialize() async {
    try {
      final dir = await _resolvePluginDir();
      await _cleanupStaging(dir);
      await _loadAllInstalled(dir);
      _notify();
    } catch (error) {
      debugPrint('[asr] plugin directory init failed: $error');
      _pluginDir = null;
      _pluginDirFuture = null;
      for (final slot in _slots.values) {
        slot.errorCode = 'PLUGIN_INIT_FAILED';
        slot.error = AsrErrorMessages.unknown;
        slot.phase = LocalAsrInstallPhase.error;
      }
      _notify();
    }
  }

  Future<void> _cleanupStaging(Directory pluginDir) async {
    final staging = Directory(p.join(pluginDir.path, 'staging'));
    if (await staging.exists()) {
      try {
        await deleteDirectoryIsolated(staging.path);
      } catch (error) {
        debugPrint('[asr] stale staging cleanup failed: $error');
      }
    }
  }

  Future<void> _loadAllInstalled(Directory dir) async {
    for (final profile in AsrProfileId.values) {
      if (_slots[profile]!.busy) continue;
      await _loadProfileInstalled(dir, profile);
    }
  }

  static String _expectedPackFor(AsrProfileId profile) => switch (profile) {
    AsrProfileId.zipformerZhEnCpu => AsrDistribution.modelPack,
    AsrProfileId.sensevoiceMultiVulkan => AsrDistribution.sensevoiceModelPack,
  };

  static bool _isSenseVoiceRuntimeDirName(String name) =>
      name.toLowerCase().startsWith('sensevoice-');

  Future<List<Directory>> _residualDirsFor(
    Directory dir,
    AsrProfileId profile,
  ) async {
    final found = <Directory>[];
    final runtimeRoot = Directory(p.join(dir.path, 'runtime'));
    try {
      if (await runtimeRoot.exists()) {
        await for (final entity in runtimeRoot.list(followLinks: false)) {
          final name = p.basename(entity.path);
          if (name.startsWith('.')) continue;
          final isSv = _isSenseVoiceRuntimeDirName(name);
          final belongs = profile == AsrProfileId.sensevoiceMultiVulkan
              ? isSv
              : !isSv;
          if (belongs && entity is Directory) {
            found.add(entity);
          }
        }
      }
    } catch (error) {
      debugPrint('[asr] runtime residual probe failed for ${profile.wireId}: $error');
    }
    final pack = _expectedPackFor(profile);
    final packDir = Directory(p.join(dir.path, 'models', pack));
    try {
      if (await packDir.exists()) {
        await for (final _ in packDir.list(followLinks: false)) {
          found.add(packDir);
          break;
        }
      }
    } catch (error) {
      debugPrint('[asr] model residual probe failed for ${profile.wireId}: $error');
    }
    return found;
  }

  Future<int> _sumDirsBytes(Iterable<String> paths) async {
    var total = 0;
    for (final path in paths) {
      final dir = Directory(path);
      if (!await dir.exists()) continue;
      try {
        total += await computeDirectoryBytes(path);
      } catch (error) {
        debugPrint('[asr] size probe failed for $path: $error');
      }
    }
    return total;
  }

  Future<void> _loadProfileInstalled(
    Directory dir,
    AsrProfileId profile,
  ) async {
    final slot = _slots[profile]!;
    final markerFile = File(p.join(dir.path, profile.markerFile));
    final expectedPack = _expectedPackFor(profile);

    if (!await markerFile.exists()) {
      slot.runtime = null;
      slot.model = null;
      final residuals = await _residualDirsFor(dir, profile);
      if (residuals.isNotEmpty) {
        slot.installedBytes = await _sumDirsBytes(residuals.map((d) => d.path));
        slot.phase = LocalAsrInstallPhase.corrupted;
        slot.errorCode = 'INSTALL_BROKEN';
        slot.error = AsrErrorMessages.corruptedInstall;
        debugPrint(
          '[asr] ${profile.markerFile} missing but ${profile.wireId} files remain',
        );
      } else if (slot.phase != LocalAsrInstallPhase.error) {
        slot.installedBytes = 0;
        slot.error = null;
        slot.errorCode = null;
        slot.phase = LocalAsrInstallPhase.idle;
      }
      return;
    }

    String? parsedRuntimeId;
    String? parsedModelId;
    try {
      final raw = jsonDecode(await markerFile.readAsString());
      if (raw is! Map) {
        throw FormatException('${profile.markerFile} invalid');
      }
      final runtimeRaw = raw['runtime'];
      final modelRaw = raw['models'] is Map
          ? (raw['models'] as Map)[expectedPack]
          : null;
      if (runtimeRaw is! Map || modelRaw is! Map) {
        throw FormatException('${profile.markerFile} missing entries');
      }
      final runtime = AsrRuntimeSpec.tryParse({
        'id': runtimeRaw['id'],
        'version': runtimeRaw['version'],
        'entry': runtimeRaw['entry'],
        'archive': _dummyArchive,
      });
      final model = AsrModelSpec.tryParse(expectedPack, {
        'id': modelRaw['id'],
        'version': modelRaw['version'],
        'archive': _dummyArchive,
      });
      if (runtime == null || model == null) {
        throw FormatException('${profile.markerFile} entry invalid');
      }
      parsedRuntimeId = runtime.id;
      parsedModelId = model.id;
      final runtimeDir = p.join(dir.path, 'runtime', runtime.id);
      final modelDir = p.join(dir.path, 'models', model.pack, model.id);
      final reqRuntime = _uniqueFiles([
        runtime.entry,
        ...profile.defaultRequiredRuntimeFiles,
      ]);
      final reqModel = profile.defaultRequiredModelFiles;
      _verifyInstalledFiles(
        runtimeDir,
        reqRuntime,
        _parseInstalledSizes(runtimeRaw['files']),
      );
      _verifyInstalledFiles(
        modelDir,
        reqModel,
        _parseInstalledSizes(modelRaw['files']),
      );
      slot.runtime = runtime;
      slot.model = model;
      slot.installedBytes = await _sumDirsBytes([runtimeDir, modelDir]);
      if (await markerFile.exists()) {
        slot.installedBytes += await markerFile.length();
      }
      slot.error = null;
      slot.errorCode = null;
      slot.phase = LocalAsrInstallPhase.installed;
    } catch (error) {
      slot.runtime = null;
      slot.model = null;
      final paths = <String>{};
      if (parsedRuntimeId != null) {
        paths.add(p.join(dir.path, 'runtime', parsedRuntimeId));
      }
      if (parsedModelId != null) {
        paths.add(p.join(dir.path, 'models', expectedPack, parsedModelId));
      }
      if (paths.isEmpty) {
        for (final residual in await _residualDirsFor(dir, profile)) {
          paths.add(residual.path);
        }
      }
      slot.installedBytes = await _sumDirsBytes(paths);
      slot.phase = LocalAsrInstallPhase.corrupted;
      slot.errorCode = 'INSTALL_BROKEN';
      slot.error = AsrErrorMessages.corruptedInstall;
      debugPrint('[asr] installed state invalid (${profile.wireId}): $error');
    }
  }

  static List<String> _uniqueFiles(List<String> files) {
    final result = <String>[];
    for (final file in files) {
      if (file.isNotEmpty && !result.contains(file)) result.add(file);
    }
    return result;
  }

  static const Map<String, Object?> _dummyArchive = {
    'urls': ['https://invalid.local/placeholder.zip'],
    'size': 1,
    'sha256':
        '0000000000000000000000000000000000000000000000000000000000000000',
  };

  static Map<String, int>? _parseInstalledSizes(Object? raw) {
    if (raw is! Map) return null;
    final sizes = <String, int>{};
    for (final entry in raw.entries) {
      if (entry.value is! num || (entry.value as num) <= 0) return null;
      sizes[entry.key.toString()] = (entry.value as num).toInt();
    }
    return sizes;
  }

  static void _verifyInstalledFiles(
    String directory,
    List<String> names,
    Map<String, int>? sizes,
  ) {
    for (final name in names) {
      final file = File(p.join(directory, name));
      if (!file.existsSync() || file.lengthSync() <= 0) {
        throw FormatException('required file missing: $name');
      }
      final expected = sizes?[name];
      if (expected != null && file.lengthSync() != expected) {
        throw FormatException('file size mismatch: $name');
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<AsrManifest> _obtainManifest() async {
    final overrideJson = _manifestJsonOverride?.trim();
    if (overrideJson != null && overrideJson.isNotEmpty) {
      try {
        final parsed = AsrManifest.tryParse(jsonDecode(overrideJson));
        if (parsed != null) return parsed;
        debugPrint('[asr] manifest override rejected by schema validation');
      } catch (error) {
        debugPrint('[asr] manifest override parse failed: $error');
      }
      throw AsrInstallException(
        'MANIFEST_INVALID',
        AsrErrorMessages.unknown,
      );
    }
    if (_manifest != null) return _manifest!;
    Object? lastError;
    for (final url in _manifestUrls) {
      try {
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !(uri.isScheme('https') ||
                (uri.isScheme('http') && _isLoopbackHost(uri.host)))) {
          throw const FormatException('清单地址必须使用 HTTPS');
        }
        final response = await _dio.get<List<int>>(
          url,
          options: Options(
            responseType: ResponseType.bytes,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 20),
            sendTimeout: const Duration(seconds: 10),
          ),
        );
        final bytes = response.data;
        if (bytes == null || bytes.isEmpty) {
          throw const FormatException('清单为空');
        }
        final decoded = jsonDecode(utf8.decode(bytes));
        final parsed = AsrManifest.tryParse(decoded);
        if (parsed == null) throw const FormatException('清单字段无效');
        _manifest = parsed;
        return parsed;
      } catch (error) {
        lastError = error;
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        debugPrint(
          '[asr] manifest source failed url=$url status=${status ?? '-'} error=$error',
        );
      }
    }
    final message = AsrErrorMessages.forError(lastError);
    debugPrint('[asr] manifest fetch failed; userMessage=$message');
    throw AsrInstallException('MANIFEST_FAILED', message);
  }

  /// Installs one plugin profile under a global serial download lock.
  ///
  /// When another profile is actively downloading/installing, this returns
  /// immediately without starting a concurrent connection so the single-stream
  /// mirror bandwidth is never contended.
  Future<void> startInstall({
    AsrProfileId profile = AsrProfileId.zipformerZhEnCpu,
  }) async {
    if (hydrating) await ensureReady();
    final slot = _slots[profile]!;
    if (_disposed || slot.busy || slot.installed) return;
    if (_activeInstallProfile != null && _activeInstallProfile != profile) {
      debugPrint(
        '[asr] serial download lock active for ${_activeInstallProfile!.wireId}; ignoring ${profile.wireId}',
      );
      return;
    }
    final previous = _activeInstall;
    if (previous != null) {
      await previous;
      if (_disposed || slot.busy || slot.installed || anyBusy) return;
    }
    final generation = ++_generation;
    _activeInstallProfile = profile;
    slot.error = null;
    slot.errorCode = null;
    slot.progress = 0;
    slot.receivedBytes = 0;
    slot.totalBytes = 0;
    slot.bytesPerSecond = 0;
    slot.phase = LocalAsrInstallPhase.loadingManifest;
    _notify();
    final future = _runInstall(generation, profile);
    _activeInstall = future;
    try {
      await future;
    } finally {
      if (identical(_activeInstall, future)) {
        _activeInstall = null;
      }
      if (_activeInstallProfile == profile) {
        _activeInstallProfile = null;
        _notify();
      }
    }
  }

  void _ensureGeneration(int generation) {
    if (generation != _generation || _disposed) throw const _AsrCancelled();
  }

  static String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _runInstall(int generation, AsrProfileId profile) async {
    final slot = _slots[profile]!;
    Directory? stagingDir;
    final applied = <_AppliedSwap>[];
    var committed = false;
    File? installedFile;
    String? previousInstalledJson;
    try {
      final dir = await _resolvePluginDir();
      _ensureGeneration(generation);
      final manifest = await _obtainManifest();
      _ensureGeneration(generation);
      final spec = manifest.profileFor(profile);
      if (spec == null) {
        throw AsrInstallException(
          'PROFILE_NOT_AVAILABLE',
          AsrErrorMessages.profileUnavailable,
        );
      }
      final runtime = spec.runtime;
      final model = spec.model;
      final reqRuntime = _uniqueFiles([
        runtime.entry,
        ...spec.requiredRuntimeFiles,
      ]);
      final reqModel = _uniqueFiles(spec.requiredModelFiles);
      slot.totalBytes = runtime.archive.size + model.archive.size;
      slot.bytesPerSecond = 0;
      _downloadWatch
        ..reset()
        ..start();
      final stagingRoot = Directory(p.join(dir.path, 'staging'));
      stagingDir = Directory(p.join(stagingRoot.path, 'g$generation'));
      await AppStorage.retryFileSystem(
        () => stagingDir!.create(recursive: true),
      );
      _ensureGeneration(generation);

      final probe =
          freeDiskBytesProvider ?? (path) async => availableDiskBytesSync(path);
      int? freeBytes;
      try {
        freeBytes = await probe(stagingDir.path);
      } catch (error) {
        debugPrint('[asr] disk space probe failed: $error');
        freeBytes = null;
      }
      final requiredBytes =
          slot.totalBytes * 2 + slot.installedBytes + 64 * 1024 * 1024;
      if (freeBytes != null && freeBytes < requiredBytes) {
        throw AsrInstallException(
          'DISK_SPACE_INSUFFICIENT',
          '磁盘空间不足：安装约需 ${_formatMb(requiredBytes)}，当前可用 ${_formatMb(freeBytes)}',
        );
      }

      final runtimeTarget = Directory(
        p.join(dir.path, 'runtime', runtime.id),
      );
      final modelTarget = Directory(
        p.join(dir.path, 'models', model.pack, model.id),
      );

      var completedBytes = 0;
      final runtimeStaged = await _stagePackage(
        generation,
        slot: slot,
        archive: runtime.archive,
        label: '${profile.wireId}_runtime',
        requiredFiles: reqRuntime,
        stagingDir: stagingDir,
        completedBytes: completedBytes,
        onBytes: (received) =>
            _onBytes(generation, slot, completedBytes, received),
      );
      _ensureGeneration(generation);
      completedBytes += runtime.archive.size;
      final modelStaged = await _stagePackage(
        generation,
        slot: slot,
        archive: model.archive,
        label: '${profile.wireId}_${model.pack}',
        requiredFiles: reqModel,
        stagingDir: stagingDir,
        completedBytes: completedBytes,
        onBytes: (received) =>
            _onBytes(generation, slot, completedBytes, received),
      );
      _ensureGeneration(generation);
      completedBytes += model.archive.size;

      slot.phase = LocalAsrInstallPhase.installing;
      slot.receivedBytes = completedBytes;
      slot.progress = 1;
      slot.bytesPerSecond = 0;
      _downloadWatch.stop();
      _notify();

      installedFile = File(p.join(dir.path, profile.markerFile));
      if (await installedFile.exists()) {
        previousInstalledJson = await installedFile.readAsString();
      }
      _ensureGeneration(generation);

      final swaps = <({Directory target, Directory extract})>[
        (target: runtimeTarget, extract: runtimeStaged.extractDir),
        (target: modelTarget, extract: modelStaged.extractDir),
      ];
      for (final swap in swaps) {
        final target = swap.target;
        final backupPath = '${target.path}.old';
        final backup = Directory(backupPath);
        await AppStorage.retryFileSystem(
          () => target.parent.create(recursive: true),
        );
        String? usedBackup;
        if (await target.exists()) {
          if (await backup.exists()) {
            await deleteDirectoryIsolated(backup.path);
          }
          await AppStorage.retryFileSystem(() => target.rename(backup.path));
          usedBackup = backupPath;
        }
        try {
          await AppStorage.retryFileSystem(
            () => swap.extract.rename(target.path),
          );
        } catch (error) {
          if (usedBackup != null && await backup.exists()) {
            try {
              await backup.rename(target.path);
            } catch (restoreError) {
              debugPrint(
                '[asr] immediate backup restore failed: $restoreError',
              );
            }
          }
          rethrow;
        }
        applied.add(
          _AppliedSwap(targetPath: target.path, backupPath: usedBackup),
        );
        _ensureGeneration(generation);
      }

      final installedJson = jsonEncode({
        'schema': 1,
        'runtime': {
          'id': runtime.id,
          'version': runtime.version,
          'entry': runtime.entry,
          'files': runtimeStaged.fileSizes,
          'archive': {
            'size': runtime.archive.size,
            'sha256': runtime.archive.sha256,
          },
        },
        'models': {
          model.pack: {
            'id': model.id,
            'version': model.version,
            'files': modelStaged.fileSizes,
            'archive': {
              'size': model.archive.size,
              'sha256': model.archive.sha256,
            },
          },
        },
        'installedAt': DateTime.now().toUtc().toIso8601String(),
      });
      try {
        await AppStorage.writeFileAtomically(installedFile, installedJson);
      } catch (error) {
        await _rollbackSwaps(applied, installedFile, previousInstalledJson);
        applied.clear();
        rethrow;
      }
      committed = true;
      slot.runtime = runtime;
      slot.model = model;
      for (final swap in applied) {
        final backupPath = swap.backupPath;
        if (backupPath == null) continue;
        try {
          if (await Directory(backupPath).exists()) {
            await deleteDirectoryIsolated(backupPath);
          }
        } catch (error) {
          debugPrint('[asr] old backup cleanup failed: $error');
        }
      }
      var installedBytes = await _sumDirsBytes([
        runtimeTarget.path,
        modelTarget.path,
      ]);
      if (await installedFile.exists()) {
        installedBytes += await installedFile.length();
      }
      slot.installedBytes = installedBytes;
      await _cleanupStaging(dir);
      slot.progress = 1;
      slot.receivedBytes = slot.totalBytes;
      slot.phase = LocalAsrInstallPhase.installed;
      slot.error = null;
      slot.errorCode = null;
      _notify();
    } on _AsrCancelled {
      if (!committed && applied.isNotEmpty && installedFile != null) {
        await _rollbackSwaps(applied, installedFile, previousInstalledJson);
        applied.clear();
      }
      if (generation == _generation && !_disposed) {
        slot.phase = slot.installed
            ? LocalAsrInstallPhase.installed
            : LocalAsrInstallPhase.idle;
        slot.progress = 0;
        slot.receivedBytes = 0;
        slot.bytesPerSecond = 0;
        _downloadWatch.stop();
        slot.error = null;
        slot.errorCode = null;
        _notify();
      }
      await _safeRemoveStaging(stagingDir);
    } catch (error) {
      if (!committed && applied.isNotEmpty && installedFile != null) {
        await _rollbackSwaps(applied, installedFile, previousInstalledJson);
        applied.clear();
      }
      if (generation == _generation && !_disposed) {
        slot.bytesPerSecond = 0;
        _downloadWatch.stop();
        if (slot.installed) {
          slot.phase = LocalAsrInstallPhase.installed;
          slot.error = null;
          slot.errorCode = null;
        } else {
          if (error is AsrInstallException) {
            slot.errorCode = error.code;
            slot.error = AsrErrorMessages.forError(error);
          } else {
            slot.errorCode = 'INSTALL_FAILED';
            slot.error = AsrErrorMessages.forError(error);
          }
          slot.phase = LocalAsrInstallPhase.error;
        }
        _notify();
      }
      debugPrint('[asr] install failed (${profile.wireId}): $error');
      await _safeRemoveStaging(stagingDir);
    } finally {
      if (generation == _generation) {
        _cancelToken = null;
      }
    }
  }

  void _onBytes(
    int generation,
    _MutableProfileSlot slot,
    int completedBytes,
    int received,
  ) {
    if (generation != _generation || _disposed) return;
    slot.receivedBytes = completedBytes + received;
    slot.progress = slot.totalBytes <= 0
        ? 0
        : (slot.receivedBytes / slot.totalBytes).clamp(0.0, 1.0);
    final elapsedUs = _downloadWatch.elapsedMicroseconds;
    if (elapsedUs > 0) {
      slot.bytesPerSecond = (slot.receivedBytes * 1000000 / elapsedUs).round();
    }
    _notify();
  }

  Future<void> _safeRemoveStaging(Directory? stagingDir) async {
    if (stagingDir == null) return;
    try {
      if (await stagingDir.exists()) {
        await deleteDirectoryIsolated(stagingDir.path);
      }
      final parent = stagingDir.parent;
      if (await parent.exists() && await parent.list().isEmpty) {
        await parent.delete();
      }
    } catch (error) {
      debugPrint('[asr] staging cleanup failed: $error');
    }
  }

  Future<void> _rollbackSwaps(
    List<_AppliedSwap> applied,
    File installedFile,
    String? previousInstalledJson,
  ) async {
    for (final swap in applied.reversed) {
      try {
        final target = Directory(swap.targetPath);
        if (await target.exists()) {
          await deleteDirectoryIsolated(target.path);
        }
        final backupPath = swap.backupPath;
        if (backupPath != null) {
          final backup = Directory(backupPath);
          if (await backup.exists()) {
            await backup.rename(swap.targetPath);
          }
        }
      } catch (error) {
        debugPrint('[asr] rollback swap failed for ${swap.targetPath}: $error');
      }
    }
    try {
      if (previousInstalledJson != null) {
        await AppStorage.writeFileAtomically(
          installedFile,
          previousInstalledJson,
        );
      } else if (await installedFile.exists()) {
        await installedFile.delete();
      }
    } catch (error) {
      debugPrint('[asr] rollback marker failed: $error');
    }
  }

  Future<_StagedPackage> _stagePackage(
    int generation, {
    required _MutableProfileSlot slot,
    required AsrArchiveSpec archive,
    required String label,
    required List<String> requiredFiles,
    required Directory stagingDir,
    required int completedBytes,
    required void Function(int received) onBytes,
  }) async {
    _ensureGeneration(generation);
    final partFile = File(p.join(stagingDir.path, '$label.zip.part'));
    final extractDir = Directory(p.join(stagingDir.path, 'extract_$label'));
    Object? lastError;
    var downloaded = false;
    for (final url in archive.urls) {
      _ensureGeneration(generation);
      slot.phase = LocalAsrInstallPhase.downloading;
      _notify();
      final cancelToken = CancelToken();
      _cancelToken = cancelToken;
      try {
        if (await partFile.exists()) await partFile.delete();
        await _dio.download(
          url,
          partFile.path,
          cancelToken: cancelToken,
          deleteOnError: true,
          options: Options(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(minutes: 30),
            followRedirects: true,
          ),
          onReceiveProgress: (received, total) {
            if (generation != _generation) return;
            onBytes(received);
          },
        );
        _ensureGeneration(generation);
        final actualSize = await partFile.length();
        if (actualSize != archive.size) {
          lastError = AsrInstallException(
            'DOWNLOAD_SIZE_MISMATCH',
            AsrErrorMessages.packageInvalid,
          );
          debugPrint(
            '[asr] size mismatch from $url: got $actualSize expected ${archive.size}',
          );
          await _deletePart(partFile);
          continue;
        }
        onBytes(archive.size);
        slot.phase = LocalAsrInstallPhase.verifying;
        _notify();
        final digest = await computeFileSha256(partFile.path);
        _ensureGeneration(generation);
        if (digest.toLowerCase() != archive.sha256.toLowerCase()) {
          lastError = AsrInstallException(
            'HASH_MISMATCH',
            AsrErrorMessages.packageInvalid,
          );
          debugPrint(
            '[asr] sha256 mismatch from $url: got $digest expected ${archive.sha256}',
          );
          await _deletePart(partFile);
          continue;
        }
        downloaded = true;
        break;
      } on DioException catch (error) {
        if (cancelToken.isCancelled ||
            error.type == DioExceptionType.cancel ||
            generation != _generation) {
          throw const _AsrCancelled();
        }
        lastError = error;
        debugPrint(
          '[asr] download failed url=$url status=${error.response?.statusCode ?? '-'} type=${error.type}: $error',
        );
        await _deletePart(partFile);
      } catch (error) {
        if (cancelToken.isCancelled || generation != _generation) {
          throw const _AsrCancelled();
        }
        lastError = error;
        debugPrint('[asr] package source failed url=$url: $error');
        await _deletePart(partFile);
      } finally {
        if (identical(_cancelToken, cancelToken)) _cancelToken = null;
      }
    }
    if (!downloaded) {
      if (lastError is AsrInstallException) {
        final failure = lastError;
        throw AsrInstallException(
          failure.code,
          AsrErrorMessages.forError(failure),
        );
      }
      throw AsrInstallException(
        'DOWNLOAD_FAILED',
        AsrErrorMessages.forError(lastError),
      );
    }
    _ensureGeneration(generation);
    slot.phase = LocalAsrInstallPhase.extracting;
    _notify();
    try {
      await extractAsrZipSafely(partFile.path, extractDir.path);
    } on FormatException catch (error) {
      debugPrint('[asr] unsafe extract archive for $label: $error');
      throw AsrInstallException(
        'EXTRACT_UNSAFE',
        AsrErrorMessages.packageInvalid,
      );
    } catch (error) {
      debugPrint('[asr] extract archive failed for $label: $error');
      throw AsrInstallException(
        'EXTRACT_FAILED',
        AsrErrorMessages.packageInvalid,
      );
    }
    _ensureGeneration(generation);
    final sizes = <String, int>{};
    for (final name in requiredFiles) {
      final file = File(p.join(extractDir.path, name));
      if (!await file.exists() || await file.length() <= 0) {
        debugPrint('[asr] extracted package missing required file: $name');
        throw AsrInstallException(
          'MISSING_FILES',
          AsrErrorMessages.packageInvalid,
        );
      }
      sizes[name] = await file.length();
    }
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (error) {
      debugPrint('[asr] part cleanup failed (staging cleanup later): $error');
    }
    return _StagedPackage(extractDir: extractDir, fileSizes: sizes);
  }

  Future<void> _deletePart(File partFile) async {
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (error) {
      debugPrint('[asr] part file cleanup failed: $error');
    }
  }

  void cancelInstall({AsrProfileId? profile}) {
    final target = profile ?? _activeInstallProfile ?? AsrProfileId.zipformerZhEnCpu;
    final slot = _slots[target]!;
    if (!slot.busy) return;
    _generation++;
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) token.cancel('用户取消下载');
    slot.phase = slot.installed
        ? LocalAsrInstallPhase.installed
        : LocalAsrInstallPhase.idle;
    slot.progress = 0;
    slot.receivedBytes = 0;
    slot.bytesPerSecond = 0;
    _downloadWatch.stop();
    slot.error = null;
    slot.errorCode = null;
    // Keep _activeInstallProfile set until _runInstall's finally block completes
    // rollback and staging cleanup so two profiles never race on _generation.
    _notify();
  }

  Future<void> _deleteIfEmpty(Directory dir) async {
    try {
      if (await dir.exists() && await dir.list(followLinks: false).isEmpty) {
        await dir.delete();
      }
    } catch (error) {
      debugPrint('[asr] empty directory cleanup failed for ${dir.path}: $error');
    }
  }

  /// Uninstalls only the requested [profile], leaving sibling profiles intact.
  /// Removes the root `plugins/asr` directory only when no profiles remain and
  /// no other download is active.
  Future<int> uninstall({
    AsrProfileId profile = AsrProfileId.zipformerZhEnCpu,
  }) async {
    final slot = _slots[profile]!;
    if (slot.busy) cancelInstall(profile: profile);
    if (_activeInstallProfile == profile) {
      final previous = _activeInstall;
      if (previous != null) await previous;
    }
    final dir = await _resolvePluginDir();
    final pathsToDelete = <String>{};
    final runtime = slot.runtime;
    final model = slot.model;
    if (runtime != null) {
      pathsToDelete.add(p.join(dir.path, 'runtime', runtime.id));
    }
    if (model != null) {
      pathsToDelete.add(p.join(dir.path, 'models', model.pack, model.id));
    }
    for (final residual in await _residualDirsFor(dir, profile)) {
      pathsToDelete.add(residual.path);
    }
    final markerFile = File(p.join(dir.path, profile.markerFile));
    var freed = 0;
    try {
      for (final targetPath in pathsToDelete) {
        final targetDir = Directory(targetPath);
        if (await targetDir.exists()) {
          freed += await computeDirectoryBytes(targetPath);
          await deleteDirectoryIsolated(targetPath);
        }
      }
      if (await markerFile.exists()) {
        freed += await markerFile.length();
        await markerFile.delete();
      }
      final packDir = Directory(p.join(dir.path, 'models', _expectedPackFor(profile)));
      await _deleteIfEmpty(packDir);
      await _deleteIfEmpty(Directory(p.join(dir.path, 'models')));
      await _deleteIfEmpty(Directory(p.join(dir.path, 'runtime')));
      if (!anyBusy) {
        await _cleanupStaging(dir);
        await _deleteIfEmpty(dir);
      }
    } catch (error) {
      debugPrint('[asr] uninstall failed (${profile.wireId}): $error');
      rethrow;
    }
    slot.runtime = null;
    slot.model = null;
    slot.installedBytes = 0;
    slot.error = null;
    slot.errorCode = null;
    slot.progress = 0;
    slot.receivedBytes = 0;
    slot.totalBytes = 0;
    slot.bytesPerSecond = 0;
    slot.phase = LocalAsrInstallPhase.idle;
    if (!anyInstalled) {
      _manifest = null;
    }
    _notify();
    return freed;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _pluginDirFuture = null;
    _downloadWatch.stop();
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) token.cancel('dispose');
    super.dispose();
  }
}
