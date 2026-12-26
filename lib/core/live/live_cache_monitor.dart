import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as generated;

import 'live_timeshift.dart';

const int _kCacheStatePropertyReply = 0x4B697261; // 'Kira'
const int _kCacheSpeedPropertyReply = 0x4B697262; // 'Kirb'
const String _kCacheStateProperty = 'demuxer-cache-state';
const String _kCacheSpeedProperty = 'cache-speed';
const String _kWorkerCloseMessage = 'close';

/// Resolves the same libmpv module media_kit loaded in this process.
///
/// media_kit keeps the resolved path private, so mirror its documented lookup
/// order: explicit environment override, then the platform default names.
String resolveLiveLibmpvPath() {
  final env = Platform.environment['LIBMPV_LIBRARY_PATH'];
  if (env != null && env.trim().isNotEmpty) {
    DynamicLibrary.open(env);
    return env;
  }
  final candidates = switch (Platform.operatingSystem) {
    'windows' => const ['libmpv-2.dll', 'mpv-2.dll', 'mpv-1.dll'],
    'linux' => const ['libmpv.so', 'libmpv.so.2', 'libmpv.so.1'],
    'macos' || 'ios' => const ['Mpv.framework/Mpv'],
    'android' => const ['libmpv.so'],
    _ => const <String>[],
  };
  for (final candidate in candidates) {
    try {
      DynamicLibrary.open(candidate);
      return candidate;
    } catch (_) {
      // Try the next platform candidate.
    }
  }
  throw StateError('Cannot find a loadable libmpv library');
}

class LiveCacheStateMonitorException implements Exception {
  const LiveCacheStateMonitorException(this.message);

  final String message;

  @override
  String toString() => 'LiveCacheStateMonitorException: $message';
}

/// Shared native exit flag owned by the main isolate and read by the worker.
abstract interface class LiveCacheExitFlag {
  int get address;
  int get value;
  set value(int value);
  void free();
}

/// Main-thread-only wakeup callback into libmpv.
abstract interface class LiveCacheWakeupApi {
  void wakeup(int clientHandleAddress);
}

/// Worker connection created after the weak client and observer are ready.
abstract interface class LiveCacheWorkerConnection {
  int get clientHandleAddress;
  Stream<LiveDemuxerCacheState> get states;
  Stream<double> get speeds;
  Stream<void> get shutdowns;
  Stream<Object> get errors;

  /// Sends the close command after the main isolate has set the exit flag and
  /// called [LiveCacheWakeupApi.wakeup], then awaits worker acknowledgement and
  /// isolate exit. Only the worker may call `mpv_destroy` on the weak client.
  Future<void> closeWorker();
}

/// Injectable worker launcher used by unit tests.
abstract interface class LiveCacheWorkerLauncher {
  Future<LiveCacheWorkerConnection> launch({
    required String libmpvPath,
    required int parentHandleAddress,
    required int exitFlagAddress,
    required String clientName,
  });
}

/// Main-side lifecycle owner for the live timeshift cache-state observer.
///
/// The monitor never reads `demuxer-cache-state` synchronously on the UI
/// isolate. A dedicated Worker Isolate owns a weak mpv client handle and
/// receives coalesced `MPV_FORMAT_NODE` property events without polling.
class LiveCacheStateMonitor {
  LiveCacheStateMonitor({
    required this.libmpvPath,
    required this.parentHandleAddress,
    this.clientName = 'kirami_live_cache',
    this.workerLauncher,
    this.wakeupApi,
    this.exitFlagFactory,
    this.onRuntimeError,
  });

  final String libmpvPath;
  final int parentHandleAddress;
  final String clientName;
  final LiveCacheWorkerLauncher? workerLauncher;
  final LiveCacheWakeupApi? wakeupApi;
  final LiveCacheExitFlag Function()? exitFlagFactory;
  final void Function(Object error)? onRuntimeError;

  final StreamController<LiveDemuxerCacheState> _states =
      StreamController<LiveDemuxerCacheState>.broadcast();
  final StreamController<double> _speeds = StreamController<double>.broadcast();

