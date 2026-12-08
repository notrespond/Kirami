import 'package:bilipure/core/player/super_resolution_renderer.dart';
import 'package:flutter_test/flutter_test.dart';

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
