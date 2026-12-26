import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_plugin_manager.dart';
import 'package:bilipure/core/asr/local_asr_sidecar.dart';
import 'package:bilipure/core/asr/windows_job_object.dart';

Future<void> flushAsrMicrotasks([int turns = 12]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Uint8List createZipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  final fixedTime = DateTime.utc(2020, 1, 1).millisecondsSinceEpoch ~/ 1000;
  for (final entry in entries.entries) {
    final bytes = entry.value;
    final file = ArchiveFile(entry.key, bytes.length, bytes);
    file.lastModTime = fixedTime;
    archive.addFile(file);
  }
  return ZipEncoder().encodeBytes(archive);
}

String manifestJson({
  required String runtimeUrl,
  required String modelUrl,
  List<String>? runtimeUrls,
  List<String>? modelUrls,
  String runtimeId = 'sherpa-onnx-v2.0.4-win-x64-mt-cpu',
  String runtimeVersion = '2.0.4-1',
  String modelId = 'x-asr-480ms-zh-en-int8-2026-06-05',
  String modelVersion = '2026-06-05',
  int runtimeSize = 10,
  String runtimeSha =
      '0000000000000000000000000000000000000000000000000000000000000000',
  int modelSize = 10,
  String modelSha =
      '0000000000000000000000000000000000000000000000000000000000000000',
  Map<String, Object?>? profiles,
}) {
  return jsonEncode({
    'schema': 1,
    'plugin': 'asr',
    'protocol': 1,
    'runtime': {
      'id': runtimeId,
      'version': runtimeVersion,
      'platform': 'windows-x64',
      'entry': 'kirami-asr.exe',
      'archive': {
        'urls': runtimeUrls ?? [runtimeUrl],
        'size': runtimeSize,
        'sha256': runtimeSha,
      },
    },
    'models': {
      'zh_en': {
        'id': modelId,
        'version': modelVersion,
        'languages': ['zh', 'en'],
        'chunkMs': 480,
        'punct': false,
        'archive': {
          'urls': modelUrls ?? [modelUrl],
          'size': modelSize,
          'sha256': modelSha,
        },
      },
    },
    'profiles': ?profiles,
  });
}

class FakeAsrJobHandle implements AsrJobHandle {
  bool closed = false;

  @override
  void close() {
    closed = true;
  }
}

class FakeAsrChildProcess implements AsrChildProcess {
  FakeAsrChildProcess({
    required this.id,
    this.autoExitOnStop = true,
  });

  @override
  final int id;
  final bool autoExitOnStop;
  final StreamController<String> _stdout = StreamController<String>.broadcast();
  final Completer<int> _exit = Completer<int>();
  final List<String> sentLines = [];
  int closeStdinCalls = 0;
  bool killed = false;
  bool stdinClosed = false;

  @override
  Stream<String> get stdoutLines => _stdout.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Future<void> sendLine(String line) async {
    if (stdinClosed) throw StateError('stdin closed');
    sentLines.add(line);
    Map<String, dynamic>? decoded;
    try {
      final value = jsonDecode(line);
      if (value is Map<String, dynamic>) decoded = value;
    } on FormatException catch (error) {
      // Tests only send valid JSON commands; keep the diagnostic visible.
      assert(() {
        // ignore: avoid_print
        print('FakeAsrChildProcess received non-JSON line: $line ($error)');
        return true;
      }());
    }
    if (autoExitOnStop && decoded?['type'] == 'stop') {
      scheduleMicrotask(() => finish(0));
    }
  }

  @override
  Future<void> closeStdin() async {
    closeStdinCalls++;
    stdinClosed = true;
    if (autoExitOnStop) scheduleMicrotask(() => finish(0));
  }

  @override
  void kill() {
    killed = true;
    finish(-1);
  }

  void emitJson(Map<String, Object?> payload) {
    if (_stdout.isClosed) return;
    _stdout.add(jsonEncode(payload));
  }

  void emitLine(String line) {
    if (_stdout.isClosed) return;
    _stdout.add(line);
  }

  void emitReady({
    int epoch = 1,
    int threads = 2,
    String? backend,
    String? deviceName,
    String? mode,
    List<String>? capabilities,
  }) {
    emitJson({
      'type': 'ready',
      'protocol': 1,
      'epoch': epoch,
      'sampleRate': 16000,
      'model': backend != null
          ? 'sensevoice-small-q8'
          : 'x-asr-480ms-zh-en-int8-2026-06-05',
      'threads': threads,
      'backend': ?backend,
      'deviceName': ?deviceName,
      'mode': ?mode,
      'capabilities': ?capabilities,
    });
  }