  LiveCacheExitFlag? _exitFlag;
  LiveCacheWakeupApi? _wakeupApi;
  LiveCacheWorkerConnection? _connection;
  StreamSubscription<LiveDemuxerCacheState>? _stateSubscription;
  StreamSubscription<double>? _speedSubscription;
  StreamSubscription<void>? _shutdownSubscription;
  StreamSubscription<Object>? _errorSubscription;
  Future<void>? _startFuture;
  Future<void>? _closeFuture;
  bool _workerShutdownSeen = false;

  Stream<LiveDemuxerCacheState> get states => _states.stream;
  Stream<double> get speeds => _speeds.stream;
  bool get workerShutdownSeen => _workerShutdownSeen;

  /// Starts the worker and resolves once the weak client and observer are
  /// installed. Throws [LiveCacheStateMonitorException] on any setup failure so
  /// the caller can degrade timeshift availability without sync FFI fallback.
  Future<void> start() {
    if (_closeFuture != null) {
      return Future<void>.error(
        StateError('LiveCacheStateMonitor is already closed'),
      );
    }
    return _startFuture ??= _start();
  }

  Future<void> _start() async {
    final flag = (exitFlagFactory ?? _NativeLiveCacheExitFlag.new)();
    _exitFlag = flag;
    try {
      final wakeup = wakeupApi ?? _GeneratedMpvWakeupApi(libmpvPath);
      _wakeupApi = wakeup;
      final launcher = workerLauncher ?? const _IsolateLiveCacheWorkerLauncher();
      final connection = await launcher.launch(
        libmpvPath: libmpvPath,
        parentHandleAddress: parentHandleAddress,
        exitFlagAddress: flag.address,
        clientName: clientName,
      );
      _connection = connection;
      _stateSubscription = connection.states.listen(_emitState);
      _speedSubscription = connection.speeds.listen(_emitSpeed);
      _shutdownSubscription = connection.shutdowns.listen((_) {
        _workerShutdownSeen = true;
      });
      _errorSubscription = connection.errors.listen(_emitRuntimeError);
    } catch (error) {
      _releaseExitFlag();
      if (error is LiveCacheStateMonitorException) rethrow;
      throw LiveCacheStateMonitorException(error.toString());
    }
  }

  void _emitState(LiveDemuxerCacheState state) {
    if (_closeFuture != null || _states.isClosed) return;
    _states.add(state);
  }

  void _emitSpeed(double speed) {
    if (_closeFuture != null || _speeds.isClosed) return;
    _speeds.add(speed);
  }

  void _emitRuntimeError(Object error) {
    if (_closeFuture != null) return;
    debugPrint('[live-timeshift] cache monitor runtime error: $error');
    onRuntimeError?.call(error);
  }

  /// Idempotent close protocol:
  /// 1. set the shared native exit flag;
  /// 2. call `mpv_wakeup(client)` exactly once while the worker still owns the
  ///    handle (the worker only destroys it after receiving the close command);
  /// 3. ask the worker to destroy the weak client on its own thread and await
  ///    acknowledgement + isolate exit;
  /// 4. free the shared native flag only after the worker is gone.
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    final pendingStart = _startFuture;
    if (pendingStart != null) {
      try {
        await pendingStart;
      } catch (_) {
        _releaseExitFlag();
        await _finishControllers();
        return;
      }
    }
    final connection = _connection;
    final flag = _exitFlag;
    try {
      if (connection != null && flag != null) {
        flag.value = 1;
        // Skip waking a weak client handle whose worker isolate already died.
        final workerExited =
            connection is _IsolateLiveCacheWorkerConnection &&
            connection.exitedCompleter.isCompleted;
        if (!workerExited) {
          _wakeupApi?.wakeup(connection.clientHandleAddress);
          await connection.closeWorker();
        } else {
          await connection.closeWorker();
        }
      }
    } finally {
      await _stateSubscription?.cancel();
      _stateSubscription = null;
      await _speedSubscription?.cancel();
      _speedSubscription = null;
      await _shutdownSubscription?.cancel();
      _shutdownSubscription = null;
      await _errorSubscription?.cancel();
      _errorSubscription = null;
      _connection = null;
      _releaseExitFlag();
      await _finishControllers();
    }
  }

  Future<void> _finishControllers() async {
    if (!_states.isClosed) {
      await _states.close();
    }
    if (!_speeds.isClosed) {
      await _speeds.close();
    }
  }

  void _releaseExitFlag() {
    final flag = _exitFlag;
    _exitFlag = null;
    flag?.free();
  }
}

