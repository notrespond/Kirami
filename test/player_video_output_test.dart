import 'dart:async';
import 'dart:ui' show Rect;

import 'package:bilipure/core/player/player_video_output.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _DummyPlayer implements Player {
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVideoController implements VideoController {
  _FakeVideoController(this.player, this.configuration);

  @override
  final Player player;

  final VideoControllerConfiguration configuration;

  @override
  final ValueNotifier<PlatformVideoController?> notifier =
      ValueNotifier<PlatformVideoController?>(null);

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final ValueNotifier<int?> renderedTextureId = ValueNotifier<int?>(null);

  @override
  Future<void> setSize({int? width, int? height}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'PlayerVideoOutput serializes replaces and drops a superseded generation',
    () async {
      final events = <String>[];
      final created = <_FakeVideoController>[];
      final gates = <_FakeVideoController, Completer<void>>{};
      final player = _DummyPlayer();
      final output = PlayerVideoOutput(
        player,
        controllerFactory: (p, config) {
          events.add('attach:${config.width}x${config.height}');
          final controller = _FakeVideoController(p, config);
          created.add(controller);
          return controller;
        },
        captureCallbacks: (p, controller, before) async {
          final fake = controller as _FakeVideoController;
          return [
            () async {
              events.add('detach:${fake.configuration.width}x${fake.configuration.height}');
              final gate = gates[fake];
              if (gate != null) await gate.future;
            },
          ];
        },
      );

      final first = output.attach(width: 304, height: 171);
      expect(events, ['attach:304x171']);

      final gate = Completer<void>();
      gates[first as _FakeVideoController] = gate;
      final staleReplace = output.replace(width: 400, height: 225);
      await Future<void>.delayed(Duration.zero);
      // The first replace is currently blocked in detach; a newer request
      // must be queued behind it and supersede its attach step.
      final latestReplace = output.replace(width: 480, height: 270);
      await Future<void>.delayed(Duration.zero);
      // The queued replace must not attach while the previous detach is still
      // in flight.
      expect(events, ['attach:304x171', 'detach:304x171']);

      gate.complete();
      final staleBinding = await staleReplace;
      final latestBinding = await latestReplace;

      expect(staleBinding, isNull);
      expect(latestBinding, isNotNull);
      expect(latestBinding!.controller, same(created.last));
      expect(output.controller, same(latestBinding.controller));
      expect(output.isCurrentGeneration(latestBinding.generation), isTrue);
      expect(events, [
        'attach:304x171',
        'detach:304x171',
        'attach:480x270',
      ]);
      expect(created, hasLength(2));
    },
  );

  test(
    'PlayerVideoOutput detach supersedes a pending replace and never publishes it',
    () async {
      final events = <String>[];
      final created = <_FakeVideoController>[];
      final gates = <_FakeVideoController, Completer<void>>{};
      final player = _DummyPlayer();
      final output = PlayerVideoOutput(
        player,
        controllerFactory: (p, config) {
          events.add('attach:${config.width}x${config.height}');
          final controller = _FakeVideoController(p, config);
          created.add(controller);
          return controller;
        },
        captureCallbacks: (p, controller, before) async {
          final fake = controller as _FakeVideoController;
          return [
            () async {
              events.add('detach:${fake.configuration.width}x${fake.configuration.height}');
              final gate = gates[fake];
              if (gate != null) await gate.future;
            },
          ];
        },
      );

      final first = output.attach(width: 304, height: 171) as _FakeVideoController;
      final gate = Completer<void>();
      gates[first] = gate;
      final replace = output.replace(width: 400, height: 225);
      await Future<void>.delayed(Duration.zero);
      final detach = output.detach();
      await Future<void>.delayed(Duration.zero);

      gate.complete();
      expect(await replace, isNull);
      await detach;

      expect(output.attached, isFalse);
      expect(output.controller, isNull);
      expect(events, ['attach:304x171', 'detach:304x171']);
      expect(created, hasLength(1));
    },
  );
}
