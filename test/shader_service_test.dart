import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/player/shader_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() async {
    root = Directory(
      'build/test-shaders-${DateTime.now().microsecondsSinceEpoch}',
    ).absolute;
    await root.create(recursive: true);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  ShaderService buildService(
    Map<String, String> files, {
    Map<String, String>? hashes,
  }) {
    final manifest = <Map<String, String>>[];
    for (final entry in files.entries) {
      manifest.add({
        'file': entry.key,
        'source': 'test',
        'sha256':
            hashes?[entry.key] ??
            sha256.convert(utf8.encode(entry.value)).toString(),
      });
    }
    final assets = <String, String>{
      'assets/shaders/manifest.json': jsonEncode(manifest),
      for (final entry in files.entries)
        'assets/shaders/${entry.key}': entry.value,
    };
    return ShaderService(
      rootProvider: () async => root,
      assetLoader: (key) async {
        final value = assets[key];
        if (value == null) throw StateError('missing asset $key');
        return ByteData.sublistView(Uint8List.fromList(utf8.encode(value)));
      },
    );
  }

  test(
    'releases shaders under the writable root and verifies hashes',
    () async {
      final service = buildService({
        'video/FSR.glsl': '// FSR test',
        'anime/Restore.glsl': '// anime test',
      });
      await service.ensureInitialized();
      expect(service.initialized, isTrue);
      final fsr = service.pathFor('FSR.glsl');
      expect(fsr, isNotNull);
      expect(p.isWithin(root.path, fsr!), isTrue);
      expect(File(fsr).readAsStringSync(), '// FSR test');
      expect(
        File(p.join(root.path, 'shaders', 'anime', 'Restore.glsl'))
            .existsSync(),
        isTrue,
      );

      File(fsr).writeAsStringSync('corrupted');
      final second = buildService({
        'video/FSR.glsl': '// FSR test',
        'anime/Restore.glsl': '// anime test',
      });
      await second.ensureInitialized();
      expect(File(fsr).readAsStringSync(), '// FSR test');
    },
  );

  test('rejects a mismatched manifest hash', () async {
    final service = buildService(
      {'video/FSR.glsl': '// FSR test'},
      hashes: {'video/FSR.glsl': List.filled(64, '0').join()},
    );
    await expectLater(service.ensureInitialized(), throwsFormatException);
    expect(service.initialized, isFalse);
    expect(service.error, isNotNull);
  });

  test('rejects path traversal entries', () async {
    final service = buildService({'../evil.glsl': 'nope'});
    await expectLater(service.ensureInitialized(), throwsFormatException);
    expect(service.initialized, isFalse);
  });

  test('hot switch clears then appends each shader path separately', () {
    final commands = ShaderService.glslCommands(const [
      r'C:/data/shaders/anime/Anime4K_Restore_CNN_M.glsl',
      r'C:/data/shaders/anime/Anime4K_Upscale_CNN_x2_M.glsl',
    ]);
    expect(commands, [
      ['change-list', 'glsl-shaders', 'clr', ''],
      [
        'change-list',
        'glsl-shaders',
        'append',
        r'C:/data/shaders/anime/Anime4K_Restore_CNN_M.glsl',
      ],
      [
        'change-list',
        'glsl-shaders',
        'append',
        r'C:/data/shaders/anime/Anime4K_Upscale_CNN_x2_M.glsl',
      ],
    ]);
    // Windows drive-letter colons must survive: no semicolon-joined command.
    expect(
      commands.expand((command) => command).join(' '),
      isNot(contains(';')),
    );
  });

  test('routes anime tids and resolves auto profiles', () {
    expect(ShaderService.isAnimePartition(1), isTrue);
    expect(ShaderService.isAnimePartition(13), isTrue);
    expect(ShaderService.isAnimePartition(21), isFalse);
    expect(ShaderService.isAnimePartition(21, isBangumi: true), isTrue);
    expect(ShaderService.isAnimePartition(21, liveParentAreaId: 9), isTrue);
    expect(
      ShaderService.resolveProfile(UpscaleProfile.auto, 21),
      UpscaleProfile.videoFsr,
    );
    expect(
      ShaderService.resolveProfile(UpscaleProfile.auto, 13),
      UpscaleProfile.anime4k,
    );
    expect(
      ShaderService.resolveProfile(UpscaleProfile.videoCnn, 13),
      UpscaleProfile.videoCnn,
    );
    expect(
      ShaderService.chainFor(UpscaleProfile.off, ShaderTier.balanced),
      isEmpty,
    );
    expect(
      ShaderService.chainFor(UpscaleProfile.anime4k, ShaderTier.fast),
      containsAll([
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_M.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl',
      ]),
    );
    expect(
      ShaderService.chainFor(UpscaleProfile.anime4k, ShaderTier.balanced),
      containsAll([
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_VL.glsl',
        'Anime4K_Upscale_CNN_x2_VL.glsl',
      ]),
    );
    expect(
      ShaderService.chainFor(UpscaleProfile.anime4k, ShaderTier.ultra),
      containsAll([
        'Anime4K_Restore_CNN_VL.glsl',
        'Anime4K_AutoDownscalePre_x2.glsl',
        'Anime4K_AutoDownscalePre_x4.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl',
      ]),
    );
    expect(
      ShaderService.chainFor(UpscaleProfile.videoFsr, ShaderTier.ultra),
      containsAll(['FSR.glsl', 'CAS-scaled.glsl']),
    );
  });

  test('without a magnification target only CAS is mounted', () {
    expect(
      ShaderService.chainFor(
        UpscaleProfile.anime4k,
        ShaderTier.balanced,
        upscale: false,
      ),
      ['CAS-scaled.glsl'],
    );
    expect(
      ShaderService.chainFor(
        UpscaleProfile.videoFsr,
        ShaderTier.fast,
        upscale: false,
      ),
      ['CAS-scaled.glsl'],
    );
    expect(
      ShaderService.chainFor(
        UpscaleProfile.videoCnn,
        ShaderTier.ultra,
        upscale: false,
      ),
      ['CAS-scaled.glsl'],
    );
  });

  test('skips the heavy CNN chain when the source covers the viewport', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 1920,
      viewportHeight: 1080,
    );
    expect(plan.chain, ['CAS-scaled.glsl']);
    expect(plan.glslEnabled, isTrue);
    expect(plan.heavy, isFalse);
    expect(plan.upscaleSkipped, isTrue);
    expect(plan.casStrength, ShaderTier.balanced.casStrength);
    expect(plan.notice, contains('跳过放大着色器'));
  });

  test('keeps the selected heavy chain when the viewport is larger', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
    );
    expect(plan.chain, contains('Anime4K_Upscale_CNN_x2_VL.glsl'));
    expect(plan.heavy, isTrue);
    expect(plan.upscaleSkipped, isFalse);
  });

  test('auto on a 60fps source downgrades to light FSR + CAS fast', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.auto,
      tier: ShaderTier.ultra,
      tid: 21,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      sourceFps: 60,
    );
    expect(plan.profile, UpscaleProfile.videoFsr);
    expect(plan.tier, ShaderTier.fast);
    expect(plan.chain, ['FSR.glsl', 'CAS-scaled.glsl']);
    expect(plan.heavy, isFalse);
    expect(plan.notice, contains('高帧率'));
  });

  test('auto on a 30fps anime source keeps Anime4K', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.auto,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      sourceFps: 30,
    );
    expect(plan.profile, UpscaleProfile.anime4k);
    expect(plan.chain, contains('Anime4K_Restore_CNN_VL.glsl'));
  });

  test('RTX VSR suspends GLSL even when a profile is selected', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      rtxVsr: true,
    );
    expect(plan.glslEnabled, isFalse);
    expect(plan.chain, isEmpty);
    expect(plan.heavy, isFalse);
    expect(plan.notice, contains('RTX VSR'));
  });

  test('off never mounts a chain', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.off,
      tier: ShaderTier.ultra,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
    );
    expect(plan.glslEnabled, isFalse);
    expect(plan.chain, isEmpty);
  });

  test('auto on a live stream picks light FSR + CAS regardless of fps', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.auto,
      tier: ShaderTier.balanced,
      tid: 0,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      sourceFps: 30,
      isLive: true,
    );
    expect(plan.profile, UpscaleProfile.videoFsr);
    expect(plan.tier, ShaderTier.fast);
    expect(plan.chain, ['FSR.glsl', 'CAS-scaled.glsl']);
    expect(plan.heavy, isFalse);
    expect(plan.notice, contains('直播自动使用轻量 FSR + CAS'));
  });

  test('danmaku downgrades the default Anime4K tier to the M chain', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      danmakuVisible: true,
      tierExplicit: false,
    );
    expect(plan.tier, ShaderTier.fast);
    expect(plan.chain, contains('Anime4K_Restore_CNN_M.glsl'));
    expect(plan.chain, isNot(contains('Anime4K_Restore_CNN_VL.glsl')));
    expect(plan.notice, contains('弹幕开启'));
  });

  test('an explicit tier is never overridden by the danmaku rule', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 2560,
      viewportHeight: 1440,
      danmakuVisible: true,
      tierExplicit: true,
    );
    expect(plan.tier, ShaderTier.balanced);
    expect(plan.chain, contains('Anime4K_Restore_CNN_VL.glsl'));
    expect(plan.notice, isNull);
  });

  test('force upscale bypasses the viewport skip guard', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 1280,
      viewportHeight: 720,
      forceUpscale: true,
    );
    expect(plan.upscaleSkipped, isFalse);
    expect(plan.chain, contains('Anime4K_Upscale_CNN_x2_VL.glsl'));
    expect(plan.heavy, isTrue);
    expect(plan.notice, contains('强制超分已生效'));
  });

  test('force upscale keeps the selected chain at 60fps auto', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.auto,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 1280,
      viewportHeight: 720,
      sourceFps: 60,
      forceUpscale: true,
    );
    expect(plan.profile, UpscaleProfile.anime4k);
    expect(plan.tier, ShaderTier.balanced);
    expect(plan.chain, contains('Anime4K_Upscale_CNN_x2_VL.glsl'));
    expect(plan.notice, contains('强制超分已生效'));
  });

  test('force upscale does not apply the danmaku tier downgrade', () {
    final plan = ShaderService.plan(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      tid: 13,
      sourceWidth: 1920,
      sourceHeight: 1080,
      viewportWidth: 1280,
      viewportHeight: 720,
      danmakuVisible: true,
      tierExplicit: false,
      forceUpscale: true,
    );
    expect(plan.tier, ShaderTier.balanced);
    expect(plan.chain, contains('Anime4K_Upscale_CNN_x2_VL.glsl'));
  });
}