class _NativeLiveCacheExitFlag implements LiveCacheExitFlag {
  _NativeLiveCacheExitFlag() : _pointer = calloc<Int32>();

  final Pointer<Int32> _pointer;

  @override
  int get address => _pointer.address;

  @override
  int get value => _pointer.value;

  @override
  set value(int value) => _pointer.value = value;

  @override
  void free() => calloc.free(_pointer);
}

typedef _MpvWakeupNative = Void Function(Pointer<generated.mpv_handle>);
typedef _MpvWakeupDart = void Function(Pointer<generated.mpv_handle>);

class _GeneratedMpvWakeupApi implements LiveCacheWakeupApi {
  _GeneratedMpvWakeupApi(String libmpvPath) {
    final library = DynamicLibrary.open(libmpvPath);
    _wakeup = library.lookupFunction<_MpvWakeupNative, _MpvWakeupDart>(
      'mpv_wakeup',
    );
  }

  late final _MpvWakeupDart _wakeup;

  @override
  void wakeup(int clientHandleAddress) {
    _wakeup(Pointer<generated.mpv_handle>.fromAddress(clientHandleAddress));
  }
}

/// Deep-copies a `demuxer-cache-state` `MPV_FORMAT_NODE` map into a pure Dart
/// snapshot. All native reads complete before this function returns; no pointer
/// from the event is retained.
@visibleForTesting
LiveDemuxerCacheState? parseLiveCacheStateNode(
  Pointer<generated.mpv_node> node,
) {
  if (node == nullptr) return null;
  if (node.ref.format != generated.mpv_format.MPV_FORMAT_NODE_MAP) return null;
  final listPointer = node.ref.u.list;
  if (listPointer == nullptr) return null;
  final list = listPointer.ref;
  final count = list.num;
  if (count < 0) return null;
  if (count > 0 && (list.keys == nullptr || list.values == nullptr)) {
    return null;
  }

  var cacheEnd = 0.0;
  var cacheDuration = 0.0;
  var eof = false;
  var idle = false;
  var bofCached = true;
  final ranges = <LiveSeekableRange>[];

  for (var i = 0; i < count; i++) {
    final keyPointer = (list.keys + i).value;
    if (keyPointer == nullptr) continue;
    final key = keyPointer.cast<Utf8>().toDartString();
    final value = list.values + i;
    switch (key) {
      case 'cache-end':
        cacheEnd = _readNodeNumber(value) ?? 0.0;
      case 'cache-duration':
        cacheDuration = _readNodeNumber(value) ?? 0.0;
      case 'eof':
        eof = _readNodeFlag(value) ?? false;
      case 'idle':
        idle = _readNodeFlag(value) ?? false;
      case 'bof-cached':
        bofCached = _readNodeFlag(value) ?? true;
      case 'seekable-ranges':
        _readSeekableRanges(value, ranges);
    }
  }
  return LiveDemuxerCacheState(
    seekableRanges: List<LiveSeekableRange>.unmodifiable(ranges),
    cacheEnd: cacheEnd,
    cacheDuration: cacheDuration,
    eof: eof,
    idle: idle,
    bofCached: bofCached,
  );
}

/// Reads a property-change event and immediately deep-copies its node payload.
/// Must only be called while `event` is the latest `mpv_wait_event` result.
@visibleForTesting
LiveDemuxerCacheState? parseLiveCacheStateEvent(
  Pointer<generated.mpv_event> event,
) {
  if (event == nullptr) return null;
  if (event.ref.event_id != generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE) {
    return null;
  }
  final data = event.ref.data;
  if (data == nullptr) return null;
  final property = data.cast<generated.mpv_event_property>();
  if (property.ref.format != generated.mpv_format.MPV_FORMAT_NODE) return null;
  final nodePointer = property.ref.data;
  if (nodePointer == nullptr) return null;
  return parseLiveCacheStateNode(nodePointer.cast<generated.mpv_node>());
}

/// Reads a scalar `MPV_FORMAT_DOUBLE` property-change event in place.
@visibleForTesting
double? parseLiveCacheSpeedEvent(Pointer<generated.mpv_event> event) {
  if (event == nullptr) return null;
  if (event.ref.event_id != generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE) {
    return null;
  }
  final data = event.ref.data;
  if (data == nullptr) return null;
  final property = data.cast<generated.mpv_event_property>();
  if (property.ref.format != generated.mpv_format.MPV_FORMAT_DOUBLE) {
    return null;
  }
  final valuePointer = property.ref.data;
  if (valuePointer == nullptr) return null;
  final value = valuePointer.cast<Double>().value;
  if (!value.isFinite || value < 0) return null;
  return value;
}

