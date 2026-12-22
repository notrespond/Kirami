import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kReleaseMode, visibleForTesting;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import '../../models/app_settings.dart';
import '../../utils/first_frame_profiler.dart';
import '../storage/app_storage.dart';
import 'super_resolution_renderer.dart';

enum UpscaleProfile { off, auto, anime4k, videoFsr, videoCnn }

enum ShaderTier { fast, balanced, ultra }

extension ShaderTierInfo on ShaderTier {
  String get label => switch (this) {
    ShaderTier.fast => '效率',
    ShaderTier.balanced => '均衡',
    ShaderTier.ultra => '极致',
  };

  double get casStrength => switch (this) {
    ShaderTier.fast => 0.38,
    ShaderTier.balanced => 0.68,
    ShaderTier.ultra => 0.95,
  };

  String get description => switch (this) {
    ShaderTier.fast => '效率 M 链 · CAS 0.38 · GPU 压力最低',
    ShaderTier.balanced => '均衡 VL 链 · CAS 0.68',
    ShaderTier.ultra => '极致 A+A 双重建 · CAS 0.95',
  };
}

extension UpscaleProfileLabel on UpscaleProfile {
  String get label => switch (this) {
    UpscaleProfile.off => '关闭增强',
    UpscaleProfile.auto => '自动识别',
    UpscaleProfile.anime4k => 'Anime4K 动漫',
    UpscaleProfile.videoFsr => 'FSR + CAS',
    UpscaleProfile.videoCnn => 'FSRCNNX 神经网络',
  };
}

typedef ShaderAssetLoader = Future<ByteData> Function(String key);
typedef ShaderRootProvider = Future<Directory> Function();

/// The chain that will actually be mounted for the current source and
/// viewport, plus the reason it was shortened (if any).
class ShaderPlan {
  const ShaderPlan({
    required this.profile,
    required this.tier,
    required this.chain,
    required this.glslEnabled,
    required this.heavy,
    required this.upscaleSkipped,
    required this.casStrength,
    this.notice,
  });

  /// Effective profile after resolving [UpscaleProfile.auto] and the 60fps
  /// auto-light rule.
  final UpscaleProfile profile;
  final ShaderTier tier;

  /// Shader file names, including the synthetic `CAS-scaled.glsl` marker.
  final List<String> chain;

  /// Whether a GLSL chain is mounted. False for off and RTX VSR.
  final bool glslEnabled;

  /// Whether the chain contains an expensive CNN pass. Used by the frame-drop
  /// monitor; CAS-only and FSR+CAS are intentionally not heavy.
  final bool heavy;

  /// True when a 2x/CNN upscale was skipped because the source already covers
  /// the viewport.
  final bool upscaleSkipped;

  /// CAS sharpening strength; 0 when the chain has no CAS pass.
  final double casStrength;

  /// User-facing one-line explanation for the shader menu.
  final String? notice;
}

/// Result of [ShaderService.apply].
class ShaderApplication {
  const ShaderApplication({required this.files, required this.plan});

  final List<String> files;
  final ShaderPlan plan;
}

class ShaderService {
  ShaderService({
    ShaderAssetLoader? assetLoader,
    ShaderRootProvider? rootProvider,
  }) : _assetLoader = assetLoader ?? rootBundle.load,
       _rootProvider = rootProvider ?? AppStorage.resolveRoot;

  /// One queue and one extracted-shader cache shared by the Bilibili player,
  /// live player and anime player, so concurrent page transitions cannot
  /// interleave `glsl-shaders` commands on the shared mpv instance.
  static final ShaderService shared = ShaderService();

  static const _manifestAsset = 'assets/shaders/manifest.json';
  static const _ioRetryDelays = <Duration>[
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
    Duration(milliseconds: 300),
  ];
  static const _animeTids = {
    1,
    24,
    25,
    47,
    210,
    86,
    253,
    13,
    32,
    33,
    51,
    152,
    167,
    153,
    168,
    169,
    195,
  };

