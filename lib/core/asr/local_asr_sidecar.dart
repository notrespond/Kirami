import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'asr_protocol.dart';
import 'windows_job_object.dart';

enum LocalAsrSidecarState { idle, starting, running, stopping, stopped, failed }

abstract interface class AsrChildProcess {
  int get id;
  Stream<String> get stdoutLines;
  Future<int> get exitCode;
  Future<void> sendLine(String line);
  Future<void> closeStdin();
  void kill();
}

class _IoAsrProcess implements AsrChildProcess {
  _IoAsrProcess(this._process)
    : stdoutLines = _process.stdout
          .transform(const Utf8Decoder())
          .transform(const LineSplitter());

  final Process _process;
  Future<void> _writeTail = Future<void>.value();

  @override
  final Stream<String> stdoutLines;

  @override
  int get id => _process.pid;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Future<void> sendLine(String line) {
    // Serialize writes so concurrent playback/seek/set_language calls never
    // collide on Dart's IOSink.flush() and silently drop a seek command.
    final completer = Completer<void>();
    final encoded = utf8.encode('$line\n');
    _writeTail = _writeTail.then((_) async {
      try {
        _process.stdin.add(encoded);
        await _process.stdin.flush();
        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  @override
  Future<void> closeStdin() async {
    try {
      await _writeTail;
    } catch (_) {}
    await _process.stdin.close();
  }

  @override
  void kill() {
    _process.kill(ProcessSignal.sigkill);
  }
}

typedef AsrProcessStarter =
    Future<AsrChildProcess> Function(String executablePath, int parentPid);
typedef AsrJobAttacher = AsrJobHandle? Function(int pid);
typedef AsrSidecarEventCallback =
    void Function(int generation, AsrEvent event);
typedef AsrSidecarFailureCallback =
    void Function(int generation, String code, String message);

class LocalAsrSidecar extends ChangeNotifier {
  LocalAsrSidecar({
    AsrProcessStarter? processStarter,
    AsrJobAttacher? jobAttacher,
    this.log,
  }) : _processStarter = processStarter ?? _defaultProcessStarter,
       _jobAttacher = jobAttacher ?? WindowsJobObject.attach;

  final AsrProcessStarter _processStarter;
  final AsrJobAttacher _jobAttacher;
  final void Function(String message)? log;

  LocalAsrSidecarState _state = LocalAsrSidecarState.idle;
  int _generation = 0;
  AsrChildProcess? _process;
  AsrJobHandle? _job;
  StreamSubscription<String>? _stdoutSubscription;
  bool _startSent = false;
  bool _disposed = false;
  String? _lastError;
  Future<void> _shutdownQueue = Future<void>.value();

  AsrSidecarEventCallback? onEvent;
  AsrSidecarFailureCallback? onFailure;

  LocalAsrSidecarState get state => _state;
  int get generation => _generation;
  int? get processId => _process?.id;
  String? get lastError => _lastError;

  bool get isActive =>
      _state == LocalAsrSidecarState.starting ||
      _state == LocalAsrSidecarState.running;

  static Future<AsrChildProcess> _defaultProcessStarter(
    String executablePath,
    int parentPid,
  ) async {
    final process = await Process.start(
      executablePath,
      [if (parentPid > 0) '--parent-pid=$parentPid'],
      runInShell: false,
      mode: ProcessStartMode.normal,
    );
    // Keep stderr drained so a chatty sidecar can never block on a full pipe.
    process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.isNotEmpty) debugPrint('[asr-sidecar] $line');
          },
          onError: (Object error) {
            debugPrint('[asr-sidecar] stderr stream error: $error');
          },
        );
    return _IoAsrProcess(process);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _logMessage(String message) {
    final sink = log;
    if (sink != null) {
      sink(message);
    } else {
      debugPrint('[asr] $message');
    }
  }

  Future<void> _enqueueShutdown(Future<void> Function() action) {
    final previous = _shutdownQueue;
    final next = () async {
      try {
        await previous;
      } catch (error) {
        debugPrint('[asr] previous shutdown failed: $error');
      }
      try {
        await action();
      } catch (error) {
        debugPrint('[asr] shutdown action failed: $error');
      }
    }();
    _shutdownQueue = next;
    return next;
  }

  Future<int> start({
    required String executablePath,
    required String modelDir,
    required int targetPid,
    required int threads,
    required int epoch,
    double rule1 = kAsrEndpointRule1,
    double rule2 = kAsrEndpointRule2,
    double rule3 = kAsrEndpointRule3,
    String? language,
    bool? preferGpu,
    bool? stripPunctuation,
    int? windowIntervalMs,
    String? mode,
    String? mediaUrl,
    String? backupUrl,
    String? libmpvPath,
    String? userAgent,
    String? referer,
    String? cookie,
    List<String>? headers,
    int? startMs,
    int? lookaheadMs,
    int parentPid = 0,
  }) async {
    final previousProcess = _process;
    final previousJob = _job;
    final previousSubscription = _stdoutSubscription;
    _process = null;
    _job = null;
    _stdoutSubscription = null;
    _startSent = false;
    final generation = ++_generation;
    _state = LocalAsrSidecarState.starting;
    _lastError = null;
    _notify();

    // Serialize lifecycle: never spawn a new sidecar before any previous one
    // has fully exited (keeps peak memory single-process).
    await _enqueueShutdown(() async {
      if (previousSubscription != null) {
        unawaited(
          previousSubscription.cancel().catchError((Object error) {
            debugPrint('[asr] previous stdout cancel failed: $error');
          }),
        );
      }
      await _shutdownProcess(previousProcess, previousJob);
    });
    if (generation != _generation || _disposed) return generation;

    final effectiveParentPid = parentPid > 0 ? parentPid : pid;
    AsrChildProcess? process;
    try {
      process = await _processStarter(executablePath, effectiveParentPid);
    } catch (error) {
      if (generation == _generation) {
        _fail(generation, 'SIDECAR_START_FAILED', '无法启动离线字幕进程：$error');
      }
      return generation;
    }
    if (generation != _generation || _disposed) {
      // Cancelled/stopped while Process.start was still pending: kill late child.
      process.kill();
      try {
        await process.exitCode.timeout(const Duration(milliseconds: 500));
      } on TimeoutException {
        debugPrint('[asr] late sidecar pid=${process.id} did not exit immediately');
      } catch (error) {
        debugPrint('[asr] late sidecar exit observed with error: $error');
      }
      return generation;
    }

    _process = process;
    try {
      _job = _jobAttacher(process.id);
    } catch (error) {
      _logMessage('Job Object attach threw; continuing with parent watch: $error');
      _job = null;
    }
    _stdoutSubscription = process.stdoutLines.listen(
      (line) => _onStdoutLine(generation, line),
      onError: (Object error, StackTrace _) {
        if (generation == _generation) {
          _fail(generation, 'SIDECAR_STREAM_ERROR', '离线字幕输出流异常：$error');
        }
      },
    );
    unawaited(_watchExit(generation, process));
    try {
      await process.sendLine(
        encodeAsrStart(
          epoch: epoch,
          pid: targetPid,
          modelDir: modelDir,
          threads: threads,
          rule1: rule1,
          rule2: rule2,
          rule3: rule3,
          language: language,
          preferGpu: preferGpu,
          stripPunctuation: stripPunctuation,
          windowIntervalMs: windowIntervalMs,
          mode: mode,
          mediaUrl: mediaUrl,
          backupUrl: backupUrl,
          libmpvPath: libmpvPath,
          userAgent: userAgent,
          referer: referer,
          cookie: cookie,
          headers: headers,
          startMs: startMs,
          lookaheadMs: lookaheadMs,
        ),
      );
      if (generation == _generation) _startSent = true;
    } catch (error) {
      if (generation == _generation) {
        _fail(generation, 'SIDECAR_WRITE_FAILED', '无法向离线字幕进程发送启动指令：$error');
      }
    }
    return generation;
  }

  Future<void> _watchExit(int generation, AsrChildProcess process) async {
    int code;
    try {
      code = await process.exitCode;
    } catch (error) {
      if (generation == _generation) {
        _fail(generation, 'SIDECAR_EXITED', '离线字幕进程状态异常：$error');
      }
      return;
    }
    if (generation != _generation) return;
    if (_state == LocalAsrSidecarState.stopping ||
        _state == LocalAsrSidecarState.stopped ||
        _state == LocalAsrSidecarState.failed) {
      return;
    }
    _fail(generation, 'SIDECAR_EXITED', '离线字幕进程意外退出（退出码 $code）');
  }

  void _onStdoutLine(int generation, String line) {
    if (generation != _generation) return;
    final event = parseAsrEventLine(line);
    if (event == null) {
      if (line.trim().isNotEmpty) {
        _logMessage('Ignored malformed sidecar stdout line: $line');
      }
      return;
    }
    if (event is AsrReadyEvent && _state == LocalAsrSidecarState.starting) {
      _state = LocalAsrSidecarState.running;
      _notify();
    }
    onEvent?.call(generation, event);
    if (generation != _generation) return;
    if (event is AsrErrorEvent && event.fatal) {
      _fail(
        generation,
        event.code,
        event.message.isEmpty ? event.code : event.message,
      );
    }
  }

  void _fail(int generation, String code, String message) {
    if (generation != _generation) return;
    _generation++;
    _state = LocalAsrSidecarState.failed;
    _lastError = message;
    final process = _process;
    final job = _job;
    final sub = _stdoutSubscription;
    _process = null;
    _job = null;
    _stdoutSubscription = null;
    _startSent = false;
    if (sub != null) {
      unawaited(
        sub.cancel().catchError((Object error) {
          debugPrint('[asr] stdout cancel failed: $error');
        }),
      );
    }
    if (process != null || job != null) {
      unawaited(_enqueueShutdown(() => _shutdownProcess(process, job)));
    }
    onFailure?.call(generation, code, message);
    _notify();
  }

  Future<void> reset(int epoch) async {
    final process = _process;
    if (process == null || !_startSent) return;
    if (_state != LocalAsrSidecarState.starting &&
        _state != LocalAsrSidecarState.running) {
      return;
    }
    try {
      await process.sendLine(encodeAsrReset(epoch));
    } catch (error) {
      _logMessage('Failed to send asr reset: $error');
    }
  }

  Future<void> sendPlayback({
    required int epoch,
    required int positionMs,
    required bool paused,
    int? lookaheadMs,
  }) async {
    final process = _process;
    if (process == null || !_startSent) return;
    if (_state != LocalAsrSidecarState.running) return;
    try {
      await process.sendLine(
        encodeAsrPlayback(
          epoch: epoch,
          positionMs: positionMs,
          paused: paused,
          lookaheadMs: lookaheadMs,
        ),
      );
    } catch (error) {
      _logMessage('Failed to send asr playback: $error');
    }
  }

  Future<bool> sendSeek({
    required int epoch,
    required int positionMs,
  }) async {
    final process = _process;
    if (process == null || !_startSent) return false;
    if (_state != LocalAsrSidecarState.starting &&
        _state != LocalAsrSidecarState.running) {
      return false;
    }
    try {
      await process.sendLine(encodeAsrSeek(epoch: epoch, positionMs: positionMs));
      return true;
    } catch (error) {
      _logMessage('Failed to send asr seek: $error');
      return false;
    }
  }

  /// Updates SenseVoice's query language token in place without restarting the
  /// process or reloading Vulkan weights. Returns `true` if sent.
  Future<bool> setLanguage(String language, {int? epoch}) async {
    final process = _process;
    if (process == null || !_startSent) return false;
    if (_state != LocalAsrSidecarState.starting &&
        _state != LocalAsrSidecarState.running) {
      return false;
    }
    try {
      await process.sendLine(encodeAsrSetLanguage(language, epoch: epoch));
      return true;
    } catch (error) {
      _logMessage('Failed to send asr set_language: $error');
      return false;
    }
  }

  Future<void> stop() async {
    final process = _process;
    final job = _job;
    final sub = _stdoutSubscription;
    _process = null;
    _job = null;
    _stdoutSubscription = null;
    _generation++;
    final stopGeneration = _generation;
    _startSent = false;
    if (process != null || _state == LocalAsrSidecarState.starting) {
      _state = process != null
          ? LocalAsrSidecarState.stopping
          : LocalAsrSidecarState.stopped;
      _notify();
    }
    await _enqueueShutdown(() async {
      if (sub != null) {
        unawaited(
          sub.cancel().catchError((Object error) {
            debugPrint('[asr] stdout cancel failed during stop: $error');
          }),
        );
      }
      await _shutdownProcess(process, job);
    });
    if (!_disposed &&
        stopGeneration == _generation &&
        _state != LocalAsrSidecarState.idle &&
        _state != LocalAsrSidecarState.stopped &&
        _state != LocalAsrSidecarState.failed) {
      _state = LocalAsrSidecarState.stopped;
      _notify();
    }
  }

  Future<void> _shutdownProcess(
    AsrChildProcess? process,
    AsrJobHandle? job,
  ) async {
    if (process == null) {
      job?.close();
      return;
    }
    try {
      await process.sendLine(encodeAsrStop());
    } catch (error) {
      debugPrint('[asr] stop write failed (child may have exited): $error');
    }
    try {
      await process.closeStdin();
    } catch (error) {
      debugPrint('[asr] stdin close failed: $error');
    }
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      process.kill();
      try {
        await process.exitCode.timeout(const Duration(milliseconds: 500));
      } on TimeoutException {
        debugPrint(
          '[asr] sidecar pid=${process.id} still running after kill; closing job',
        );
      } catch (error) {
        debugPrint('[asr] sidecar exit after kill observed with error: $error');
      }
    } catch (error) {
      debugPrint('[asr] sidecar wait exit failed: $error');
    }
    job?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    final process = _process;
    final job = _job;
    final sub = _stdoutSubscription;
    _process = null;
    _job = null;
    _stdoutSubscription = null;
    _generation++;
    _startSent = false;
    if (sub != null) {
      unawaited(
        sub.cancel().catchError((Object error) {
          debugPrint('[asr] stdout cancel failed on dispose: $error');
        }),
      );
    }
    job?.close();
    process?.kill();
    super.dispose();
  }
}
