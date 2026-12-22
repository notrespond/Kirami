import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Snapshot of one [VideoController] lifecycle owned by [PlayerVideoOutput].
class PlayerVideoOutputBinding {
  const PlayerVideoOutputBinding({
    required this.generation,
    required this.controller,
  });

  final int generation;
  final VideoController controller;
}

typedef PlayerVideoControllerFactory =
    VideoController Function(
      Player player,
      VideoControllerConfiguration configuration,
    );

typedef PlayerVideoOutputCapture =
    Future<List<Future<void> Function()>> Function(
      Player player,
      VideoController controller,
      int releaseCountBefore,
    );

/// Owns the lifecycle of the [VideoController] (and its native ANGLE/mpv
/// render context) attached to one long-lived [Player].
///
/// All attach/detach/replace operations are serialized through an internal
/// future queue and tagged with a monotonic [generation]. A stale operation
/// can never attach or detach a controller belonging to a newer generation,
/// and the native output manager guarantees the old render context is
/// released before a new one is created for the same mpv handle.
class PlayerVideoOutput {
  PlayerVideoOutput(
    this.player, {
    @visibleForTesting this.controllerFactory,
    @visibleForTesting this.captureCallbacks,
  });

  final Player player;
  @visibleForTesting
  final PlayerVideoControllerFactory? controllerFactory;
  @visibleForTesting
  final PlayerVideoOutputCapture? captureCallbacks;

  VideoController? _controller;
  Future<List<Future<void> Function()>>? _captureFuture;
  Future<void> _tail = Future<void>.value();
  int _generation = 0;

  VideoController? get controller => _controller;
  bool get attached => _controller != null;
  int get generation => _generation;

  bool isCurrentGeneration(int generation) => generation == _generation;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _tail;
    _tail = () async {
      try {
        await previous;
      } catch (error) {
        // Previous lifecycle operation already reported its error to its
        // caller; the queue must stay alive for subsequent operations.
        debugPrint('[video-output] previous lifecycle operation failed: $error');
      }
      try {
        final value = await action();
        if (!completer.isCompleted) completer.complete(value);
      } catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    }();
    return completer.future;
  }

  /// Synchronous attach used during [Player] creation before async lifecycle
  /// work exists.
  VideoController attach({int? width, int? height}) {
    final existing = _controller;
    if (existing != null) return existing;
    _generation++;
    return _attachNow(width: width, height: height);
  }

  /// Serialized attach. Returns null when superseded by a newer lifecycle
  /// request before it could complete.
  Future<PlayerVideoOutputBinding?> attachAsync({int? width, int? height}) {
    final generation = ++_generation;
    return _enqueue(() async {
      if (generation != _generation) return null;
      final existing = _controller;
      if (existing != null) {
        return PlayerVideoOutputBinding(
          generation: generation,
          controller: existing,
        );
      }
      final created = _attachNow(width: width, height: height);
      return PlayerVideoOutputBinding(
        generation: generation,
        controller: created,
      );
    });
  }

  VideoController _attachNow({int? width, int? height}) {
    final native = player.platform;
    final release = native?.release;
    final before = release?.length ?? 0;
    final configuration = width != null && height != null
        ? VideoControllerConfiguration(width: width, height: height)
        : const VideoControllerConfiguration();
    final factory = controllerFactory;
    final controller = factory != null
        ? factory(player, configuration)
        : VideoController(player, configuration: configuration);
    _controller = controller;
    // media_kit_video defers NativeVideoController creation to a post-frame
    // callback. When we attach from a quiet UI state, make sure a frame is
    // scheduled so the controller initializes promptly instead of waiting for
    // an unrelated animation/repaint.
    try {
      SchedulerBinding.instance.scheduleFrame();
    } catch (error) {
      // No binding (pure Dart tests): VideoController still initializes on the
      // next real Flutter frame when one exists.
      if (!kReleaseMode) {
        debugPrint('[video-output] scheduleFrame unavailable: $error');
      }
    }
    _captureFuture = () async {
      final captureOverride = captureCallbacks;
      if (captureOverride != null) {
        return captureOverride(player, controller, before);
      }
      try {
        await controller.platform.future;
      } catch (error) {
        if (!kReleaseMode) {
          debugPrint('[video-output] controller init failed: $error');
        }
        return const <Future<void> Function()>[];
      }
      // VideoController registers the listener-cleanup release callback in a
      // microtask after completing platform.future; let it run before taking
      // the callback snapshot (two callbacks: NativeVideoController dispose +
      // id/rect listener cleanup).
      for (var i = 0; i < 4; i++) {
        final current = player.platform?.release.length ?? before;
        if (current >= before + 2) break;
        await Future<void>.microtask(() {});
      }
      final list = player.platform?.release;
      if (list == null || before < 0 || before > list.length) {
        return const <Future<void> Function()>[];
      }
      final callbacks = list.sublist(before).toList(growable: false);
      if (!kReleaseMode && callbacks.length != 2) {
        debugPrint(
          '[video-output] unexpected controller release callbacks: '
          '${callbacks.length}',
        );
      }
      return callbacks;
    }();
    return controller;
  }

  Future<void> _detachNow() async {
    final controller = _controller;
    if (controller == null) return;
    final capture = _captureFuture;
    _controller = null;
    _captureFuture = null;
    final callbacks = capture == null
        ? const <Future<void> Function()>[]
        : await capture;
    final release = player.platform?.release;
    final pending = <Future<void> Function()>[];
    for (final callback in callbacks.reversed) {
      if (release != null && !release.remove(callback)) continue;
      pending.add(callback);
    }
    for (final callback in pending) {
      try {
        await callback();
      } catch (error) {
        if (!kReleaseMode) {
          debugPrint('[video-output] controller detach failed: $error');
        }
      }
    }
  }

  /// Detaches and disposes the current VideoController without touching the
  /// underlying [Player]. Serialized after any queued operation; the request
  /// is superseded without work if a newer lifecycle request arrived first.
  Future<void> detach() {
    final generation = ++_generation;
    return _enqueue(() async {
      if (generation != _generation) return;
      await _detachNow();
    });
  }

  /// Replaces the current output with a fresh controller at [width] x [height].
  ///
  /// Returns null when superseded by a newer lifecycle request before this
  /// replacement could attach its controller.
  Future<PlayerVideoOutputBinding?> replace({int? width, int? height}) {
    final generation = ++_generation;
    return _enqueue(() async {
      if (generation != _generation) return null;
      await _detachNow();
      if (generation != _generation) return null;
      final created = _attachNow(width: width, height: height);
      return PlayerVideoOutputBinding(
        generation: generation,
        controller: created,
      );
    });
  }

  void clear() {
    _controller = null;
    _captureFuture = null;
    _generation++;
  }
}
