import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

// An actual, deterministic video fixture: no API, cookies or CDN needed.
Future<File> _createVideo(Directory directory) async {
  // Generated 160x90, 5fps, 6s two-colour MJPEG/Matroska clip.
  final fixture = await File(
    'integration_test/support/embedded_video.mkv.gz.b64',
  ).readAsString();
  return File('${directory.path}/motion.mkv')
      .writeAsBytes(gzip.decode(base64Decode(fixture.trim())), flush: true);
}

Future<File> _createAudio(Directory directory) {
  const sampleRate = 8000;
  const dataSize = sampleRate * 6 * 2;
  final data = ByteData(44 + dataSize);
  data
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, data.lengthInBytes - 8, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666d7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, dataSize, Endian.little);
  return File('${directory.path}/audio.wav')
      .writeAsBytes(data.buffer.asUint8List());
}

class _RecordingShaderService extends ShaderService {
  final applications = <({String path, bool hardwareDecoding})>[];

  @override
  Future<void> applyDecoding(
    Player player, {
    required VideoOutputDriver outputDriver,
    required bool hardwareDecoding,
    bool upscaling = false,
    bool preferZeroCopy = false,
  }) async {
    final native = player.platform! as NativePlayer;
    applications.add((
      path: await native.getProperty('path'),
      hardwareDecoding: hardwareDecoding,
    ));
    await super.applyDecoding(
      player,
      outputDriver: outputDriver,
      hardwareDecoding: hardwareDecoding,
      upscaling: upscaling,
      preferZeroCopy: preferZeroCopy,
    );
  }
}