double? _readNodeNumber(Pointer<generated.mpv_node> node) {
  switch (node.ref.format) {
    case generated.mpv_format.MPV_FORMAT_DOUBLE:
      final value = node.ref.u.double_;
      return value.isFinite ? value : null;
    case generated.mpv_format.MPV_FORMAT_INT64:
      final value = node.ref.u.int64.toDouble();
      return value.isFinite ? value : null;
    default:
      return null;
  }
}

bool? _readNodeFlag(Pointer<generated.mpv_node> node) {
  switch (node.ref.format) {
    case generated.mpv_format.MPV_FORMAT_FLAG:
      return node.ref.u.flag != 0;
    case generated.mpv_format.MPV_FORMAT_INT64:
      return node.ref.u.int64 != 0;
    default:
      return null;
  }
}

Pointer<generated.mpv_node>? _findMapValue(
  Pointer<generated.mpv_node> mapNode,
  String key,
) {
  if (mapNode.ref.format != generated.mpv_format.MPV_FORMAT_NODE_MAP) {
    return null;
  }
  final listPointer = mapNode.ref.u.list;
  if (listPointer == nullptr) return null;
  final list = listPointer.ref;
  final count = list.num;
  if (count <= 0 || list.keys == nullptr || list.values == nullptr) {
    return null;
  }
  for (var i = 0; i < count; i++) {
    final keyPointer = (list.keys + i).value;
    if (keyPointer == nullptr) continue;
    if (keyPointer.cast<Utf8>().toDartString() == key) {
      return list.values + i;
    }
  }
  return null;
}

double? _readMapNumber(Pointer<generated.mpv_node> mapNode, String key) {
  final value = _findMapValue(mapNode, key);
  return value == null ? null : _readNodeNumber(value);
}

void _readSeekableRanges(
  Pointer<generated.mpv_node> node,
  List<LiveSeekableRange> out,
) {
  if (node.ref.format != generated.mpv_format.MPV_FORMAT_NODE_ARRAY) return;
  final listPointer = node.ref.u.list;
  if (listPointer == nullptr) return;
  final list = listPointer.ref;
  final count = list.num;
  if (count <= 0 || list.values == nullptr) return;
  for (var i = 0; i < count; i++) {
    final item = list.values + i;
    if (item.ref.format != generated.mpv_format.MPV_FORMAT_NODE_MAP) continue;
    final start = _readMapNumber(item, 'start');
    final end = _readMapNumber(item, 'end');
    if (start == null ||
        end == null ||
        !start.isFinite ||
        !end.isFinite ||
        end <= start) {
      continue;
    }
    out.add(LiveSeekableRange(start: start, end: end));
  }
}

/// Lightweight snapshot comparison used to coalesce duplicate worker updates.
@visibleForTesting
bool sameLiveCacheState(LiveDemuxerCacheState a, LiveDemuxerCacheState b) {
  if (a.cacheEnd != b.cacheEnd ||
      a.cacheDuration != b.cacheDuration ||
      a.eof != b.eof ||
      a.idle != b.idle ||
      a.bofCached != b.bofCached) {
    return false;
  }
  if (a.seekableRanges.length != b.seekableRanges.length) return false;
  for (var i = 0; i < a.seekableRanges.length; i++) {
    final left = a.seekableRanges[i];
    final right = b.seekableRanges[i];
    if (left.start != right.start || left.end != right.end) return false;
  }
  return true;
}

/// Pure-Dart transfer format for worker -> main snapshot messages.
@visibleForTesting
Map<String, Object?> encodeLiveCacheSnapshot(LiveDemuxerCacheState state) {
  return <String, Object?>{
    'cacheEnd': state.cacheEnd,
    'cacheDuration': state.cacheDuration,
    'eof': state.eof,
    'idle': state.idle,
    'bofCached': state.bofCached,
    'ranges': <List<double>>[
      for (final range in state.seekableRanges) <double>[
        range.start,
        range.end,
      ],
    ],
  };
}