  final ShaderAssetLoader _assetLoader;
  final ShaderRootProvider _rootProvider;
  final Map<String, String> _paths = {};
  Future<void> _applyTail = Future.value();
  Future<void>? _initializing;
  String? _error;
  String? _rootPath;
  bool _forceCopyHwdec = false;

  bool get initialized => _paths.isNotEmpty;

  /// Whether the zero-copy hardware-decoding probe failed for this app
  /// session. Once set, every chain uses `hwdec=auto-copy` so the GLSL passes
  /// keep working instead of silently falling back to software decoding.
  bool get forceCopyHwdec => _forceCopyHwdec;

  /// Records a failed zero-copy probe. Idempotent so repeated stream switches
  /// do not spam the log or rebuild the decoder more than once.
  void markCopyFallback(String reason) {
    if (_forceCopyHwdec) return;
    _forceCopyHwdec = true;
    if (!kReleaseMode) {
      debugPrint('[shader] zero-copy hwdec fallback -> auto-copy: $reason');
    }
  }

  String? get error => _error;
  String? pathFor(String name) => _paths[name];

  static bool isAnimePartition(
    int tid, {
    bool isBangumi = false,
    int? liveParentAreaId,
  }) {
    if (isBangumi) return true;
    if (liveParentAreaId == 9) return true;
    return _animeTids.contains(tid);
  }

  static UpscaleProfile resolveProfile(
    UpscaleProfile profile,
    int tid, {
    bool isBangumi = false,
    int? liveParentAreaId,
  }) {
    if (profile != UpscaleProfile.auto) return profile;
    return isAnimePartition(
          tid,
          isBangumi: isBangumi,
          liveParentAreaId: liveParentAreaId,
        )
        ? UpscaleProfile.anime4k
        : UpscaleProfile.videoFsr;
  }

  static List<String> chainFor(
    UpscaleProfile profile,
    ShaderTier tier, {
    bool upscale = true,
  }) {
    if (profile == UpscaleProfile.off) return const [];
    // No magnification target: keep only the cheap CAS sharpening pass.
    if (!upscale) return const ['CAS-scaled.glsl'];
    return switch (profile) {
      UpscaleProfile.off => const [],
      UpscaleProfile.auto => const [],
      UpscaleProfile.anime4k => switch (tier) {
        ShaderTier.fast => const [
          'Anime4K_Clamp_Highlights.glsl',
          'Anime4K_Restore_CNN_M.glsl',
          'Anime4K_Upscale_CNN_x2_M.glsl',
        ],
        ShaderTier.balanced => const [
          'Anime4K_Clamp_Highlights.glsl',
          'Anime4K_Restore_CNN_VL.glsl',
          'Anime4K_Upscale_CNN_x2_VL.glsl',
        ],
        ShaderTier.ultra => const [
          'Anime4K_Clamp_Highlights.glsl',
          'Anime4K_Restore_CNN_VL.glsl',
          'Anime4K_Upscale_CNN_x2_VL.glsl',
          'Anime4K_Restore_CNN_M.glsl',
          'Anime4K_AutoDownscalePre_x2.glsl',
          'Anime4K_AutoDownscalePre_x4.glsl',
          'Anime4K_Upscale_CNN_x2_M.glsl',
        ],
      },
      UpscaleProfile.videoFsr => const ['FSR.glsl', 'CAS-scaled.glsl'],
      UpscaleProfile.videoCnn => switch (tier) {
        ShaderTier.fast => const ['FSRCNNX_x2_8-0-4-1.glsl'],
        ShaderTier.balanced => const ['FSRCNNX_x2_16-0-4-1.glsl'],
        ShaderTier.ultra => const [
          'FSRCNNX_x2_16-0-4-1.glsl',
          'CAS-scaled.glsl',
        ],
      },
    };
  }