Future<List<dynamic>> _visibleWindows() async {
  final script = File('integration_test/support/visible_windows.ps1').absolute;
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    script.path,
    '-ProcessId',
    '$pid',
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode('${result.stdout}'.trim()) as List<dynamic>;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'decoding keeps video in the Flutter texture without extra windows',
    (tester) async {
      MediaKit.ensureInitialized();
      final directory = Directory(
        'build/embedded-video-test-${DateTime.now().microsecondsSinceEpoch}',
      ).absolute;
      await directory.create(recursive: true);
      final video = await _createVideo(directory);
      final player = Player();
      final controller = VideoController(player);
      final logs = <String>[];
      final logSubscription = player.stream.log.listen((log) {
        logs.add('${log.level} ${log.prefix}: ${log.text}');
      });
      final captureKey = GlobalKey();
      final native = player.platform! as NativePlayer;
      addTearDown(() async {
        await logSubscription.cancel();
        await player.dispose();
        await directory.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: captureKey,
              child: Video(controller: controller, controls: NoVideoControls),
            ),
          ),
        ),
      );
      Future<void> waitFor(bool Function() condition, String label) async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (!condition()) {
          if (DateTime.now().isAfter(deadline)) {
            fail(
              'Timed out: $label; position=${player.state.position}; '
              'texture=${controller.rect.value}; logs=${logs.join('\n')}',
            );
          }
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await waitFor(() => controller.id.value != null, 'texture creation');
      final windowsBefore = await _visibleWindows();
      expect(
        windowsBefore,
        isNotEmpty,
        reason: 'Flutter window must be visible',
      );
      final shaders = ShaderService();
      for (final driver in VideoOutputDriver.values) {
        await shaders.applyDecoding(
          player,
          outputDriver: driver,
          hardwareDecoding: false,
        );
        expect(
          await native.getProperty('vo'),
          'libmpv',
          reason: 'Neither legacy driver setting may override embedded output',
        );
        var rendered = false;
        final firstFrame = controller.waitUntilFirstFrameRendered.then((_) {
          rendered = true;
        });
        await player.open(Media(video.path));
        await waitFor(
          () =>
              rendered &&
              player.state.position > const Duration(milliseconds: 200),
          'decoded video frame and advancing position',
        );
        await firstFrame;
        expect(controller.rect.value?.size, const Size(160, 90));
        expect(
          await _visibleWindows(),
          unorderedEquals(windowsBefore),
          reason: 'Playback must not create a separate media_kit/mpv window',
        );

        // Runtime decoding changes must not detach the embedded output either.
        await shaders.applyDecoding(
          player,
          outputDriver: driver,
          hardwareDecoding: true,
        );
        expect(await native.getProperty('vo'), 'libmpv');
        expect(await _visibleWindows(), unorderedEquals(windowsBefore));
        await player.pause();
      }

      await tester.pump(const Duration(milliseconds: 100));
      const captureDirectory = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
      if (captureDirectory.isNotEmpty) {
        final boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(captureDirectory).create(recursive: true);
        await File('$captureDirectory/embedded-video.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets('PGC prepares decoding once per stream, before opening it', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp('pgc-decoding-');
    final shaderService = _RecordingShaderService();
    final session = AnimePlaybackSession(shaders: shaderService);
    addTearDown(() async {
      session.dispose();
      await PlayerEngine.release();
      await directory.delete(recursive: true);
    });
    final firstVideo = await _createVideo(directory);
    final secondVideo = await firstVideo.copy('${directory.path}/episode2.mkv');
    final audio = await _createAudio(directory);
    const settings = AppSettings(
      animeShaderEnabled: false,
      hardwareDecoding: false,
    );
    await tester.pumpWidget(const MaterialApp(home: SizedBox.expand()));

    Future<void> open(
      File video, {
      Duration startAt = Duration.zero,
      bool autoplay = true,
    }) async {
      var opened = false;
      Duration? firstReadyPosition;
      void rememberFirstFrame() {
        if (session.firstFrameReady) firstReadyPosition ??= session.position;
      }

      session.addListener(rememberFirstFrame);
      final load = session
          .loadBiliDash(
            PlaybackStreamInfo(
              quality: 80,
              qualities: const [],
              videos: [
                DashVideoStream(
                  id: 80,
                  baseUrl: video.path,
                  backupUrls: const [],
                  bandwidth: 0,
                  width: 160,
                  height: 90,
                  frameRate: '5',
                  codecs: 'mjpeg',
                ),
              ],
              audios: [
                DashAudioStream(
                  id: 1,
                  baseUrl: audio.path,
                  backupUrls: const [],
                  bandwidth: 0,
                  codecs: 'pcm_s16le',
                ),
              ],
            ),
            headers: const {},
            settings: settings,
            startAt: startAt,
            playWhenReady: autoplay,
          )
          .whenComplete(() => opened = true);
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (!opened ||
          !session.firstFrameReady ||
          session.position < startAt ||
          (autoplay && session.position <= startAt)) {
        expect(session.error, isNull);
        if (DateTime.now().isAfter(deadline)) {
          fail(
            'PGC did not start: opened=$opened, firstFrame=${session.firstFrameReady}, '
            'position=${session.position}, expected=${video.path}',
          );
        }
        await tester.pump(const Duration(milliseconds: 50));
      }
      await load;
      session.removeListener(rememberFirstFrame);
      if (autoplay) {
        expect(firstReadyPosition, isNotNull);
        expect(firstReadyPosition!, greaterThan(Duration.zero));
      }
    }

    await open(firstVideo);
    expect(shaderService.applications, [(path: '', hardwareDecoding: false)]);
    final native = PlayerEngine.player!.platform! as NativePlayer;
    expect(await native.getProperty('audio-codec-name'), 'pcm_s16le');
    expect(
      double.parse(await native.getProperty('demuxer-readahead-secs')),
      45,
    );

    final firstPath = await native.getProperty('path');
    await open(
      secondVideo,
      startAt: const Duration(seconds: 1),
      autoplay: false,
    );
    expect(session.playing, isFalse);
    expect(session.position, const Duration(seconds: 1));
    expect(shaderService.applications, [
      (path: '', hardwareDecoding: false),
      (path: firstPath, hardwareDecoding: false),
    ]);
    expect(
      await session.applySettings(settings.copyWith(hardwareDecoding: true)),
      isTrue,
    );
    expect(shaderService.applications, hasLength(3));
    expect(shaderService.applications.last.hardwareDecoding, isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