@visibleForTesting
LiveDemuxerCacheState? decodeLiveCacheSnapshot(Object? raw) {
  if (raw is! Map) return null;
  final cacheEnd = raw['cacheEnd'];
  final cacheDuration = raw['cacheDuration'];
  final eof = raw['eof'];
  final idle = raw['idle'];
  final bofCached = raw['bofCached'];
  final rawRanges = raw['ranges'];
  if (cacheEnd is! num ||
      cacheDuration is! num ||
      !cacheEnd.isFinite ||
      !cacheDuration.isFinite ||
      eof is! bool ||
      idle is! bool ||
      (bofCached != null && bofCached is! bool) ||
      rawRanges is! List) {
    return null;
  }
  final ranges = <LiveSeekableRange>[];
  for (final entry in rawRanges) {
    if (entry is! List || entry.length < 2) continue;
    final start = entry[0];
    final end = entry[1];
    if (start is! num || end is! num) continue;
    final startValue = start.toDouble();
    final endValue = end.toDouble();
    if (!startValue.isFinite ||
        !endValue.isFinite ||
        endValue <= startValue) {
      continue;
    }
    ranges.add(LiveSeekableRange(start: startValue, end: endValue));
  }
  return LiveDemuxerCacheState(
    seekableRanges: List<LiveSeekableRange>.unmodifiable(ranges),
    cacheEnd: cacheEnd.toDouble(),
    cacheDuration: cacheDuration.toDouble(),
    eof: eof,
    idle: idle,
    bofCached: bofCached is bool ? bofCached : true,
  );
}

/// Worker-side deduplication gate: suppresses unchanged snapshots before they
/// cross the isolate boundary.
@visibleForTesting
class LiveCacheSnapshotDeduplicator {
  LiveDemuxerCacheState? _last;

  bool shouldEmit(LiveDemuxerCacheState next) {
    final previous = _last;
    if (previous != null && sameLiveCacheState(previous, next)) return false;
    _last = next;
    return true;
  }
}

class _IsolateLiveCacheWorkerLauncher implements LiveCacheWorkerLauncher {
  const _IsolateLiveCacheWorkerLauncher();

  @override
  Future<LiveCacheWorkerConnection> launch({
    required String libmpvPath,
    required int parentHandleAddress,
    required int exitFlagAddress,
    required String clientName,
  }) async {
    final receivePort = ReceivePort();
    final states = StreamController<LiveDemuxerCacheState>();
    final speeds = StreamController<double>();
    final shutdowns = StreamController<void>();
    final errors = StreamController<Object>();
    final readyCompleter = Completer<int>();
    final closedCompleter = Completer<void>();
    final exitedCompleter = Completer<void>();
    SendPort? controlPort;
    StreamSubscription<dynamic>? subscription;

    subscription = receivePort.listen((message) {
      if (message is _WorkerReadyMessage) {
        controlPort = message.controlPort;
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message.clientHandleAddress);
        }
      } else if (message is _WorkerStateMessage) {
        final state = decodeLiveCacheSnapshot(message.payload);
        if (state != null && !states.isClosed) states.add(state);
      } else if (message is _WorkerSpeedMessage) {
        if (!speeds.isClosed) speeds.add(message.speed);
      } else if (message is _WorkerShutdownMessage) {
        if (!shutdowns.isClosed) shutdowns.add(null);
      } else if (message is _WorkerClosedMessage) {
        if (!closedCompleter.isCompleted) closedCompleter.complete();
      } else if (message is _WorkerErrorMessage) {
        final error = LiveCacheStateMonitorException(message.message);
        if (!message.fatal) {
          if (!errors.isClosed) errors.add(error);
        } else if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(error);
        } else if (!errors.isClosed) {
          errors.add(error);
        }
      } else if (message == null) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(
            const LiveCacheStateMonitorException(
              'live cache worker exited before ready',
            ),
          );
        }
        if (!exitedCompleter.isCompleted) exitedCompleter.complete();
        if (!closedCompleter.isCompleted) closedCompleter.complete();
      } else if (message is List) {
        final error = LiveCacheStateMonitorException(
          'live cache worker crashed: ${message.isEmpty ? 'unknown' : message.first}',
        );
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(error);
        } else if (!errors.isClosed) {
          errors.add(error);
        }
      }
    });

    Isolate? isolate;
    try {
      isolate = await Isolate.spawn<_LiveCacheWorkerArguments>(
        _liveCacheWorkerEntry,
        _LiveCacheWorkerArguments(
          sendPort: receivePort.sendPort,
          libmpvPath: libmpvPath,
          parentHandleAddress: parentHandleAddress,
          exitFlagAddress: exitFlagAddress,
          clientName: clientName,
        ),
        errorsAreFatal: true,
        onError: receivePort.sendPort,
        onExit: receivePort.sendPort,
      );
      final clientHandleAddress = await readyCompleter.future;
      final readyControlPort = controlPort;
      if (readyControlPort == null) {
        throw const LiveCacheStateMonitorException(
          'live cache worker did not expose a control port',
        );
      }
      return _IsolateLiveCacheWorkerConnection(
        clientHandleAddress: clientHandleAddress,
        controlPort: readyControlPort,
        receivePort: receivePort,
        subscription: subscription,
        statesController: states,
        speedsController: speeds,
        shutdownsController: shutdowns,
        errorsController: errors,
        closedCompleter: closedCompleter,
        exitedCompleter: exitedCompleter,
        isolate: isolate,
      );
    } catch (error) {
      if (isolate != null && !exitedCompleter.isCompleted) {
        await exitedCompleter.future;
      }
      await subscription.cancel();
      receivePort.close();
      await states.close();
      await speeds.close();
      await shutdowns.close();
      await errors.close();
      if (error is LiveCacheStateMonitorException) rethrow;
      throw LiveCacheStateMonitorException(error.toString());
    }
  }
}