  /// Resolves the effective chain for the current source, viewport and frame
  /// rate without touching mpv.
  ///
  /// Order matters:
  /// 1. RTX VSR owns the pipeline; GLSL is suspended so the two upscalers
  ///    never run at the same time.
  /// 2. `auto` on a 50fps+ source or any live stream uses the light FSR + CAS
  ///    fast tier instead of a heavy Anime4K/CNN chain.
  /// 3. Anime4K with visible danmaku drops to the M chain unless the user
  ///    explicitly selected a tier for this session.
  /// 4. When the source already covers the viewport, only CAS is mounted.
  static ShaderPlan plan({
    required UpscaleProfile profile,
    required ShaderTier tier,
    required int tid,
    bool isBangumi = false,
    int? liveParentAreaId,
    int sourceWidth = 0,
    int sourceHeight = 0,
    int viewportWidth = 0,
    int viewportHeight = 0,
    double sourceFps = 0,
    bool rtxVsr = false,
    bool forceUpscale = false,
    bool isLive = false,
    bool danmakuVisible = false,
    bool tierExplicit = true,
  }) {
    final effective = resolveProfile(
      profile,
      tid,
      isBangumi: isBangumi,
      liveParentAreaId: liveParentAreaId,
    );
    if (rtxVsr) {
      return ShaderPlan(
        profile: effective,
        tier: tier,
        chain: const [],
        glslEnabled: false,
        heavy: false,
        upscaleSkipped: false,
        casStrength: 0,
        notice: 'RTX VSR 已启用，GLSL 增强暂停',
      );
    }
    if (effective == UpscaleProfile.off) {
      return ShaderPlan(
        profile: effective,
        tier: tier,
        chain: const [],
        glslEnabled: false,
        heavy: false,
        upscaleSkipped: false,
        casStrength: 0,
      );
    }
    var chosenProfile = effective;
    var chosenTier = tier;
    final notices = <String>[];
    if (!forceUpscale &&
        profile == UpscaleProfile.auto &&
        (sourceFps >= 50 || isLive)) {
      chosenProfile = UpscaleProfile.videoFsr;
      chosenTier = ShaderTier.fast;
      notices.add(isLive ? '直播自动使用轻量 FSR + CAS' : '高帧率视频自动使用轻量 FSR + CAS');
    }
    if (!forceUpscale &&
        chosenProfile == UpscaleProfile.anime4k &&
        danmakuVisible &&
        !tierExplicit &&
        chosenTier != ShaderTier.fast) {
      // A dense comment layer competes with the two VL CNN passes. The default
      // tier is reduced to the M chain until the user explicitly picks a tier.
      chosenTier = ShaderTier.fast;
      notices.add('弹幕开启，已自动使用效率档');
    }
    final upscale =
        forceUpscale ||
        shouldUseUpscaleShaders(
          sourceWidth: sourceWidth,
          sourceHeight: sourceHeight,
          viewportWidth: viewportWidth,
          viewportHeight: viewportHeight,
        );
    final chain = chainFor(chosenProfile, chosenTier, upscale: upscale);
    if (!upscale) {
      notices.add('当前画质已高于视口分辨率，已跳过放大着色器');
    } else if (forceUpscale) {
      notices.add('强制超分已生效（超采样输出）');
    }
    final heavy = chain.any(
      (name) => name.startsWith('Anime4K_') || name.startsWith('FSRCNNX'),
    );
    final hasCas = chain.contains('CAS-scaled.glsl');
    final casStrength = !hasCas
        ? 0.0
        : chain.any((name) => name.startsWith('FSRCNNX'))
        ? 0.35
        : chosenTier.casStrength;
    return ShaderPlan(
      profile: chosenProfile,
      tier: chosenTier,
      chain: chain,
      glslEnabled: chain.isNotEmpty,
      heavy: heavy,
      upscaleSkipped: !upscale,
      casStrength: casStrength,
      notice: notices.isEmpty ? null : notices.join('；'),
    );
  }