  void emitCue({
    required int epoch,
    required int seq,
    required int startMs,
    required int endMs,
    required String text,
    int sentenceId = 1,
    String lang = '',
  }) {
    emitJson({
      'type': 'cue',
      'epoch': epoch,
      'seq': seq,
      'sentenceId': sentenceId,
      'startMs': startMs,
      'endMs': endMs,
      'text': text,
      if (lang.isNotEmpty) 'lang': lang,
    });
  }

  void emitHorizon({
    required int epoch,
    required int decodedMs,
    required int inferredMs,
    bool eof = false,
  }) {
    emitJson({
      'type': 'horizon',
      'epoch': epoch,
      'decodedMs': decodedMs,
      'inferredMs': inferredMs,
      'eof': eof,
    });
  }

  void emitPartial({
    required int epoch,
    required int seq,
    required String text,
    int sentenceId = 1,
  }) {
    emitJson({
      'type': 'partial',
      'epoch': epoch,
      'seq': seq,
      'sentenceId': sentenceId,
      'text': text,
    });
  }

  void emitFinal({
    required int epoch,
    required int seq,
    required String text,
    int sentenceId = 1,
  }) {
    emitJson({
      'type': 'final',
      'epoch': epoch,
      'seq': seq,
      'sentenceId': sentenceId,
      'text': text,
    });
  }

  void emitError({
    required String code,
    String message = 'boom',
    int epoch = 1,
    bool fatal = true,
  }) {
    emitJson({
      'type': 'error',
      'epoch': epoch,
      'code': code,
      'message': message,
      'fatal': fatal,
    });
  }

  void finish([int code = 0]) {
    if (!_exit.isCompleted) _exit.complete(code);
    if (!_stdout.isClosed) {
      unawaited(_stdout.close());
    }
  }

  Future<void> dispose() async {
    finish(0);
    if (!_stdout.isClosed) await _stdout.close();
  }
}

class FakePluginManager extends LocalAsrPluginManager {
  FakePluginManager({
    this.installedValue = false,
    this.gpuInstalledValue = false,
  }) : phaseValue = installedValue
           ? LocalAsrInstallPhase.installed
           : LocalAsrInstallPhase.idle,
       gpuPhaseValue = gpuInstalledValue
           ? LocalAsrInstallPhase.installed
           : LocalAsrInstallPhase.idle,
       super(pluginDirProvider: () async => Directory.systemTemp);

  bool installedValue;
  String? runtimeExe = r'C:\fake-asr\kirami-asr.exe';
  String? modelDirectory = r'C:\fake-asr\model';
  int installCalls = 0;
  int cancelCalls = 0;
  int uninstallCalls = 0;
  int uninstallFreed = 0;
  String? installError;
  String? errorCodeValue;
  double progressValue = 0;
  int bytesPerSecondValue = 0;
  bool busyValue = false;
  bool brokenValue = false;
  bool hydratingValue = false;
  int bytesValue = 123456789;
  LocalAsrInstallPhase phaseValue;

  bool gpuInstalledValue;
  String? gpuRuntimeExe = r'C:\fake-asr\kirami-asr-sensevoice.exe';
  String? gpuModelDirectory = r'C:\fake-asr\model-multi';
  int gpuInstallCalls = 0;
  int gpuCancelCalls = 0;
  int gpuUninstallCalls = 0;
  int gpuUninstallFreed = 0;
  String? gpuInstallError;
  String? gpuErrorCodeValue;
  double gpuProgressValue = 0;
  int gpuBytesPerSecondValue = 0;
  bool gpuBusyValue = false;
  bool gpuBrokenValue = false;
  bool gpuHydratingValue = false;
  int gpuBytesValue = 309899562;
  LocalAsrInstallPhase gpuPhaseValue;

  AsrProfileId? activeDownloadProfileValue;

  static const _placeholderArchive = AsrArchiveSpec(
    urls: ['https://invalid.local/placeholder.zip'],
    size: 1,
    sha256: '0000000000000000000000000000000000000000000000000000000000000000',
  );

