import 'dart:async';
import 'dart:ffi';

import 'package:bilipure/core/live/live_cache_monitor.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as generated;

typedef _NodeWriter = void Function(
  _NativeNodeTree tree,
  Pointer<generated.mpv_node> destination,
);

class _NativeNodeTree {
  final List<void Function()> _cleanup = [];

  Pointer<generated.mpv_node> allocateNode() {
    final pointer = calloc<generated.mpv_node>();
    _cleanup.add(() => calloc.free(pointer));
    return pointer;
  }

  Pointer<generated.mpv_node_list> _allocateList(int count) {
    final list = calloc<generated.mpv_node_list>();
    _cleanup.add(() => calloc.free(list));
    list.ref.num = count;
    if (count > 0) {
      final keys = calloc<Pointer<Int8>>(count);
      _cleanup.add(() => calloc.free(keys));
      final values = calloc<generated.mpv_node>(count);
      _cleanup.add(() => calloc.free(values));
      list.ref.keys = keys;
      list.ref.values = values;
    }
    return list;
  }

  void writeMap(
    Pointer<generated.mpv_node> destination,
    Map<String, _NodeWriter> entries,
  ) {
    destination.ref.format = generated.mpv_format.MPV_FORMAT_NODE_MAP;
    if (entries.isEmpty) return;
    final list = _allocateList(entries.length);
    destination.ref.u.list = list;
    var index = 0;
    for (final entry in entries.entries) {
      final key = entry.key.toNativeUtf8();
      _cleanup.add(() => calloc.free(key));
      (list.ref.keys + index).value = key.cast<Int8>();
      entry.value(this, list.ref.values + index);
      index++;
    }
  }

  void writeArray(
    Pointer<generated.mpv_node> destination,
    List<_NodeWriter> entries,
  ) {
    destination.ref.format = generated.mpv_format.MPV_FORMAT_NODE_ARRAY;
    if (entries.isEmpty) return;
    final list = _allocateList(entries.length);
    destination.ref.u.list = list;
    for (var index = 0; index < entries.length; index++) {
      entries[index](this, list.ref.values + index);
    }
  }

  void freeAll() {
    for (final release in _cleanup.reversed) {
      release();
    }
    _cleanup.clear();
  }
}

void _writeDouble(Pointer<generated.mpv_node> destination, double value) {
  destination.ref.format = generated.mpv_format.MPV_FORMAT_DOUBLE;
  destination.ref.u.double_ = value;
}

void _writeInt64(Pointer<generated.mpv_node> destination, int value) {
  destination.ref.format = generated.mpv_format.MPV_FORMAT_INT64;
  destination.ref.u.int64 = value;
}

void _writeFlag(Pointer<generated.mpv_node> destination, bool value) {
  destination.ref.format = generated.mpv_format.MPV_FORMAT_FLAG;
  destination.ref.u.flag = value ? 1 : 0;
}

void _writeString(Pointer<generated.mpv_node> destination, String value) {
  destination.ref.format = generated.mpv_format.MPV_FORMAT_STRING;
  // The parser never reads string values for these fields; keep a valid map
  // key/value tree shape without allocating a string pointer.
  destination.ref.u.int64 = 0;
}

LiveDemuxerCacheState _state({
  required List<({double start, double end})> ranges,
  double cacheEnd = 100,
  double cacheDuration = 80,
  bool eof = false,
  bool idle = false,
}) {
  return LiveDemuxerCacheState(
    seekableRanges: ranges
        .map((range) => LiveSeekableRange(start: range.start, end: range.end))
        .toList(growable: false),
    cacheEnd: cacheEnd,
    cacheDuration: cacheDuration,
    eof: eof,
    idle: idle,
  );
}

class _FakeExitFlag implements LiveCacheExitFlag {
  _FakeExitFlag(this.address);

  @override
  final int address;
  @override
  int value = 0;
  int freeCalls = 0;
  bool freed = false;

  @override
  void free() {
    expect(freed, isFalse, reason: 'exit flag must only be freed once');
    freeCalls++;
    freed = true;
  }
}

class _FakeWakeupApi implements LiveCacheWakeupApi {
  _FakeWakeupApi(this.flag, this.connection);

  final _FakeExitFlag flag;
  final _FakeConnection connection;
  final List<int> calls = [];

