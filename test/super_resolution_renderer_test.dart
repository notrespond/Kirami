import 'dart:ui' show Rect;

import 'package:bilipure/core/player/super_resolution_renderer.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _DummyPlayer implements Player {
  @override
  PlatformPlayer? get platform => null;

  @override
  Future<int> get handle => Future<int>.error(UnimplementedError());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVideoController implements VideoController {
  @override
  final Player player = _DummyPlayer();

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final ValueNotifier<int?> renderedTextureId = ValueNotifier<int?>(null);

  final List<({int? width, int? height})> setSizeCalls =
      <({int? width, int? height})>[];

  @override
  Future<void> setSize({int? width, int? height}) async {
    setSizeCalls.add((width: width, height: height));
    if (width != null && height != null) {
      rect.value = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    } else {
      rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('superResolutionTargetSize', () {
    test('rejects missing source or viewport dimensions', () {
      expect(
        superResolutionTargetSize(
          sourceWidth: 0,
          sourceHeight: 720,
          viewportWidth: 1920,
          viewportHeight: 1080,
        ),
        isNull,
      );
      expect(
        superResolutionTargetSize(
          sourceWidth: 1280,
          sourceHeight: 720,
          viewportWidth: 0,
          viewportHeight: 1080,
        ),
        isNull,
      );
    });

    test('720p source at a 1080p viewport renders at the viewport size', () {
      final target = superResolutionTargetSize(
        sourceWidth: 1280,
        sourceHeight: 720,
        viewportWidth: 1920,
        viewportHeight: 1080,
      );
      expect(target?.width, 1920);
      expect(target?.height, 1080);
      expect(target!.width / target.height, closeTo(16 / 9, 0.001));
    });

    test('1080p source covers a 1440p physical viewport', () {
      final target = superResolutionTargetSize(
        sourceWidth: 1920,
        sourceHeight: 1080,
        viewportWidth: 2560,
        viewportHeight: 1440,
      );
      expect(target?.width, 2560);
      expect(target?.height, 1440);
    });

    test('a small window never allocates a 2560-wide texture', () {
      final target = superResolutionTargetSize(
        sourceWidth: 1920,
        sourceHeight: 1080,
        viewportWidth: 721,
        viewportHeight: 406,
      );
      expect(target, isNotNull);
      expect(target!.width, lessThanOrEqualTo(721));
      expect(target.height, lessThanOrEqualTo(406));
      expect(target.width, 720);
      expect(target.height, 404);
      expect(target.width.isEven, isTrue);
      expect(target.height.isEven, isTrue);
    });

    test('4K viewports are no longer hard-capped at 3840x2160', () {
      final target = superResolutionTargetSize(
        sourceWidth: 3840,
        sourceHeight: 2160,
        viewportWidth: 5120,
        viewportHeight: 2880,
      );
      expect(target?.width, 5120);
      expect(target?.height, 2880);
    });

    test('4K source in a 1080p viewport is downscaled to the window', () {
      final target = superResolutionTargetSize(
        sourceWidth: 3840,
        sourceHeight: 2160,
        viewportWidth: 1920,
        viewportHeight: 1080,
      );
      expect(target?.width, 1920);
      expect(target?.height, 1080);
    });

    test('portrait sources keep their aspect ratio inside the viewport', () {
      final target = superResolutionTargetSize(
        sourceWidth: 1080,
        sourceHeight: 1920,
        viewportWidth: 1080,
        viewportHeight: 1920,
      );
      expect(target?.width, 1080);
      expect(target?.height, 1920);
      expect(target!.width / target.height, closeTo(1080 / 1920, 0.001));
    });

    test('4:3 sources are contained instead of cropped to 16:9', () {
      final target = superResolutionTargetSize(
        sourceWidth: 1440,
        sourceHeight: 1080,
        viewportWidth: 1920,
        viewportHeight: 1080,
      );
      expect(target?.width, 1440);
      expect(target?.height, 1080);
    });
  });

  group('forcedSuperResolutionTargetSize', () {
    test('1080p is capped at 2560x1440 instead of 2880x1620', () {
      final target = forcedSuperResolutionTargetSize(
        sourceWidth: 1920,
        sourceHeight: 1080,
      );
      expect(target?.width, 2560);
      expect(target?.height, 1440);
    });

    test('720p supersamples to 1920x1080', () {
      final target = forcedSuperResolutionTargetSize(
        sourceWidth: 1280,
        sourceHeight: 720,
      );
      expect(target?.width, 1920);
      expect(target?.height, 1080);
      expect(target!.width.isEven, isTrue);
      expect(target.height.isEven, isTrue);
    });

    test('display size caps the target and preserves aspect ratio', () {
      final target = forcedSuperResolutionTargetSize(
        sourceWidth: 1920,
        sourceHeight: 1080,
        displayWidth: 1920,
        displayHeight: 1080,
      );
      expect(target?.width, 1920);
      expect(target?.height, 1080);
    });

    test('4K source stays within the 2560x1440 cap', () {
      final target = forcedSuperResolutionTargetSize(
        sourceWidth: 3840,
        sourceHeight: 2160,
      );
      expect(target?.width, 2560);
      expect(target?.height, 1440);
    });

    test('rejects missing source dimensions', () {
      expect(
        forcedSuperResolutionTargetSize(sourceWidth: 0, sourceHeight: 1080),
        isNull,
      );
    });
  });

  group('PiP output size lock', () {
    test(
      'keeps the small PiP size after 1080p and 4K videoParams overrides',
      () async {
        final controller = _FakeVideoController();
        final corrections = <(int, int)>[];
        final renderer = SuperResolutionRenderer(
          videoController: controller,
          pipNativeSizeSetter: (width, height) async {
            corrections.add((width, height));
            controller.rect.value = Rect.fromLTWH(
              0,
              0,
              width.toDouble(),
              height.toDouble(),
            );
          },
        );

        renderer.suspendForPip();
        await renderer.applyPipSize(width: 378, height: 210);
        expect(controller.setSizeCalls, [(width: 378, height: 210)]);
        expect(corrections, isEmpty);

        // Standalone PiP: videoParams arrives after entering PiP and
        // media_kit's NativeVideoController resets the output to 1080p.
        renderer.update(enabled: false, sourceWidth: 1920, sourceHeight: 1080);
        controller.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
        await pumpEventQueue();
        expect(controller.rect.value, const Rect.fromLTWH(0, 0, 378, 210));
        expect(corrections, [(378, 210)]);

        // Quality switch during PiP: a 4K source must also be pulled back.
        renderer.update(enabled: false, sourceWidth: 3840, sourceHeight: 2160);
        controller.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
        await pumpEventQueue();
        expect(controller.rect.value, const Rect.fromLTWH(0, 0, 378, 210));
        expect(corrections, [(378, 210), (378, 210)]);

        // Repeated apply/update calls with an already-correct output are no-ops
        // (equality guard prevents redundant Resize loops).
        final setSizeCount = controller.setSizeCalls.length;
        final correctionCount = corrections.length;
        controller.rect.value = const Rect.fromLTWH(0, 0, 378, 210);
        await renderer.applyPipSize(width: 378, height: 210);
        renderer.update(enabled: false, sourceWidth: 3840, sourceHeight: 2160);
        await pumpEventQueue();
        expect(controller.setSizeCalls.length, setSizeCount);
        expect(corrections.length, correctionCount);
        renderer.dispose();
      },
    );

    test('does not retry the same mismatched output in a loop', () async {
      final controller = _FakeVideoController();
      var corrections = 0;
      final renderer = SuperResolutionRenderer(
        videoController: controller,
        pipNativeSizeSetter: (width, height) async {
          corrections++;
          // Leave the mismatched rect in place to simulate a no-op/failed
          // native correction; the renderer must not keep re-issuing Resize.
        },
      );

      renderer.suspendForPip();
      await renderer.applyPipSize(width: 378, height: 210);
      renderer.update(enabled: false, sourceWidth: 1920, sourceHeight: 1080);
      controller.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
      await pumpEventQueue();
      expect(corrections, 1);

      // Repeated notifications for the same unchanged source/mismatch must
      // not trigger another Resize attempt.
      renderer.update(enabled: false, sourceWidth: 1920, sourceHeight: 1080);
      await pumpEventQueue();
      expect(corrections, 1);
      renderer.dispose();
    });
  });

  group('shouldUseUpscaleShaders', () {
    test('skips heavy upscaling when source and viewport match', () {
      expect(
        shouldUseUpscaleShaders(
          sourceWidth: 1920,
          sourceHeight: 1080,
          viewportWidth: 1920,
          viewportHeight: 1080,
        ),
        isFalse,
      );
    });

    test(
      'skips heavy upscaling for a high-resolution source in a small window',
      () {
        expect(
          shouldUseUpscaleShaders(
            sourceWidth: 1920,
            sourceHeight: 1080,
            viewportWidth: 721,
            viewportHeight: 406,
          ),
          isFalse,
        );
      },
    );

    test('requests upscaling when the viewport is clearly larger', () {
      expect(
        shouldUseUpscaleShaders(
          sourceWidth: 1920,
          sourceHeight: 1080,
          viewportWidth: 2560,
          viewportHeight: 1440,
        ),
        isTrue,
      );
    });

    test('tolerates small rounding differences around source size', () {
      expect(
        shouldUseUpscaleShaders(
          sourceWidth: 1920,
          sourceHeight: 1080,
          viewportWidth: 1970,
          viewportHeight: 1108,
        ),
        isFalse,
      );
    });

    test('keeps the full chain when dimensions are unknown', () {
      expect(
        shouldUseUpscaleShaders(
          sourceWidth: 0,
          sourceHeight: 0,
          viewportWidth: 1920,
          viewportHeight: 1080,
        ),
        isTrue,
      );
    });
  });
}
