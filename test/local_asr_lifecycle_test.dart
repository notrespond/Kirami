import 'dart:async';
import 'dart:convert';

import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_sidecar.dart';
import 'package:bilipure/core/asr/local_asr_subtitle_controller.dart';
import 'package:bilipure/core/asr/subtitle_translator.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_asr_test_helpers.dart';

void main() {
  group('LocalAsrSidecar', () {
    test('attaches job object right after start and closes it on stop', () async {
      final child = FakeAsrChildProcess(id: 9001);
      final jobs = FakeJobAttacher();
      var attachCalledAfterStart = false;
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          return child;
        },
        jobAttacher: (pid) {
          attachCalledAfterStart = child.sentLines.isEmpty;
          return jobs.call(pid);
        },
      );
      addTearDown(sidecar.dispose);
      await sidecar.start(
        executablePath: r'C:\fake\kirami-asr.exe',
        modelDir: r'C:\fake\model',
        targetPid: 123,
        threads: 2,
        epoch: 1,
      );
      await flushAsrMicrotasks();
      expect(attachCalledAfterStart, isTrue);
      expect(jobs.attachedPids, [9001]);
      expect(sidecar.processId, 9001);
      expect(sidecar.state, LocalAsrSidecarState.starting);
      final start = jsonDecode(child.sentLines.single) as Map<String, dynamic>;
      expect(start['type'], 'start');
      expect(start['pid'], 123);
      expect(start['threads'], 2);
      expect(start['epoch'], 1);
      expect(start['endpoint'], {'rule1': 1.2, 'rule2': 0.9, 'rule3': 8.0});

      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.running);

      await sidecar.stop();
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.stopped);
      expect(jobs.handles.single.closed, isTrue);
      expect(
        child.sentLines.any(
          (line) => (jsonDecode(line) as Map)['type'] == 'stop',
        ),
        isTrue,
      );
      expect(child.closeStdinCalls, greaterThanOrEqualTo(1));
    });

    test('job object attach failure logs and falls back without blocking start', () async {
      final child = FakeAsrChildProcess(id: 9002);
      final logs = <String>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async => child,
        jobAttacher: (_) => throw StateError('no job'),
        log: logs.add,
      );
      addTearDown(sidecar.dispose);
      await sidecar.start(
        executablePath: r'C:\fake\kirami-asr.exe',
        modelDir: r'C:\fake\model',
        targetPid: 55,
        threads: 2,
        epoch: 1,
      );
      await flushAsrMicrotasks();
      expect(logs.any((line) => line.contains('Job Object attach threw')), isTrue);
      expect(child.sentLines, hasLength(1));
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.running);
      await sidecar.stop();
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.stopped);
    });

    test('unexpected exit and protocol stream errors report failure once', () async {
      final child = FakeAsrChildProcess(id: 9003);
      final failures = <({int generation, String code, String message})>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async => child,
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      sidecar.onFailure = (generation, code, message) {
        failures.add((generation: generation, code: code, message: message));
      };
      addTearDown(sidecar.dispose);
      final generation = await sidecar.start(
        executablePath: r'C:\fake\kirami-asr.exe',
        modelDir: r'C:\fake\model',
        targetPid: 55,
        threads: 2,
        epoch: 1,
      );
      await flushAsrMicrotasks();
      child.finish(3);
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.failed);
      expect(failures, hasLength(1));
      expect(failures.single.generation, generation);
      expect(failures.single.code, 'SIDECAR_EXITED');
      expect(sidecar.lastError, contains('退出码 3'));
    });

    test('cancelling while Process.start is pending kills the late child', () async {
      final gate = Completer<FakeAsrChildProcess>();
      final child = FakeAsrChildProcess(id: 9004);
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) => gate.future,
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      addTearDown(sidecar.dispose);
      final startFuture = sidecar.start(
        executablePath: r'C:\fake\kirami-asr.exe',
        modelDir: r'C:\fake\model',
        targetPid: 55,
        threads: 2,
        epoch: 1,
      );
      await flushAsrMicrotasks();
      expect(sidecar.state, LocalAsrSidecarState.starting);
      await sidecar.stop();
      gate.complete(child);
      await startFuture;
      await flushAsrMicrotasks();
      expect(child.killed, isTrue);
      expect(child.sentLines, isEmpty);
      expect(sidecar.state, LocalAsrSidecarState.stopped);
    });
  });

  group('LocalAsrController', () {
    test('starting waits for ready then applies seq/epoch filtering and reset', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      var nextId = 100;
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: nextId++);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(
        manager: manager,
        sidecar: sidecar,
        fontSize: 18,
        bgOpacity: 0.65,
        threads: 2,
      );
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 777);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.starting);
      expect(controller.activeFrame.value.hint, LocalAsrController.startingHint);
      expect(controller.maxPrimaryLines, 2);
      expect(children, hasLength(1));
      final child = children.single;
      final start = jsonDecode(child.sentLines.single) as Map<String, dynamic>;
      expect(start['type'], 'start');
      expect(start['pid'], 777);
      expect(start['epoch'], 1);
      expect(start['threads'], 2);
      expect(start['endpoint'], {'rule1': 1.2, 'rule2': 0.9, 'rule3': 8.0});

      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.running);
      expect(controller.activeFrame.value.isEmpty, isTrue);

      child.emitPartial(epoch: 1, seq: 1, text: '你好');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '你好');
      child.emitFinal(epoch: 1, seq: 2, text: '你好世界');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '你好世界');

      // Duplicate / out-of-order seq and wrong epoch are dropped.
      child.emitPartial(epoch: 1, seq: 2, text: '重复');
      child.emitPartial(epoch: 2, seq: 99, text: '旧epoch');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '你好世界');

      // A new sentence replaces the previous final instead of gluing across
      // sentence boundaries.
      child.emitPartial(epoch: 1, seq: 3, text: '第二句');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '第二句');

      final longPartial = '这是一个非常非常长的实时字幕句子用来验证最多两行和尾部保留行为';
      child.emitPartial(epoch: 1, seq: 4, text: longPartial);
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, longPartial);

      controller.resetForMediaChange(owner: owner, reason: 'seek');
      expect(controller.activeFrame.value.isEmpty, isTrue);
      await flushAsrMicrotasks();
      final reset = jsonDecode(child.sentLines.last) as Map<String, dynamic>;
      expect(reset['type'], 'reset');
      expect(reset['epoch'], greaterThan(1));

      child.emitPartial(epoch: 1, seq: 5, text: '迟到旧句');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.isEmpty, isTrue);

      child.emitPartial(epoch: reset['epoch'] as int, seq: 1, text: '新句');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '新句');

      await controller.disable(owner: owner);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.inactive);
      expect(controller.activeFrame.value.isEmpty, isTrue);
    });

    test('cancel before ready ignores late ready and kills sidecar without resurrection', () async {
      final manager = FakePluginManager(installedValue: true);
      final gate = Completer<FakeAsrChildProcess>();
      final child = FakeAsrChildProcess(id: 501);
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) => gate.future,
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      final activation = controller.activate(owner: owner, targetPid: 11);
      await flushAsrMicrotasks();
      final disabling = controller.disable(owner: owner);
      await disabling;
      expect(controller.phase, LocalAsrPhase.inactive);
      gate.complete(child);
      await activation;
      await flushAsrMicrotasks();
      expect(child.killed, isTrue);
      expect(child.sentLines, isEmpty);
      child.emitReady(epoch: 1);
      child.emitPartial(epoch: 1, seq: 1, text: '不该出现');
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.inactive);
      expect(controller.activeFrame.value.isEmpty, isTrue);
    });

    test('cancel after process start before ready stops the child cleanly', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 600 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 11);
      await flushAsrMicrotasks();
      final child = children.single;
      expect(controller.phase, LocalAsrPhase.starting);
      await controller.disable(owner: owner);
      await flushAsrMicrotasks();
      expect(
        child.sentLines.any(
          (line) => (jsonDecode(line) as Map)['type'] == 'stop',
        ),
        isTrue,
      );
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.inactive);
      expect(children, hasLength(1));
    });

    test('pause freezes captions, ignores noise, resumes held and seek clears', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 700 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 12);
      await flushAsrMicrotasks();
      final child = children.single;
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      child.emitPartial(epoch: 1, seq: 1, text: '播放中');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '播放中');

      // Pausing keeps the current caption frozen and resets the sidecar on a
      // fresh epoch so tail noise cannot overwrite the frame.
      controller.syncSession(
        owner: owner,
        playing: false,
        muted: false,
        volume: 80,
        pipActive: false,
      );
      expect(controller.activeFrame.value.primary, '播放中');
      await flushAsrMicrotasks();
      final resetPaused =
          jsonDecode(child.sentLines.last) as Map<String, dynamic>;
      expect(resetPaused['type'], 'reset');
      final pausedEpoch = resetPaused['epoch'] as int;
      child.emitPartial(epoch: pausedEpoch, seq: 1, text: '暂停不应显示');
      child.emitFinal(epoch: pausedEpoch, seq: 2, text: '暂停不应显示');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '播放中');

      // Resuming preserves the frozen frame until the new epoch produces
      // displayable text, avoiding a blink.
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 80,
        pipActive: false,
      );
      await flushAsrMicrotasks();
      final resetResumed =
          jsonDecode(child.sentLines.last) as Map<String, dynamic>;
      expect(resetResumed['epoch'], greaterThan(pausedEpoch));
      expect(controller.activeFrame.value.primary, '播放中');
      final resumedEpoch = resetResumed['epoch'] as int;
      child.emitPartial(epoch: resumedEpoch, seq: 1, text: '');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '播放中');
      child.emitPartial(epoch: resumedEpoch, seq: 2, text: '恢复显示');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '恢复显示');

      // Media changes (seek / timeshift / quality / source) clear immediately.
      controller.resetForMediaChange(owner: owner, reason: 'seek');
      expect(controller.activeFrame.value.isEmpty, isTrue);
      await flushAsrMicrotasks();
      final resetSeek =
          jsonDecode(child.sentLines.last) as Map<String, dynamic>;
      expect(resetSeek['type'], 'reset');
      final seekEpoch = resetSeek['epoch'] as int;
      expect(seekEpoch, greaterThan(resumedEpoch));

      child.emitPartial(epoch: seekEpoch, seq: 1, text: '新位置字幕');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '新位置字幕');

      // Muting is an explicit clear boundary and shows the muted hint.
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: true,
        volume: 80,
        pipActive: false,
      );
      expect(
        controller.activeFrame.value.hint,
        LocalAsrController.mutedHint,
      );
      expect(controller.activeFrame.value.primary, isEmpty);
      await flushAsrMicrotasks();
      final mutedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      child.emitPartial(epoch: mutedEpoch, seq: 1, text: '静音不应显示');
      await flushAsrMicrotasks();
      expect(
        controller.activeFrame.value.hint,
        LocalAsrController.mutedHint,
      );

      // Unmuting resets and waits for fresh text; volume 0 still counts muted.
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 80,
        pipActive: false,
      );
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.isEmpty, isTrue);
      final unmutedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      child.emitPartial(epoch: unmutedEpoch, seq: 1, text: '解除静音');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '解除静音');
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 0,
        pipActive: false,
      );
      expect(
        controller.activeFrame.value.hint,
        LocalAsrController.mutedHint,
      );
      final resetCountBefore = child.sentLines.length;
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 0.01,
        pipActive: false,
      );
      await flushAsrMicrotasks();
      expect(child.sentLines.length, greaterThan(resetCountBefore));
      expect(controller.activeFrame.value.isEmpty, isTrue);
    });

    test('partials normalize casing, hold Latin fragments and reveal on final or pause', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 750 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 17);
      await flushAsrMicrotasks();
      final child = children.single;
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();

      for (final fragment in ['IN', 'INFR', 'INFRAST', 'INFRASTRUCTURE']) {
        child.emitPartial(epoch: 1, seq: fragment.length, text: fragment);
        await flushAsrMicrotasks();
        expect(
          controller.activeFrame.value.primary,
          isEmpty,
          reason: 'unfinished $fragment must not flicker on screen',
        );
      }
      child.emitFinal(epoch: 1, seq: 20, text: 'INFRASTRUCTURE');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, 'Infrastructure');

      child.emitPartial(epoch: 1, seq: 21, text: 'HELLO WORLD');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, 'Hello');
      child.emitPartial(epoch: 1, seq: 22, text: 'HELLO WORLD AGAIN');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, 'Hello world');

      // Pausing reveals the in-progress trailing word immediately.
      controller.syncSession(
        owner: owner,
        playing: false,
        muted: false,
        volume: 80,
        pipActive: false,
      );
      expect(controller.activeFrame.value.primary, 'Hello world again');
      final pausedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 80,
        pipActive: false,
      );
      final resumedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      expect(resumedEpoch, greaterThan(pausedEpoch));
      expect(controller.activeFrame.value.primary, 'Hello world again');

      child.emitFinal(epoch: resumedEpoch, seq: 1, text: 'AI AND CPU ARE US');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, 'AI and CPU are US');
      child.emitFinal(epoch: resumedEpoch, seq: 2, text: "I'M OK AND I'VE GOT TV");
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, "I'm OK and I've got TV");
    });

    test('audio capture lost enters error without restart loop; retry starts fresh', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 800 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 13);
      await flushAsrMicrotasks();
      final child = children.single;
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      child.emitPartial(epoch: 1, seq: 1, text: '一会在说');
      await flushAsrMicrotasks();

      child.emitError(
        code: 'AUDIO_CAPTURE_LOST',
        message: 'device changed',
        epoch: 1,
        fatal: true,
      );
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.error);
      expect(controller.errorCode, 'AUDIO_CAPTURE_LOST');
      expect(controller.errorMessage, contains('音频设备'));
      expect(controller.activeFrame.value.hint, LocalAsrController.errorHint);
      expect(controller.activeFrame.value.primary, isEmpty);
      expect(
        child.sentLines.any(
          (line) => (jsonDecode(line) as Map)['type'] == 'stop',
        ),
        isTrue,
      );
      expect(children, hasLength(1));

      // Non-fatal command errors must not kill an active session.
      await controller.retry();
      await flushAsrMicrotasks();
      expect(children, hasLength(2));
      final retryChild = children.last;
      expect(controller.phase, LocalAsrPhase.starting);
      expect(
        controller.activeFrame.value.hint,
        LocalAsrController.startingHint,
      );
      retryChild.emitReady(epoch: 2);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.running);
      retryChild.emitError(
        code: 'INVALID_COMMAND',
        message: 'duplicate',
        epoch: 2,
        fatal: false,
      );
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.running);
      retryChild.emitPartial(epoch: 2, seq: 1, text: '重试成功');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '重试成功');
    });

    test('PiP and dispose stop the sidecar and clear captions', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final jobs = FakeJobAttacher();
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 900 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: jobs.call,
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 14);
      await flushAsrMicrotasks();
      final child = children.single;
      child.emitReady(epoch: 1);
      child.emitPartial(epoch: 1, seq: 1, text: '进入小窗前');
      await flushAsrMicrotasks();
      expect(controller.activeFrame.value.primary, '进入小窗前');

      controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 80,
        pipActive: true,
      );
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.inactive);
      expect(controller.activeFrame.value.isEmpty, isTrue);
      expect(controller.isOwnerSelected(owner), isFalse);
      expect(jobs.handles.single.closed, isTrue);

      final owner2 = Object();
      await controller.activate(owner: owner2, targetPid: 14);
      await flushAsrMicrotasks();
      expect(children, hasLength(2));
      controller.dispose();
      await flushAsrMicrotasks();
      expect(children.last.killed, isTrue);
      expect(jobs.handles.last.closed, isTrue);
      manager.dispose();
    });

    test('changing threads restarts with new thread count and keeps single process', () async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 1000 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(
        manager: manager,
        sidecar: sidecar,
        threads: 2,
      );
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(owner: owner, targetPid: 15);
      await flushAsrMicrotasks();
      children.single.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      children.single.emitPartial(epoch: 1, seq: 1, text: '旧线程');
      await flushAsrMicrotasks();

      controller.updatePreferences(threads: 4);
      expect(controller.phase, LocalAsrPhase.starting);
      expect(controller.activeThreads, 4);
      expect(controller.activeFrame.value.hint, LocalAsrController.startingHint);
      await flushAsrMicrotasks();
      expect(children, hasLength(2));
      final first = children.first;
      final second = children.last;
      expect(
        first.sentLines.any(
          (line) => (jsonDecode(line) as Map)['type'] == 'stop',
        ),
        isTrue,
      );
      final start = jsonDecode(second.sentLines.single) as Map<String, dynamic>;
      expect(start['type'], 'start');
      expect(start['threads'], 4);
      expect(start['epoch'], greaterThan(1));
      second.emitReady(epoch: start['epoch'] as int);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.running);
    });

    test('initial paused/silenced state is respected once ready', () async {
      final manager = FakePluginManager(installedValue: true);
      final child = FakeAsrChildProcess(id: 1200);
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async => child,
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(manager: manager, sidecar: sidecar);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      await controller.activate(
        owner: owner,
        targetPid: 16,
        paused: false,
        silenced: true,
      );
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.starting);
      child.emitReady(epoch: 1);
      await flushAsrMicrotasks();
      expect(controller.phase, LocalAsrPhase.running);
      expect(
        controller.activeFrame.value.hint,
        LocalAsrController.mutedHint,
      );
    });

    test('preferences clamp and notify overlay listeners', () {
      final manager = FakePluginManager(installedValue: false);
      final controller = LocalAsrController(manager: manager, threads: 9);
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      expect(controller.preferredThreads, 4);
      expect(controller.fontSize, 18);
      var notifications = 0;
      controller.addListener(() => notifications++);
      controller.updatePreferences(fontSize: 10, bgOpacity: 5, threads: 1);
      expect(controller.fontSize, 14);
      expect(controller.bgOpacity, 0.9);
      expect(controller.preferredThreads, 1);
      expect(notifications, 1);
      controller.updatePreferences(fontSize: 30, bgOpacity: -1);
      expect(controller.fontSize, 22);
      expect(controller.bgOpacity, 0.0);
      expect(notifications, 2);
      // Inactive controller never starts sidecar.
      expect(controller.activeFrame.value.isEmpty, isTrue);
    });

    test(
      'final caption auto-clears after silence and new speech resets timer',
      () async {
        final manager = FakePluginManager(installedValue: true);
        final child = FakeAsrChildProcess(id: 1301);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          finalClearDelay: const Duration(milliseconds: 80),
          partialRevealDelay: const Duration(milliseconds: 40),
          partialClearDelay: const Duration(milliseconds: 120),
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(owner: owner, targetPid: 21);
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1);
        await flushAsrMicrotasks();

        child.emitFinal(epoch: 1, seq: 1, text: '第一句');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, '第一句');

        await Future<void>.delayed(const Duration(milliseconds: 50));
        child.emitFinal(epoch: 1, seq: 2, text: '第二句');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, '第二句');

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(controller.activeFrame.value.primary, '第二句');

        await Future<void>.delayed(const Duration(milliseconds: 55));
        expect(controller.activeFrame.value.isEmpty, isTrue);
      },
    );

    test(
      'stalled partial reveals held trailing Latin word then clears on silence',
      () async {
        final manager = FakePluginManager(installedValue: true);
        final child = FakeAsrChildProcess(id: 1302);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          finalClearDelay: const Duration(milliseconds: 80),
          partialRevealDelay: const Duration(milliseconds: 45),
          partialClearDelay: const Duration(milliseconds: 120),
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(owner: owner, targetPid: 22);
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1);
        await flushAsrMicrotasks();

        child.emitPartial(epoch: 1, seq: 1, text: 'hello world');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, 'hello');

        await Future<void>.delayed(const Duration(milliseconds: 65));
        expect(controller.activeFrame.value.primary, 'hello world');

        await Future<void>.delayed(const Duration(milliseconds: 85));
        expect(controller.activeFrame.value.isEmpty, isTrue);
      },
    );

    test(
      'pause cancels auto-clear while resume clears held caption after silence',
      () async {
        final manager = FakePluginManager(installedValue: true);
        final child = FakeAsrChildProcess(id: 1303);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          finalClearDelay: const Duration(milliseconds: 70),
          partialRevealDelay: const Duration(milliseconds: 40),
          partialClearDelay: const Duration(milliseconds: 120),
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(owner: owner, targetPid: 23);
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1);
        await flushAsrMicrotasks();

        child.emitFinal(epoch: 1, seq: 1, text: '暂停前字幕');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, '暂停前字幕');

        controller.syncSession(
          owner: owner,
          playing: false,
          muted: false,
          volume: 80,
          pipActive: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 110));
        expect(controller.activeFrame.value.primary, '暂停前字幕');

        controller.syncSession(
          owner: owner,
          playing: true,
          muted: false,
          volume: 80,
          pipActive: false,
        );
        expect(controller.activeFrame.value.primary, '暂停前字幕');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(controller.activeFrame.value.isEmpty, isTrue);
      },
    );

    test(
      'hot switching profiles stops old sidecar strictly before starting new one',
      () async {
        final manager = FakePluginManager(
          installedValue: true,
          gpuInstalledValue: true,
        );
        final events = <String>[];
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (exe, _) async {
            events.add('start:$exe');
            final child = FakeAsrChildProcess(
              id: 3000 + children.length,
              autoExitOnStop: false,
            );
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          defaultLanguage: 'auto',
          preferGpu: true,
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.zipformerZhEnCpu,
        );
        await flushAsrMicrotasks();
        final cpuChild = children.single;
        cpuChild.emitReady(epoch: 1);
        await flushAsrMicrotasks();
        expect(controller.activeProfile, AsrProfileId.zipformerZhEnCpu);
        expect(controller.detectedBackend, 'cpu');

        // Start switching to GPU while CPU does not exit immediately.
        final switchFuture = controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        expect(
          cpuChild.sentLines.any(
            (line) => (jsonDecode(line) as Map)['type'] == 'stop',
          ),
          isTrue,
        );
        // Zero-overlap invariant: GPU process MUST NOT spawn before CPU exits.
        expect(children, hasLength(1));

        events.add('exited:cpu');
        cpuChild.finish(0);
        await switchFuture;
        await flushAsrMicrotasks();
        expect(children, hasLength(2));
        expect(events, [
          'start:${manager.runtimeExe}',
          'exited:cpu',
          'start:${manager.gpuRuntimeExe}',
        ]);
        final gpuChild = children[1];
        final startPayload =
            jsonDecode(gpuChild.sentLines.single) as Map<String, dynamic>;
        expect(startPayload['language'], 'auto');
        expect(startPayload['preferGpu'], isTrue);
        expect(startPayload['stripPunctuation'], isFalse);
        expect(startPayload['windowIntervalMs'], 500);

        gpuChild.emitReady(
          epoch: 2,
          backend: 'cpu',
          deviceName: 'Fallback CPU',
        );
        await flushAsrMicrotasks();
        expect(controller.isUsingCpuFallback, isTrue);
        expect(controller.deviceName, 'Fallback CPU');

        // Uninstalling the idle CPU pack must NOT stop the running GPU pack.
        await controller.stopForUninstall(
          profile: AsrProfileId.zipformerZhEnCpu,
        );
        expect(controller.isRunning, isTrue);
        expect(controller.activeProfile, AsrProfileId.sensevoiceMultiVulkan);

        // Changing session language hot-switches via `set_language` without
        // restarting the running SenseVoice sidecar process.
        final langFuture = controller.setSessionLanguage('ja');
        await flushAsrMicrotasks();
        await langFuture;
        expect(children, hasLength(2));
        final setLangPayload =
            jsonDecode(gpuChild.sentLines.last) as Map<String, dynamic>;
        expect(setLangPayload['type'], 'set_language');
        expect(setLangPayload['language'], 'ja');
        gpuChild.finish(0);
      },
    );

    test(
      'translation toggles switch bilingual/only-translated frames and cancel on reset',
      () async {
        final manager = FakePluginManager(
          installedValue: true,
          gpuInstalledValue: true,
        );
        final child = FakeAsrChildProcess(id: 4001);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final translator = _FakeSubtitleTranslator();
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: false,
          bilingual: true,
          finalClearDelay: const Duration(milliseconds: 80),
        );
        addTearDown(() {
          controller.dispose();
          translator.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
          language: 'en',
        );
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1, backend: 'vulkan', deviceName: 'GPU');
        await flushAsrMicrotasks();

        // Translation disabled => zero API calls.
        child.emitFinal(epoch: 1, seq: 1, text: 'Hello everyone');
        await flushAsrMicrotasks();
        expect(translator.calls, 0);
        expect(controller.activeFrame.value.primary, 'Hello everyone');
        expect(controller.activeFrame.value.secondary, isEmpty);

        // Enable translation => immediately translates visible caption, then
        // translates the next sentence into bilingual source + translated line.
        controller.setTranslateEnabled(true);
        await flushAsrMicrotasks();
        expect(translator.calls, 1);
        expect(translator.lastTexts.last, 'Hello everyone');
        translator.nextReply = '大家好';
        child.emitFinal(epoch: 1, seq: 2, text: 'Good morning everyone');
        await flushAsrMicrotasks();
        expect(translator.calls, 2);
        expect(translator.lastTexts.last, 'Good morning everyone');
        expect(controller.activeFrame.value.primary, 'Good morning everyone');
        expect(controller.activeFrame.value.secondary, '大家好');

        // Toggle bilingual off => translation replaces primary line immediately.
        controller.setBilingual(false);
        expect(controller.activeFrame.value.primary, '大家好');
        expect(controller.activeFrame.value.secondary, isEmpty);

        // Seek/reset cancels pending translation and clears captions.
        controller.resetForMediaChange(owner: owner, reason: 'seek');
        expect(translator.cancelCalls, greaterThanOrEqualTo(1));
        expect(controller.activeFrame.value.isEmpty, isTrue);

        // Stale translation returning after disable/reset never resurrects.
        final completer = Completer<String?>();
        translator.pendingCompleter = completer;
        child.emitFinal(epoch: 2, seq: 1, text: 'Wait for me');
        await flushAsrMicrotasks();
        controller.resetForMediaChange(owner: owner, reason: 'seek');
        completer.complete('等我一下');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.isEmpty, isTrue);
      },
    );

    test(
      'partial speech translates in real time without dropping in-flight replies or duplicating exact final',
      () async {
        final manager = FakePluginManager(
          installedValue: true,
          gpuInstalledValue: true,
        );
        final child = FakeAsrChildProcess(id: 4002);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final translator = _FakeSubtitleTranslator();
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: true,
          bilingual: true,
          finalClearDelay: const Duration(milliseconds: 200),
          partialTranslateInterval: const Duration(milliseconds: 60),
        );
        addTearDown(() {
          controller.dispose();
          translator.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
          language: 'en',
        );
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1, backend: 'vulkan', deviceName: 'GPU');
        await flushAsrMicrotasks();
        final cancelsBefore = translator.cancelCalls;

        // First qualifying partial fires immediately without waiting for final.
        final firstGate = Completer<String?>();
        translator.pendingCompleter = firstGate;
        child.emitPartial(
          epoch: 1,
          seq: 1,
          sentenceId: 10,
          text: 'Hello everyone',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 1);
        expect(translator.lastTexts.last, 'Hello everyone');

        // A newer partial arriving before HTTP returns must NOT drop reply 1
        // and must NOT cancel/starve reply 1 inside the same sentence.
        child.emitPartial(
          epoch: 1,
          seq: 2,
          sentenceId: 10,
          text: 'Hello everyone today we',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 1);
        expect(translator.cancelCalls, cancelsBefore);

        firstGate.complete('大家好');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, 'Hello everyone today we');
        expect(controller.activeFrame.value.secondary, '大家好');

        // Trailing throttle timer fires the newer partial even without final.
        translator.nextReply = '大家好今天我们';
        await Future<void>.delayed(const Duration(milliseconds: 85));
        await flushAsrMicrotasks();
        expect(translator.calls, 2);
        expect(translator.lastTexts.last, 'Hello everyone today we');
        expect(controller.activeFrame.value.secondary, '大家好今天我们');

        // Final event matching the already-translated partial reuses it (0 API calls).
        child.emitFinal(
          epoch: 1,
          seq: 3,
          sentenceId: 10,
          text: 'Hello everyone today we',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 2);
        expect(controller.activeFrame.value.secondary, '大家好今天我们');

        // Starting a new sentence cancels pending and resets translation cleanly.
        final secondGate = Completer<String?>();
        translator.pendingCompleter = secondGate;
        child.emitPartial(
          epoch: 1,
          seq: 4,
          sentenceId: 11,
          text: 'Next topic please',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 3);
        expect(controller.activeFrame.value.secondary, isEmpty);

        // Final matching the in-flight partial promotes it without re-sending.
        child.emitFinal(
          epoch: 1,
          seq: 5,
          sentenceId: 11,
          text: 'Next topic please',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 3);
        secondGate.complete('下一个话题');
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, 'Next topic please');
        expect(controller.activeFrame.value.secondary, '下一个话题');

        // Toggling translate off then on re-translates the currently visible sentence.
        controller.setTranslateEnabled(false);
        expect(controller.activeFrame.value.secondary, isEmpty);
        translator.nextReply = '下一个话题请';
        controller.setTranslateEnabled(true);
        await flushAsrMicrotasks();
        expect(translator.calls, 4);
        expect(controller.activeFrame.value.secondary, '下一个话题请');
      },
    );

    test(
      'passes detected lang (e.g. yue), media title, recent context, and partial prefix hint',
      () async {
        final manager = FakePluginManager(
          installedValue: true,
          gpuInstalledValue: true,
        );
        final child = FakeAsrChildProcess(id: 4003);
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async => child,
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final translator = _FakeSubtitleTranslator();
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: true,
          bilingual: true,
          defaultLanguage: 'auto',
          partialTranslateInterval: const Duration(milliseconds: 20),
        );
        addTearDown(() {
          controller.dispose();
          translator.dispose();
          manager.dispose();
        });
        final owner = Object();
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
          language: 'auto',
        );
        await flushAsrMicrotasks();
        child.emitReady(epoch: 1, backend: 'vulkan', deviceName: 'GPU');
        await flushAsrMicrotasks();
        controller.setMediaTitle('港片经典片段');

        // Pure-CJK Cantonese MUST be translated (not skipped as Mandarin) once
        // SenseVoice emits `lang: "yue"`.
        translator.nextReply = '麻烦帮我看一下';
        child.emitJson({
          'type': 'final',
          'epoch': 1,
          'seq': 1,
          'sentenceId': 1,
          'text': '唔该帮手睇下',
          'lang': 'yue',
        });
        await flushAsrMicrotasks();
        expect(translator.calls, 1);
        expect(translator.lastSourceLangs.last, 'yue');
        expect(translator.lastContexts.last?.mediaTitle, '港片经典片段');
        expect(controller.activeFrame.value.secondary, '麻烦帮我看一下');

        // Next sentence carries previous finalized pair as context.
        translator.nextReply = '好的我知道了';
        child.emitJson({
          'type': 'partial',
          'epoch': 1,
          'seq': 2,
          'sentenceId': 2,
          'text': '好啦我知啦',
          'lang': 'yue',
        });
        await flushAsrMicrotasks();
        expect(translator.calls, 2);
        expect(translator.lastContexts.last?.recentPairs, [
          (source: '唔该帮手睇下', target: '麻烦帮我看一下'),
        ]);

        // Growing partial of same sentence supplies previousPartialTarget hint.
        translator.nextReply = '好的我知道了马上来';
        await Future<void>.delayed(const Duration(milliseconds: 30));
        child.emitJson({
          'type': 'partial',
          'epoch': 1,
          'seq': 3,
          'sentenceId': 2,
          'text': '好啦我知啦即刻过嚟',
          'lang': 'yue',
        });
        await flushAsrMicrotasks();
        expect(translator.calls, 3);
        expect(translator.lastContexts.last?.previousPartialTarget, '好的我知道了');
      },
    );

    test(
      'lookahead mode schedules single-shot pre-translation, keeps paused/muted cues, and resets cleanly on seek',
      () async {
        final manager = FakePluginManager(gpuInstalledValue: true);
        final translator = _FakeSubtitleTranslator();
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 910 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: true,
          bilingual: true,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        controller.setMediaTitle('English Tech Talk');
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/audio.m4s',
            backupUrl: 'https://cdn2.example/audio.m4s',
            referer: 'https://www.bilibili.com/',
            userAgent: 'TestUA',
            positionMs: 0,
            isPgc: false,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        final child = children.single;
        final start = jsonDecode(child.sentLines.first) as Map<String, dynamic>;
        expect(start['mode'], 'lookahead');
        expect(start['mediaUrl'], 'https://cdn.example/audio.m4s');
        expect(start['libmpvPath'], r'C:\app\libmpv-2.dll');
        expect(start['lookaheadMs'], 25000);

        child.emitReady(
          epoch: 1,
          backend: 'vulkan',
          deviceName: 'RTX 4050',
          mode: 'lookahead',
          capabilities: const ['lookahead'],
        );
        await flushAsrMicrotasks();
        expect(controller.isLookaheadActive, isTrue);

        translator.nextReply = '大家好';
        child.emitCue(
          epoch: 1,
          seq: 1,
          startMs: 1000,
          endMs: 4000,
          text: 'Hello everyone',
          lang: 'en',
        );
        child.emitCue(
          epoch: 1,
          seq: 2,
          startMs: 25000,
          endMs: 29000,
          text: 'Way ahead line',
          lang: 'en',
        );
        child.emitHorizon(epoch: 1, decodedMs: 24000, inferredMs: 29000);
        await flushAsrMicrotasks();
        // Only cue 1 (within 15s) was translated, single call.
        expect(translator.calls, 1);
        expect(translator.lastTexts, ['Hello everyone']);

        // Muted/paused must NOT replace lookahead captions with muted hint.
        controller.syncSession(
          owner: owner,
          playing: false,
          muted: true,
          volume: 0,
          pipActive: false,
        );
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 1500),
          paused: true,
        );
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.primary, 'Hello everyone');
        expect(controller.activeFrame.value.secondary, '大家好');
        expect(controller.lookaheadBufferedAheadMs, 27500);

        // Explicit seek bumps epoch and drops stale cues.
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 45000),
          paused: false,
          explicitSeek: true,
        );
        await flushAsrMicrotasks();
        final seekCmd = jsonDecode(child.sentLines.last) as Map<String, dynamic>;
        expect(seekCmd['type'], 'seek');
        expect(seekCmd['positionMs'], 45000);
        expect(seekCmd['epoch'], 2);
        expect(controller.activeFrame.value.isEmpty, isTrue);

        // Stale epoch 1 cue ignored.
        child.emitCue(
          epoch: 1,
          seq: 99,
          startMs: 45000,
          endMs: 48000,
          text: 'Stale cue',
          lang: 'en',
        );
        await flushAsrMicrotasks();
        expect(controller.activeFrame.value.isEmpty, isTrue);
      },
    );

    test(
      'lookahead falls back automatically to WASAPI on missing capability or stream failure',
      () async {
        final manager = FakePluginManager(gpuInstalledValue: true);
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 950 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(mediaUrl: 'https://cdn.example/a.m4s'),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        expect(children, hasLength(1));

        // Simulate older sidecar without `lookahead` capability.
        children[0].emitReady(epoch: 1, backend: 'vulkan');
        await flushAsrMicrotasks();
        expect(children, hasLength(2));
        final fallbackStart =
            jsonDecode(children[1].sentLines.first) as Map<String, dynamic>;
        expect(fallbackStart.containsKey('mode'), isFalse);
        expect(controller.isLookaheadActive, isFalse);
        expect(controller.lookaheadFallbackReason, 'SIDECAR_NO_LOOKAHEAD');
        children[1].emitReady(epoch: 2, backend: 'vulkan');
        await flushAsrMicrotasks();
        expect(controller.phase, LocalAsrPhase.running);
      },
    );

    test(
      'lookahead error fallback and PGC exclusion stay on WASAPI',
      () async {
        final manager = FakePluginManager(gpuInstalledValue: true);
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 980 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        // PGC must never enter lookahead.
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/pgc.m4s',
            isPgc: true,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        final pgcStart =
            jsonDecode(children[0].sentLines.first) as Map<String, dynamic>;
        expect(pgcStart.containsKey('mode'), isFalse);
        await controller.disable(owner: owner);

        // Fatal LOOKAHEAD_OPEN_FAILED triggers clean WASAPI fallback.
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(mediaUrl: 'https://cdn.example/ugc.m4s'),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        children[1].emitReady(
          epoch: 2,
          backend: 'vulkan',
          mode: 'lookahead',
          capabilities: const ['lookahead'],
        );
        await flushAsrMicrotasks();
        children[1].emitError(
          code: 'LOOKAHEAD_OPEN_FAILED',
          epoch: 2,
          fatal: true,
        );
        await flushAsrMicrotasks();
        expect(children, hasLength(3));
        expect(controller.lookaheadFallbackReason, 'LOOKAHEAD_OPEN_FAILED');
        final thirdStart =
            jsonDecode(children[2].sentLines.first) as Map<String, dynamic>;
        expect(thirdStart.containsKey('mode'), isFalse);
      },
    );

    test(
      'lookahead segments mid-cue, adapts lookaheadMs dynamically, and handles backend fallback events',
      () async {
        final manager = FakePluginManager(gpuInstalledValue: true);
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 300 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final translator = _FakeSubtitleTranslator();
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: true,
          bilingual: false,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/audio.m4s',
            positionMs: 0,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.sensevoiceMultiVulkan,
        );
        await flushAsrMicrotasks();
        final child = children.single;
        child.emitReady(
          epoch: 1,
          backend: 'vulkan',
          deviceName: 'RTX 4050',
          mode: 'lookahead',
          capabilities: const ['lookahead'],
        );
        await flushAsrMicrotasks();

        // Single sentence with commas translated once; display cuts mid-cue without commas.
        translator.nextReply = '第一段中文，第二段中文，第三段中文！';
        child.emitCue(
          epoch: 1,
          seq: 1,
          startMs: 0,
          endMs: 6000,
          text: 'まず最初です、次の話です、最後です！',
          lang: 'ja',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 1);

        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 500),
          paused: false,
        );
        expect(controller.activeFrame.value.primary, '第一段中文');
        expect(controller.activeFrame.value.secondary, isEmpty);

        // Same cue.seq=1, advance smoothly (no implicit >3.5s jump) -> activeFrame must update.
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 2500),
          paused: false,
        );
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 4500),
          paused: false,
        );
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 5500),
          paused: false,
        );
        expect(controller.activeFrame.value.primary, '第三段中文');
        expect(controller.activeFrame.value.primary, isNot(contains('，')));

        // Rate 2.0 expands lookaheadMs immediately to 50000.
        controller.syncSession(
          owner: owner,
          playing: true,
          muted: false,
          volume: 80,
          pipActive: false,
          rate: 2.0,
        );
        await flushAsrMicrotasks();
        final expandCmd =
            jsonDecode(child.sentLines.last) as Map<String, dynamic>;
        expect(expandCmd['type'], 'playback');
        expect(expandCmd['lookaheadMs'], 50000);

        // Buffering shrinks immediately to 12000 (bypasses cooldown).
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 5600),
          paused: false,
          rate: 2.0,
          buffering: true,
        );
        await flushAsrMicrotasks();
        final shrinkCmd =
            jsonDecode(child.sentLines.last) as Map<String, dynamic>;
        expect(shrinkCmd['type'], 'playback');
        expect(shrinkCmd['lookaheadMs'], 12000);

        // Runtime backend fallback event updates UI truth honestly.
        child.emitJson({
          'type': 'backend',
          'epoch': 1,
          'backend': 'cpu',
          'deviceName': 'CPU Fallback',
        });
        await flushAsrMicrotasks();
        expect(controller.detectedBackend, 'cpu');
        expect(controller.isUsingCpuFallback, isTrue);
        expect(controller.deviceName, 'CPU Fallback');
      },
    );

    test(
      'Zipformer CPU enables lookahead on UGC VOD and falls back on legacy sidecar',
      () async {
        final manager = FakePluginManager(installedValue: true);
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 400 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final translator = _FakeSubtitleTranslator();
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          translator: translator,
          translateEnabled: true,
          bilingual: false,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/en.m4s',
            positionMs: 0,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.zipformerZhEnCpu,
        );
        await flushAsrMicrotasks();
        final start =
            jsonDecode(children.first.sentLines.first) as Map<String, dynamic>;
        expect(start['mode'], 'lookahead');
        expect(start['lookaheadMs'], 20000);
        expect(start.containsKey('stripPunctuation'), isFalse);

        // Older kirami-asr.exe without capabilities falls back seamlessly.
        children.first.emitReady(epoch: 1, backend: 'cpu');
        await flushAsrMicrotasks();
        expect(children, hasLength(2));
        expect(controller.lookaheadFallbackReason, 'SIDECAR_NO_LOOKAHEAD');
        final fbStart =
            jsonDecode(children[1].sentLines.first) as Map<String, dynamic>;
        expect(fbStart.containsKey('mode'), isFalse);

        // Modern kirami-asr.exe runs CPU lookahead and pre-translates.
        await controller.disable(owner: owner);
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/en.m4s',
            positionMs: 0,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.zipformerZhEnCpu,
        );
        await flushAsrMicrotasks();
        children[2].emitReady(
          epoch: children[2].sentLines.isEmpty
              ? 1
              : (jsonDecode(children[2].sentLines.first)
                      as Map<String, dynamic>)['epoch']
                  as int,
          backend: 'cpu',
          mode: 'lookahead',
          capabilities: const ['lookahead'],
        );
        await flushAsrMicrotasks();
        expect(controller.isLookaheadActive, isTrue);
        translator.nextReply = '早上好';
        final activeEpoch =
            (jsonDecode(children[2].sentLines.first)
                    as Map<String, dynamic>)['epoch']
                as int;
        children[2].emitCue(
          epoch: activeEpoch,
          seq: 1,
          startMs: 500,
          endMs: 2500,
          text: 'Good morning',
        );
        await flushAsrMicrotasks();
        expect(translator.calls, 1);
        expect(translator.lastTexts.single, 'Good morning');
      },
    );

    test(
      'lookahead sends catch-up seek when playback drifted over 2.5s before ready',
      () async {
        final manager = FakePluginManager(installedValue: true);
        final children = <FakeAsrChildProcess>[];
        final sidecar = LocalAsrSidecar(
          processStarter: (_, _) async {
            final child = FakeAsrChildProcess(id: 500 + children.length);
            children.add(child);
            return child;
          },
          jobAttacher: (_) => FakeAsrJobHandle(),
        );
        final controller = LocalAsrController(
          manager: manager,
          sidecar: sidecar,
          libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
        );
        addTearDown(() {
          controller.dispose();
          manager.dispose();
        });
        final owner = Object();
        controller.setLookaheadSource(
          owner,
          const AsrLookaheadSource(
            mediaUrl: 'https://cdn.example/en.m4s',
            positionMs: 10000,
          ),
        );
        await controller.activate(
          owner: owner,
          targetPid: 42,
          profile: AsrProfileId.zipformerZhEnCpu,
        );
        await flushAsrMicrotasks();
        // Video advances 7s while ONNX loads before `ready`.
        controller.syncPlaybackPosition(
          owner: owner,
          position: const Duration(milliseconds: 17000),
          paused: false,
        );
        children.single.emitReady(
          epoch: 1,
          backend: 'cpu',
          mode: 'lookahead',
          capabilities: const ['lookahead'],
        );
        await flushAsrMicrotasks();
        final cmds = children.single.sentLines
            .map((line) => jsonDecode(line) as Map<String, dynamic>)
            .toList();
        final seekCmd = cmds.firstWhere((c) => c['type'] == 'seek');
        expect(seekCmd['epoch'], 2);
        expect(seekCmd['positionMs'], 17000);
        final playbackCmd = cmds.lastWhere((c) => c['type'] == 'playback');
        expect(playbackCmd['epoch'], 2);
        expect(playbackCmd['positionMs'], 17000);
      },
    );
  });
}

class _FakeSubtitleTranslator extends SubtitleTranslator {
  int calls = 0;
  int cancelCalls = 0;
  final List<String> lastTexts = [];
  final List<String> lastSourceLangs = [];
  final List<SubtitleTranslationContext?> lastContexts = [];
  String? nextReply;
  Completer<String?>? pendingCompleter;

  @override
  TranslatorStatusKind get status => TranslatorStatusKind.idle;

  @override
  String? get statusHint => null;

  @override
  bool get hasCredentials => true;

  @override
  bool get isCircuitOpen => false;

  @override
  void updateConfig({
    TranslatorProviderPreset? preset,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
  }) {}

  @override
  Future<String?> translateFinal({
    required String text,
    required String sourceLang,
    required int epoch,
    required int seq,
    SubtitleTranslationContext? context,
  }) async {
    calls++;
    lastTexts.add(text);
    lastSourceLangs.add(sourceLang);
    lastContexts.add(context);
    final pending = pendingCompleter;
    if (pending != null) {
      pendingCompleter = null;
      return pending.future;
    }
    return nextReply;
  }

  @override
  void cancelPending() {
    cancelCalls++;
  }

  @override
  void resetCircuitBreaker() {}
}