  @override
  void wakeup(int clientHandleAddress) {
    expect(flag.value, 1, reason: 'exit flag must be set before wakeup');
    expect(
      connection.destroyed,
      isFalse,
      reason: 'worker must still own the handle during wakeup',
    );
    expect(
      connection.closeCommandSeen,
      isFalse,
      reason: 'wakeup must complete before the close command is delivered',
    );
    calls.add(clientHandleAddress);
  }
}

class _FakeConnection implements LiveCacheWorkerConnection {
  @override
  final int clientHandleAddress = 0x1234;
  final StreamController<LiveDemuxerCacheState> _states =
      StreamController<LiveDemuxerCacheState>.broadcast();
  final StreamController<double> _speeds = StreamController<double>.broadcast();
  final StreamController<void> _shutdowns = StreamController<void>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();
  Completer<void>? closeGate;
  int closeCalls = 0;
  bool closeCommandSeen = false;
  bool destroyed = false;

  @override
  Stream<LiveDemuxerCacheState> get states => _states.stream;

  @override
  Stream<double> get speeds => _speeds.stream;

  @override
  Stream<void> get shutdowns => _shutdowns.stream;

  @override
  Stream<Object> get errors => _errors.stream;

  void emitState(LiveDemuxerCacheState state) => _states.add(state);
  void emitSpeed(double speed) => _speeds.add(speed);
  void emitShutdown() => _shutdowns.add(null);
  void emitError(Object error) => _errors.add(error);

  @override
  Future<void> closeWorker() async {
    closeCalls++;
    closeCommandSeen = true;
    final gate = closeGate;
    if (gate != null) await gate.future;
    destroyed = true;
  }

  Future<void> disposeControllers() async {
    await _states.close();
    await _speeds.close();
    await _shutdowns.close();
    await _errors.close();
  }
}

class _FakeLauncher implements LiveCacheWorkerLauncher {
  _FakeLauncher({this.connection, this.failure});

  final _FakeConnection? connection;
  final Object? failure;
  int launchCalls = 0;
  int? lastExitFlagAddress;

  @override
  Future<LiveCacheWorkerConnection> launch({
    required String libmpvPath,
    required int parentHandleAddress,
    required int exitFlagAddress,
    required String clientName,
  }) async {
    launchCalls++;
    lastExitFlagAddress = exitFlagAddress;
    final error = failure;
    if (error != null) throw error;
    return connection!;
  }
}

LiveCacheStateMonitor _monitor({
  required _FakeExitFlag flag,
  required _FakeWakeupApi wakeup,
  required _FakeLauncher launcher,
  void Function(Object error)? onRuntimeError,
}) {
  return LiveCacheStateMonitor(
    libmpvPath: 'unused-libmpv',
    parentHandleAddress: 0x5555,
    workerLauncher: launcher,
    wakeupApi: wakeup,
    exitFlagFactory: () => flag,
    onRuntimeError: onRuntimeError,
  );
}