class _IsolateLiveCacheWorkerConnection implements LiveCacheWorkerConnection {
  _IsolateLiveCacheWorkerConnection({
    required this.clientHandleAddress,
    required this.controlPort,
    required this.receivePort,
    required this.subscription,
    required this.statesController,
    required this.speedsController,
    required this.shutdownsController,
    required this.errorsController,
    required this.closedCompleter,
    required this.exitedCompleter,
    required this.isolate,
  });

  @override
  final int clientHandleAddress;

  final SendPort controlPort;
  final ReceivePort receivePort;
  final StreamSubscription<dynamic> subscription;
  final StreamController<LiveDemuxerCacheState> statesController;
  final StreamController<double> speedsController;
  final StreamController<void> shutdownsController;
  final StreamController<Object> errorsController;
  final Completer<void> closedCompleter;
  final Completer<void> exitedCompleter;
  final Isolate isolate;
  Future<void>? _closeFuture;

  @override
  Stream<LiveDemuxerCacheState> get states => statesController.stream;

  @override
  Stream<double> get speeds => speedsController.stream;

  @override
  Stream<void> get shutdowns => shutdownsController.stream;

  @override
  Stream<Object> get errors => errorsController.stream;

  @override
  Future<void> closeWorker() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (!exitedCompleter.isCompleted) {
      controlPort.send(_kWorkerCloseMessage);
      await closedCompleter.future;
      await exitedCompleter.future;
    }
    await subscription.cancel();
    receivePort.close();
    if (!statesController.isClosed) await statesController.close();
    if (!speedsController.isClosed) await speedsController.close();
    if (!shutdownsController.isClosed) await shutdownsController.close();
    if (!errorsController.isClosed) await errorsController.close();
    if (!exitedCompleter.isCompleted) {
      isolate.kill(priority: Isolate.beforeNextEvent);
    }
  }
}

class _LiveCacheWorkerArguments {
  const _LiveCacheWorkerArguments({
    required this.sendPort,
    required this.libmpvPath,
    required this.parentHandleAddress,
    required this.exitFlagAddress,
    required this.clientName,
  });

  final SendPort sendPort;
  final String libmpvPath;
  final int parentHandleAddress;
  final int exitFlagAddress;
  final String clientName;
}

class _WorkerReadyMessage {
  const _WorkerReadyMessage(this.clientHandleAddress, this.controlPort);

  final int clientHandleAddress;
  final SendPort controlPort;
}

class _WorkerStateMessage {
  const _WorkerStateMessage(this.payload);

  final Map<String, Object?> payload;
}

class _WorkerSpeedMessage {
  const _WorkerSpeedMessage(this.speed);

  final double speed;
}

class _WorkerShutdownMessage {
  const _WorkerShutdownMessage();
}