  @override
  AsrProfileState stateOf(AsrProfileId profile) {
    if (profile == AsrProfileId.sensevoiceMultiVulkan) {
      final effectivePhase = gpuHydratingValue
          ? LocalAsrInstallPhase.hydrating
          : gpuBrokenValue
          ? LocalAsrInstallPhase.corrupted
          : gpuBusyValue
          ? LocalAsrInstallPhase.downloading
          : gpuPhaseValue;
      return AsrProfileState(
        profile: profile,
        phase: effectivePhase,
        progress: gpuProgressValue,
        receivedBytes: (gpuProgressValue * 261743760).round(),
        totalBytes: gpuBusyValue ? 261743760 : 0,
        bytesPerSecond: gpuBytesPerSecondValue,
        installedBytes: gpuBytesValue,
        error: gpuInstallError ??
            (gpuBrokenValue ? '插件文件不完整，请重新下载' : null),
        errorCode: gpuErrorCodeValue ?? (gpuBrokenValue ? 'INSTALL_BROKEN' : null),
        runtime: gpuInstalledValue
            ? const AsrRuntimeSpec(
                id: AsrDistribution.sensevoiceRuntimeId,
                version: AsrDistribution.sensevoiceRuntimeVersion,
                entry: 'kirami-asr-sensevoice.exe',
                archive: _placeholderArchive,
              )
            : null,
        model: gpuInstalledValue
            ? const AsrModelSpec(
                pack: AsrDistribution.sensevoiceModelPack,
                id: AsrDistribution.sensevoiceModelId,
                version: AsrDistribution.sensevoiceModelVersion,
                languages: ['auto', 'zh', 'en', 'ja', 'ko', 'yue'],
                chunkMs: 500,
                hasPunctuation: true,
                archive: _placeholderArchive,
              )
            : null,
      );
    }
    final effectivePhase = hydratingValue
        ? LocalAsrInstallPhase.hydrating
        : brokenValue
        ? LocalAsrInstallPhase.corrupted
        : busyValue
        ? LocalAsrInstallPhase.downloading
        : phaseValue;
    return AsrProfileState(
      profile: profile,
      phase: effectivePhase,
      progress: progressValue,
      receivedBytes: (progressValue * 138297054).round(),
      totalBytes: busyValue ? 138297054 : 0,
      bytesPerSecond: bytesPerSecondValue,
      installedBytes: bytesValue,
      error: installError ?? (brokenValue ? '插件文件不完整，请重新下载' : null),
      errorCode: errorCodeValue ?? (brokenValue ? 'INSTALL_BROKEN' : null),
      runtime: installedValue
          ? const AsrRuntimeSpec(
              id: AsrDistribution.runtimeId,
              version: AsrDistribution.runtimeVersion,
              entry: 'kirami-asr.exe',
              archive: _placeholderArchive,
            )
          : null,
      model: installedValue
          ? const AsrModelSpec(
              pack: AsrDistribution.modelPack,
              id: AsrDistribution.modelId,
              version: AsrDistribution.modelVersion,
              languages: ['zh', 'en'],
              chunkMs: 480,
              hasPunctuation: false,
              archive: _placeholderArchive,
            )
          : null,
    );
  }

  @override
  AsrProfileId? get activeDownloadProfile {
    if (activeDownloadProfileValue != null) return activeDownloadProfileValue;
    if (busyValue) return AsrProfileId.zipformerZhEnCpu;
    if (gpuBusyValue) return AsrProfileId.sensevoiceMultiVulkan;
    return null;
  }

  @override
  bool get anyBusy => busyValue || gpuBusyValue || activeDownloadProfileValue != null;

  @override
  bool get anyInstalled => installedValue || gpuInstalledValue;

  @override
  bool get installed => installedValue;

  @override
  bool get hydrating => hydratingValue || gpuHydratingValue;

  @override
  String? runtimeExePathFor(AsrProfileId profile) =>
      profile == AsrProfileId.sensevoiceMultiVulkan
      ? (gpuInstalledValue ? gpuRuntimeExe : null)
      : (installedValue ? runtimeExe : null);

  @override
  String? modelDirFor(AsrProfileId profile) =>
      profile == AsrProfileId.sensevoiceMultiVulkan
      ? (gpuInstalledValue ? gpuModelDirectory : null)
      : (installedValue ? modelDirectory : null);