void main() {
  group('LiveCacheStateMonitor node parsing and transfer', () {
    test('deep-copies MPV_FORMAT_NODE map and filters malformed ranges', () {
      final tree = _NativeNodeTree();
      final root = tree.allocateNode();
      tree.writeMap(root, {
        'cache-end': (t, d) => _writeDouble(d, 120.5),
        'cache-duration': (t, d) => _writeInt64(d, 100),
        'eof': (t, d) => _writeFlag(d, true),
        'idle': (t, d) => _writeFlag(d, false),
        'unused-text': (t, d) => _writeString(d, 'ignored'),
        'seekable-ranges': (t, d) {
          tree.writeArray(d, [
            (t, d) => tree.writeMap(d, {
              'start': (t, d) => _writeDouble(d, 3.063667),
              'end': (t, d) => _writeDouble(d, 15.030334),
            }),
            (t, d) => tree.writeMap(d, {
              'start': (t, d) => _writeDouble(d, 10),
              'end': (t, d) => _writeDouble(d, 9),
            }),
            (t, d) => tree.writeMap(d, {
              'start': (t, d) => _writeString(d, 'bad'),
              'end': (t, d) => _writeDouble(d, 20),
            }),
            (t, d) => tree.writeMap(d, {
              'start': (t, d) => _writeDouble(d, 20),
              'end': (t, d) => _writeDouble(d, 30),
            }),
          ]);
        },
      });

      final parsed = parseLiveCacheStateNode(root);
      tree.freeAll();

      expect(parsed, isNotNull);
      expect(parsed!.cacheEnd, 120.5);
      expect(parsed.cacheDuration, 100);
      expect(parsed.eof, isTrue);
      expect(parsed.idle, isFalse);
      expect(parsed.seekableRanges, hasLength(2));
      expect(parsed.seekableRanges[0].start, closeTo(3.063667, 1e-6));
      expect(parsed.seekableRanges[0].end, closeTo(15.030334, 1e-6));
      expect(parsed.seekableRanges[1].start, 20);
      expect(parsed.seekableRanges[1].end, 30);
    });

    test('rejects non-map roots and malformed/empty event payloads', () {
      final tree = _NativeNodeTree();
      final root = tree.allocateNode();
      _writeDouble(root, 1.5);
      expect(parseLiveCacheStateNode(root), isNull);
      expect(parseLiveCacheStateNode(nullptr), isNull);

      final event = calloc<generated.mpv_event>();
      addTearDown(() => calloc.free(event));
      event.ref.event_id = generated.mpv_event_id.MPV_EVENT_NONE;
      expect(parseLiveCacheStateEvent(event), isNull);

      final property = calloc<generated.mpv_event_property>();
      addTearDown(() => calloc.free(property));
      event.ref.event_id = generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE;
      event.ref.data = property.cast<Void>();
      property.ref.format = generated.mpv_format.MPV_FORMAT_NONE;
      property.ref.data = nullptr;
      expect(parseLiveCacheStateEvent(event), isNull);

      property.ref.format = generated.mpv_format.MPV_FORMAT_NODE;
      property.ref.data = root.cast<Void>();
      expect(parseLiveCacheStateEvent(event), isNull);
      tree.freeAll();
    });

    test('parses property-change event directly from event-owned memory', () {
      final tree = _NativeNodeTree();
      final root = tree.allocateNode();
      tree.writeMap(root, {
        'cache-end': (t, d) => _writeDouble(d, 42),
        'cache-duration': (t, d) => _writeDouble(d, 12.5),
        'eof': (t, d) => _writeFlag(d, false),
        'idle': (t, d) => _writeFlag(d, true),
        'seekable-ranges': (t, d) => tree.writeArray(d, [
          (t, d) => tree.writeMap(d, {
            'start': (t, d) => _writeDouble(d, 10),
            'end': (t, d) => _writeDouble(d, 40),
          }),
        ]),
      });
      final property = calloc<generated.mpv_event_property>();
      final event = calloc<generated.mpv_event>();
      addTearDown(() => calloc.free(property));
      addTearDown(() => calloc.free(event));
      property.ref.format = generated.mpv_format.MPV_FORMAT_NODE;
      property.ref.data = root.cast<Void>();
      event.ref.event_id = generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE;
      event.ref.data = property.cast<Void>();

      final parsed = parseLiveCacheStateEvent(event);
      tree.freeAll();
      expect(parsed, isNotNull);
      expect(parsed!.cacheEnd, 42);
      expect(parsed.cacheDuration, 12.5);
      expect(parsed.idle, isTrue);
      expect(parsed.seekableRanges.single.start, 10);
      expect(parsed.seekableRanges.single.end, 40);
    });

    test('parses cache-speed property events as non-negative finite doubles', () {
      final event = calloc<generated.mpv_event>();
      final property = calloc<generated.mpv_event_property>();
      final speed = calloc<Double>();
      addTearDown(() {
        calloc.free(event);
        calloc.free(property);
        calloc.free(speed);
      });
      event.ref.event_id = generated.mpv_event_id.MPV_EVENT_PROPERTY_CHANGE;
      event.ref.reply_userdata = 0x4B697262;
      event.ref.data = property.cast<Void>();
      property.ref.format = generated.mpv_format.MPV_FORMAT_DOUBLE;
      property.ref.data = speed.cast<Void>();

      speed.value = 3565158.4;
      expect(parseLiveCacheSpeedEvent(event), closeTo(3565158.4, 1e-6));
      speed.value = -1;
      expect(parseLiveCacheSpeedEvent(event), isNull);
      speed.value = double.nan;
      expect(parseLiveCacheSpeedEvent(event), isNull);
      property.ref.format = generated.mpv_format.MPV_FORMAT_NONE;
      expect(parseLiveCacheSpeedEvent(event), isNull);
      event.ref.event_id = generated.mpv_event_id.MPV_EVENT_NONE;
      expect(parseLiveCacheSpeedEvent(event), isNull);
    });

    test('transfer encode/decode round-trips and rejects malformed maps', () {
      final original = _state(
        ranges: const [(start: 1.5, end: 12.5), (start: 20, end: 30)],
        cacheEnd: 29,
        cacheDuration: 27.5,
        eof: true,
        idle: false,
      );
      final restored = decodeLiveCacheSnapshot(
        encodeLiveCacheSnapshot(original),
      );
      expect(restored, isNotNull);
      expect(sameLiveCacheState(original, restored!), isTrue);
      const evicted = LiveDemuxerCacheState(
        seekableRanges: [LiveSeekableRange(start: 144, end: 376)],
        cacheEnd: 377,
        cacheDuration: 233,
        eof: false,
        idle: false,
        bofCached: false,
      );
      final restoredEvicted = decodeLiveCacheSnapshot(
        encodeLiveCacheSnapshot(evicted),
      );
      expect(restoredEvicted, isNotNull);
      expect(restoredEvicted!.bofCached, isFalse);
      expect(sameLiveCacheState(evicted, restoredEvicted), isTrue);
      expect(
        sameLiveCacheState(
          evicted,
          const LiveDemuxerCacheState(
            seekableRanges: [LiveSeekableRange(start: 144, end: 376)],
            cacheEnd: 377,
            cacheDuration: 233,
            eof: false,
            idle: false,
            bofCached: true,
          ),
        ),
        isFalse,
      );
      expect(decodeLiveCacheSnapshot(null), isNull);
      expect(decodeLiveCacheSnapshot({'cacheEnd': 1}), isNull);
      expect(
        decodeLiveCacheSnapshot({
          'cacheEnd': 1,
          'cacheDuration': 2,
          'eof': false,
          'idle': false,
          'ranges': [
            [1, 2],
            ['bad', 3],
            [5, 4],
          ],
        })!.seekableRanges,
        hasLength(1),
      );
    });

    test('worker deduplicator suppresses unchanged snapshots only', () {
      final gate = LiveCacheSnapshotDeduplicator();
      final first = _state(
        ranges: const [(start: 0, end: 12)],
        cacheEnd: 13,
        cacheDuration: 13,
      );
      final duplicate = _state(
        ranges: const [(start: 0, end: 12)],
        cacheEnd: 13,
        cacheDuration: 13,
      );
      final extended = _state(
        ranges: const [(start: 0, end: 18)],
        cacheEnd: 19,
        cacheDuration: 19,
      );
      final eofChanged = _state(
        ranges: const [(start: 0, end: 18)],
        cacheEnd: 19,
        cacheDuration: 19,
        eof: true,
      );
      expect(gate.shouldEmit(first), isTrue);
      expect(gate.shouldEmit(duplicate), isFalse);
      expect(gate.shouldEmit(extended), isTrue);
      expect(gate.shouldEmit(eofChanged), isTrue);
    });
  });

  group('LiveCacheStateMonitor lifecycle protocol', () {
    test('forwards snapshots and closes idempotently with one wakeup/free', () async {
      final flag = _FakeExitFlag(0x7777);
      final connection = _FakeConnection();
      final wakeup = _FakeWakeupApi(flag, connection);
      final launcher = _FakeLauncher(connection: connection);
      final monitor = _monitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      final received = <LiveDemuxerCacheState>[];
      final speeds = <double>[];
      final subscription = monitor.states.listen(received.add);
      final speedSubscription = monitor.speeds.listen(speeds.add);
      addTearDown(() async {
        await subscription.cancel();
        await speedSubscription.cancel();
        await monitor.close();
        await connection.disposeControllers();
      });

      await monitor.start();
      expect(launcher.launchCalls, 1);
      expect(launcher.lastExitFlagAddress, flag.address);

      final first = _state(ranges: const [(start: 0, end: 12)]);
      final second = _state(
        ranges: const [(start: 0, end: 18)],
        cacheEnd: 19,
      );
      connection.emitState(first);
      connection.emitState(second);
      connection.emitSpeed(1024 * 1024);
      await pumpEventQueue();
      expect(received, hasLength(2));
      expect(received.last.cacheEnd, 19);
      expect(speeds, [1024 * 1024]);

      final closeOne = monitor.close();
      final closeTwo = monitor.close();
      expect(identical(closeOne, closeTwo), isTrue);
      await Future.wait([closeOne, closeTwo]);
      expect(wakeup.calls, [connection.clientHandleAddress]);
      expect(connection.closeCalls, 1);
      expect(connection.destroyed, isTrue);
      expect(flag.value, 1);
      expect(flag.freed, isTrue);
      expect(flag.freeCalls, 1);

      await monitor.close();
      expect(wakeup.calls, hasLength(1));
      expect(connection.closeCalls, 1);
      expect(flag.freeCalls, 1);
    });

    test(
      'MPV_EVENT_SHUTDOWN before close waits for close command, then cleans safely',
      () async {
        final flag = _FakeExitFlag(0x8888);
        final connection = _FakeConnection();
        final wakeup = _FakeWakeupApi(flag, connection);
        final launcher = _FakeLauncher(connection: connection);
        final monitor = _monitor(
          flag: flag,
          wakeup: wakeup,
          launcher: launcher,
        );
        addTearDown(() async {
          await monitor.close();
          await connection.disposeControllers();
        });

        await monitor.start();
        connection.emitShutdown();
        await pumpEventQueue();
        expect(monitor.workerShutdownSeen, isTrue);
        expect(wakeup.calls, isEmpty);
        expect(connection.closeCalls, 0);
        expect(connection.destroyed, isFalse);
        expect(flag.freed, isFalse);

        final gate = Completer<void>();
        connection.closeGate = gate;
        final closing = monitor.close();
        await pumpEventQueue();
        expect(flag.value, 1);
        expect(wakeup.calls, [connection.clientHandleAddress]);
        expect(connection.closeCommandSeen, isTrue);
        expect(connection.destroyed, isFalse);
        expect(flag.freed, isFalse);

        gate.complete();
        await closing;
        expect(connection.destroyed, isTrue);
        expect(connection.closeCalls, 1);
        expect(flag.freed, isTrue);
        expect(flag.freeCalls, 1);
      },
    );

    test('startup failure degrades safely and never calls wakeup or leaves flag', () async {
      final flag = _FakeExitFlag(0x9999);
      final connection = _FakeConnection();
      final wakeup = _FakeWakeupApi(flag, connection);
      final launcher = _FakeLauncher(
        connection: connection,
        failure: const LiveCacheStateMonitorException('symbol missing'),
      );
      final monitor = _monitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      addTearDown(() async {
        await monitor.close();
        await connection.disposeControllers();
      });

      await expectLater(
        monitor.start(),
        throwsA(isA<LiveCacheStateMonitorException>()),
      );
      expect(flag.freed, isTrue);
      expect(flag.freeCalls, 1);
      expect(wakeup.calls, isEmpty);
      expect(connection.closeCalls, 0);

      await monitor.close();
      expect(flag.freeCalls, 1);
      expect(wakeup.calls, isEmpty);
      expect(connection.closeCalls, 0);
    });

    test('runtime errors are forwarded without touching the main FFI path', () async {
      final flag = _FakeExitFlag(0xAAAA);
      final connection = _FakeConnection();
      final wakeup = _FakeWakeupApi(flag, connection);
      final launcher = _FakeLauncher(connection: connection);
      final errors = <Object>[];
      final monitor = _monitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
        onRuntimeError: errors.add,
      );
      addTearDown(() async {
        await monitor.close();
        await connection.disposeControllers();
      });

      await monitor.start();
      connection.emitError(const LiveCacheStateMonitorException('wait failed'));
      await pumpEventQueue();
      expect(errors, hasLength(1));
      expect(wakeup.calls, isEmpty);
      await monitor.close();
      expect(wakeup.calls, hasLength(1));
      expect(flag.freed, isTrue);
    });
  });
}