class _WorkerClosedMessage {
  const _WorkerClosedMessage();
}

class _WorkerErrorMessage {
  const _WorkerErrorMessage(this.message, {required this.fatal});

  final String message;
  final bool fatal;
}

Future<void> _liveCacheWorkerEntry(_LiveCacheWorkerArguments arguments) async {
  final controlPort = ReceivePort();
  generated.MPV? mpv;
  Pointer<generated.mpv_handle>? weakClient;
  var speedObserved = false;
  try {
    final library = DynamicLibrary.open(arguments.libmpvPath);
    mpv = generated.MPV(library);
    final name = arguments.clientName.toNativeUtf8();
    weakClient = mpv.mpv_create_weak_client(
      Pointer<generated.mpv_handle>.fromAddress(
        arguments.parentHandleAddress,
      ),
      name.cast(),
    );
    calloc.free(name);
    if (weakClient == nullptr) {
      throw StateError('mpv_create_weak_client returned null');
    }
    final property = _kCacheStateProperty.toNativeUtf8();
    final observeResult = mpv.mpv_observe_property(
      weakClient,
      _kCacheStatePropertyReply,
      property.cast(),
      generated.mpv_format.MPV_FORMAT_NODE,
    );
    calloc.free(property);
    if (observeResult < 0) {
      throw StateError('mpv_observe_property failed: $observeResult');
    }
    final speedProperty = _kCacheSpeedProperty.toNativeUtf8();
    final speedObserveResult = mpv.mpv_observe_property(
      weakClient,
      _kCacheSpeedPropertyReply,
      speedProperty.cast(),
      generated.mpv_format.MPV_FORMAT_DOUBLE,
    );
    calloc.free(speedProperty);
    speedObserved = speedObserveResult >= 0;
    arguments.sendPort.send(
      _WorkerReadyMessage(weakClient.address, controlPort.sendPort),
    );
  } catch (error) {
    if (weakClient != null && mpv != null) {
      mpv.mpv_destroy(weakClient);
      weakClient = null;
    }
    controlPort.close();
    arguments.sendPort.send(
      _WorkerErrorMessage(error.toString(), fatal: true),
    );
    return;
  }

  final bindings = mpv;
  final client = weakClient;
  final exitFlag = Pointer<Int32>.fromAddress(arguments.exitFlagAddress);
  final closeCompleter = Completer<void>();
  final controlSubscription = controlPort.listen((message) {
    if (message == _kWorkerCloseMessage && !closeCompleter.isCompleted) {
      closeCompleter.complete();
    }
  });
  final deduplicator = LiveCacheSnapshotDeduplicator();
  double? lastSpeed;
  try {
    while (exitFlag.value == 0) {
      final event = bindings.mpv_wait_event(client, -1);
      final eventId = event.ref.event_id;
      if (eventId == generated.mpv_event_id.MPV_EVENT_SHUTDOWN) {
        arguments.sendPort.send(const _WorkerShutdownMessage());
        break;
      }
      if (eventId == generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE) {
        final replyUserData = event.ref.reply_userdata;
        if (replyUserData == _kCacheStatePropertyReply) {
          final state = parseLiveCacheStateEvent(event);
          if (state != null && deduplicator.shouldEmit(state)) {
            arguments.sendPort.send(
              _WorkerStateMessage(encodeLiveCacheSnapshot(state)),
            );
          }
        } else if (speedObserved && replyUserData == _kCacheSpeedPropertyReply) {
          final speed = parseLiveCacheSpeedEvent(event);
          if (speed != null && speed != lastSpeed) {
            lastSpeed = speed;
            arguments.sendPort.send(_WorkerSpeedMessage(speed));
          }
        }
      }
    }
  } catch (error) {
    arguments.sendPort.send(
      _WorkerErrorMessage(error.toString(), fatal: false),
    );
  }

  // The main isolate sends the close command only after it set the exit flag
  // and its single mpv_wakeup(client) call returned. This also lets a worker
  // that observed MPV_EVENT_SHUTDOWN first wait safely for the close command.
  await closeCompleter.future;
  // Only the Worker Isolate may destroy the weak client; never call
  // mpv_terminate_destroy here.
  bindings.mpv_destroy(client);
  await controlSubscription.cancel();
  controlPort.close();
  arguments.sendPort.send(const _WorkerClosedMessage());
}