  @override
  String? get runtimeExePath => installedValue ? runtimeExe : null;

  @override
  String? get modelDir => installedValue ? modelDirectory : null;

  @override
  double get progress => progressValue;

  @override
  int get bytesPerSecond => bytesPerSecondValue;

  @override
  bool get busy => busyValue;

  @override
  bool get broken => brokenValue;

  @override
  bool get corrupted => brokenValue;

  @override
  bool get hasFilesOnDisk => bytesValue > 0;

  @override
  int get installedBytes => bytesValue;

  @override
  LocalAsrInstallPhase get phase => phaseValue;

  @override
  String? get error => installError;

  @override
  bool get hasError => installError != null || brokenValue;

  @override
  String? get errorCode =>
      errorCodeValue ?? (brokenValue ? 'INSTALL_BROKEN' : null);

  @override
  int estimatedDownloadBytesFor(AsrProfileId profile) =>
      profile == AsrProfileId.sensevoiceMultiVulkan
      ? AsrDistribution.sensevoiceEstimatedDownloadBytes
      : AsrDistribution.estimatedDownloadBytes;

  @override
  int get estimatedDownloadBytes => AsrDistribution.estimatedDownloadBytes;

  @override
  Future<void> initialize() => Future<void>.value();

  @override
  Future<void> ensureReady() => Future<void>.value();

  @override
  Future<void> refreshLocalState() => Future<void>.value();

  void update(void Function() mutate) {
    mutate();
    notifyListeners();
  }

  @override
  Future<void> startInstall({
    AsrProfileId profile = AsrProfileId.zipformerZhEnCpu,
  }) async {
    if (activeDownloadProfile != null && activeDownloadProfile != profile) {
      return;
    }
    if (profile == AsrProfileId.sensevoiceMultiVulkan) {
      gpuInstallCalls++;
      gpuBusyValue = true;
      gpuPhaseValue = LocalAsrInstallPhase.downloading;
      gpuProgressValue = 0.4;
      gpuBytesPerSecondValue = 2 * 1024 * 1024;
      activeDownloadProfileValue = profile;
      notifyListeners();
      return;
    }
    installCalls++;
    busyValue = true;
    phaseValue = LocalAsrInstallPhase.downloading;
    progressValue = 0.25;
    bytesPerSecondValue = 2 * 1024 * 1024;
    activeDownloadProfileValue = profile;
    notifyListeners();
  }

  @override
  void cancelInstall({AsrProfileId? profile}) {
    final target = profile ?? activeDownloadProfile ?? AsrProfileId.zipformerZhEnCpu;
    if (target == AsrProfileId.sensevoiceMultiVulkan) {
      gpuCancelCalls++;
      gpuBusyValue = false;
      gpuPhaseValue = LocalAsrInstallPhase.idle;
      gpuProgressValue = 0;
      gpuBytesPerSecondValue = 0;
      if (activeDownloadProfileValue == target) activeDownloadProfileValue = null;
      notifyListeners();
      return;
    }
    cancelCalls++;
    busyValue = false;
    phaseValue = LocalAsrInstallPhase.idle;
    progressValue = 0;
    bytesPerSecondValue = 0;
    if (activeDownloadProfileValue == target) activeDownloadProfileValue = null;
    notifyListeners();
  }

  @override
  Future<int> uninstall({
    AsrProfileId profile = AsrProfileId.zipformerZhEnCpu,
  }) async {
    if (profile == AsrProfileId.sensevoiceMultiVulkan) {
      gpuUninstallCalls++;
      gpuInstalledValue = false;
      gpuBytesValue = 0;
      gpuPhaseValue = LocalAsrInstallPhase.idle;
      notifyListeners();
      return gpuUninstallFreed;
    }
    uninstallCalls++;
    installedValue = false;
    bytesValue = 0;
    phaseValue = LocalAsrInstallPhase.idle;
    notifyListeners();
    return uninstallFreed;
  }
}

class FakeJobAttacher {
  final List<FakeAsrJobHandle> handles = [];
  final List<int> attachedPids = [];
  bool throwOnAttach = false;

  FakeAsrJobHandle? call(int pid) {
    attachedPids.add(pid);
    if (throwOnAttach) throw StateError('attach failed');
    final handle = FakeAsrJobHandle();
    handles.add(handle);
    return handle;
  }
}