  Future<void> ensureInitialized() {
    if (initialized) return Future.value();
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final manifest = jsonDecode(
        utf8.decode(_bytesOf(await _assetLoader(_manifestAsset))),
      );
      if (manifest is! List) {
        throw const FormatException('着色器清单格式无效');
      }
      final root = await _rootProvider();
      final rootPath = p.normalize(root.path);
      _rootPath = rootPath;
      for (final entry in manifest) {
        if (entry is! Map) throw const FormatException('着色器条目无效');
        final file = entry['file']?.toString() ?? '';
        final hash = entry['sha256']?.toString() ?? '';
        if (!_safeRelativePath(file) ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
          throw FormatException('着色器条目无效：$file');
        }
        final bytes = _bytesOf(await _assetLoader('assets/shaders/$file'));
        final actual = sha256.convert(bytes).toString();
        if (actual != hash) {
          throw FormatException('着色器校验失败：$file');
        }
        final target = File(
          p.joinAll([rootPath, 'shaders', ...file.split('/')]),
        );
        if (!p.isWithin(p.join(rootPath, 'shaders'), target.path)) {
          throw FormatException('着色器路径越界：$file');
        }
        final needsWrite = await _retryIo(
          () async => !await target.exists() || await _hashOf(target) != hash,
        );
        if (needsWrite) {
          await _retryIo(() async {
            await target.parent.create(recursive: true);
            await target.writeAsBytes(bytes, flush: true);
          });
        }
        _paths[p.basename(file)] = target.path.replaceAll('\\', '/');
      }
      if (_paths.length != manifest.length) {
        throw const FormatException('着色器清单存在重复文件');
      }
      _error = null;
    } catch (error) {
      _paths.clear();
      _error = '$error';
      rethrow;
    } finally {
      _initializing = null;
    }
  }

  /// Applies the shader chain through mpv's `change-list` command. Windows
  /// treats `;` inside `glsl-shaders` as a path separator, so the legacy
  /// semicolon-joined property can silently drop every shader.
  Future<ShaderApplication> apply(
    Player player, {
    required UpscaleProfile profile,
    required int tid,
    ShaderTier tier = ShaderTier.balanced,
    bool rtxVsr = false,
    bool hardwareDecoding = true,
    bool isBangumi = false,
    int? liveParentAreaId,
    int sourceWidth = 0,
    int sourceHeight = 0,
    int viewportWidth = 0,
    int viewportHeight = 0,
    double sourceFps = 0,
    bool preferZeroCopy = false,
    bool forceUpscale = false,
    bool isLive = false,
    bool danmakuVisible = false,
    bool tierExplicit = true,
  }) {
    final completer = Completer<ShaderApplication>();
    _applyTail = _applyTail.then((_) async {
      try {
        completer.complete(
          await _applyNow(
            player,
            profile: profile,
            tid: tid,
            tier: tier,
            rtxVsr: rtxVsr,
            hardwareDecoding: hardwareDecoding,
            isBangumi: isBangumi,
            liveParentAreaId: liveParentAreaId,
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            sourceFps: sourceFps,
            preferZeroCopy: preferZeroCopy,
            forceUpscale: forceUpscale,
            isLive: isLive,
            danmakuVisible: danmakuVisible,
            tierExplicit: tierExplicit,
          ),
        );
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<ShaderApplication> _applyNow(
    Player player, {
    required UpscaleProfile profile,
    required int tid,
    ShaderTier tier = ShaderTier.balanced,
    bool rtxVsr = false,
    bool hardwareDecoding = true,
    bool isBangumi = false,
    int? liveParentAreaId,
    int sourceWidth = 0,
    int sourceHeight = 0,
    int viewportWidth = 0,
    int viewportHeight = 0,
    double sourceFps = 0,
    bool preferZeroCopy = false,
    bool forceUpscale = false,
    bool isLive = false,
    bool danmakuVisible = false,
    bool tierExplicit = true,
  }) async {
    final native = player.platform;
    if (native is! NativePlayer) {
      throw UnsupportedError('当前播放后端不支持着色器');
    }
    final plan = ShaderService.plan(
      profile: profile,
      tid: tid,
      tier: tier,
      rtxVsr: rtxVsr,
      isBangumi: isBangumi,
      liveParentAreaId: liveParentAreaId,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      sourceFps: sourceFps,
      forceUpscale: forceUpscale,
      isLive: isLive,
      danmakuVisible: danmakuVisible,
      tierExplicit: tierExplicit,
    );
    final chain = plan.chain;
    final files = <String>[];
    if (chain.isNotEmpty) {
      await ensureInitialized();
      for (final name in chain) {
        if (name == 'CAS-scaled.glsl') {
          files.add(await _casShader(plan.casStrength));
          continue;
        }
        final path = _paths[name];
        if (path == null) throw StateError('着色器未释放：$name');
        files.add(path);
      }
    }
    for (final command in glslCommands(files)) {
      await native.command(command);
    }
    final enabled = files.isNotEmpty;
    // Do not force `rgba16hf`: some Windows ANGLE/GLES drivers (observed on
    // AMD) cannot render to it, and mpv then sets forced dumb mode, silently
    // disabling every custom GLSL pass while `glsl-shaders` still reports as
    // mounted. `auto` makes mpv probe rgba16f/rgba16hf/rgba16/rgb10_a2/rgba8
    // and use the first renderable format instead.
    await native.command(['set', 'fbo-format', 'auto']);
    // The GLSL chain performs the magnification; `ewa_lanczossharp` would add
    // a second, expensive scaler on top of it. `spline36` is a much cheaper
    // final scaler for the remaining fractional scale.
    await native.command(['set', 'scale', enabled ? 'spline36' : 'bilinear']);
    await native.command(['set', 'cscale', 'bilinear']);
    if (enabled) {
      // Never stack the expensive built-in deband/interpolation passes on top
      // of a GLSL chain.
      await native.command(['set', 'deband', 'no']);
      await native.command(['set', 'interpolation', 'no']);
    }
    // All three players opt into zero-copy by default; only a failed runtime
    // probe (or an explicit copy-back request) switches to `auto-copy`.
    final hwdec = !hardwareDecoding
        ? 'no'
        : !enabled
        ? 'auto-safe'
        : preferZeroCopy && !_forceCopyHwdec
        ? 'auto-safe'
        : 'auto-copy';
    final mounted = await native.getProperty('glsl-shaders');
    if (!kReleaseMode) {
      debugPrint(
        '[shader] profile=${plan.profile.name} tier=${plan.tier.name} '
        'names=${chain.join(' -> ')} chain=${files.length} '
        'mounted=${mounted.trim()} hwdec=$hwdec '
        'scale=${enabled ? 'spline36' : 'bilinear'} '
        'upscaleSkipped=${plan.upscaleSkipped} heavy=${plan.heavy}',
      );
    }
    if (files.isNotEmpty && mounted.trim().isEmpty) {
      throw StateError('着色器挂载校验失败：glsl-shaders 为空');
    }
    await native.command(['set', 'hwdec', hwdec]);
    await native.command([
      'set',
      'vf',
      rtxVsr ? 'd3d11vpp=scaling-mode=nvidia' : '',
    ]);
    return ShaderApplication(files: files, plan: plan);
  }

  Future<void> applyDecoding(
    Player player, {
    required VideoOutputDriver outputDriver,
    required bool hardwareDecoding,
    bool upscaling = false,
    bool preferZeroCopy = false,
  }) async {
    final native = player.platform;
    if (native is! NativePlayer) {
      throw UnsupportedError('当前播放后端不支持解码设置');
    }
    // VideoController renders through libmpv's Flutter texture. Standalone
    // gpu/gpu-next outputs bypass that texture and can create their own window.
    // Keep the legacy outputDriver argument for saved-setting compatibility.
    final profiler = FirstFrameProfiler.instance;
    await profiler.timeAsync(
      'shader.setVo',
      () => native.command(['set', 'vo', 'libmpv']),
    );
    // Keep zero-copy hardware decoding by default. `auto-copy` is only used
    // after the runtime probe proves that the GLSL path cannot use the native
    // frames (or that mpv fell back to dumb/software mode).
    final hwdec = !hardwareDecoding
        ? 'no'
        : preferZeroCopy && !_forceCopyHwdec
        ? 'auto-safe'
        : upscaling
        ? 'auto-copy'
        : 'auto-safe';
    await profiler.timeAsync(
      'shader.setHwdec',
      () => native.command(['set', 'hwdec', hwdec]),
    );
    if (!kReleaseMode) {
      debugPrint(
        '[shader] decoding vo=libmpv hwdec=$hwdec '
        'upscaling=$upscaling preferZeroCopy=$preferZeroCopy '
        'forceCopy=$_forceCopyHwdec',
      );
    }
  }

  /// Ordered `change-list` commands for a hot shader switch.
  ///
  /// Each shader is appended separately; joining them with `;`/`:` breaks on
  /// Windows drive-letter paths. The first command clears the previous chain.
  @visibleForTesting
  static List<List<String>> glslCommands(Iterable<String> files) => [
    ['change-list', 'glsl-shaders', 'clr', ''],
    for (final path in files) ['change-list', 'glsl-shaders', 'append', path],
  ];

  Future<String> _casShader(double strength) async {
    final base = _paths['CAS-scaled.glsl'];
    final root = _rootPath;
    if (base == null || root == null) {
      throw StateError('CAS 着色器尚未释放');
    }
    final value = strength.clamp(0.0, 1.0).toStringAsFixed(2);
    final shaderRoot = p.join(root, 'shaders');
    final target = File(
      p.join(shaderRoot, 'derived', 'CAS-scaled-$value.glsl'),
    );
    if (!p.isWithin(shaderRoot, target.path)) {
      throw const FormatException('CAS 派生着色器路径越界');
    }
    if (await _retryIo(target.exists)) {
      final current = await _retryIo(target.readAsString);
      if (current.contains('#define SHARPENING $value')) {
        return target.path.replaceAll('\\', '/');
      }
    }
    final source = await _retryIo(() => File(base).readAsString());
    final patched = source.replaceFirst(
      RegExp(r'#define\s+SHARPENING\s+[0-9.]+'),
      '#define SHARPENING $value',
    );
    if (patched == source) {
      throw const FormatException('CAS 着色器缺少 SHARPENING 参数');
    }
    await _retryIo(() async {
      await target.parent.create(recursive: true);
      await target.writeAsString(patched, flush: true);
    });
    return target.path.replaceAll('\\', '/');
  }

  /// Retries transient Windows file-system errors (access denied / sharing
  /// violations) that otherwise surface as `errno = 5` during shader release
  /// or CAS re-encoding.
  static Future<T> _retryIo<T>(Future<T> Function() action) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await action();
      } on FileSystemException catch (error) {
        if (attempt >= _ioRetryDelays.length) rethrow;
        debugPrint(
          '[shader] io retry ${attempt + 1}/${_ioRetryDelays.length}: $error',
        );
        await Future<void>.delayed(_ioRetryDelays[attempt]);
      }
    }
  }

  Future<String?> currentChain(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return null;
    return native.getProperty('glsl-shaders');
  }

  static bool _safeRelativePath(String value) {
    if (value.isEmpty || value.startsWith('/') || value.contains('\\')) {
      return false;
    }
    final parts = value.split('/');
    return parts.every(
      (part) => part.isNotEmpty && part != '..' && part != '.',
    );
  }

  static Future<String> _hashOf(File file) async =>
      sha256.convert(await file.readAsBytes()).toString();

  static Uint8List _bytesOf(ByteData data) =>
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}
