import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/asr/asr_error_messages.dart';
import '../../core/asr/asr_manifest.dart';
import '../../core/asr/asr_protocol.dart';
import '../../core/asr/local_asr_plugin_manager.dart';
import '../../core/asr/local_asr_subtitle_controller.dart';
import '../../core/asr/subtitle_translator.dart';
import '../../core/player/player_session.dart';
import '../../core/storage/storage_service.dart';
import '../../core/widgets/matte_popover.dart';
import '../../models/bili_subtitle.dart';
import '../../models/download_task.dart' show formatDownloadSpeed;
import 'bili_segmented_control.dart';
import 'kirami_danmaku_slider.dart';
import 'player_feedback.dart';

String _formatWholeMb(int bytes) {
  if (bytes < 1024 * 1024) return formatStorageBytes(bytes);
  return '${(bytes / (1024 * 1024)).round()} MB';
}

/// Shared CC menu panel for point-on-demand and live playback.
///
/// Keeps `关闭字幕` and both local realtime engine rows (`[CPU]` / `[GPU]`)
/// pinned above the divider while official Bilibili tracks (VOD only) scroll
/// independently with a bottom alpha fade when more rows lie below. Matte and
/// fade-only with no BackdropFilter, no ScaleTransition, and max w600.
class SubtitleMenuPanel extends StatefulWidget {
  const SubtitleMenuPanel({
    super.key,
    required this.videoSession,
    required this.localAsr,
    required this.pluginManager,
    required this.owner,
    required this.threads,
    required this.onClose,
    this.onFeedback,
    this.onLiveFontSizeChanged,
    this.onLiveBgOpacityChanged,
    this.playbackPaused,
    this.playbackSilenced,
  });

  final PlayerSession? videoSession;
  final LocalAsrController? localAsr;
  final LocalAsrPluginManager? pluginManager;
  final Object? owner;
  final int threads;
  final VoidCallback onClose;
  final PlayerFeedbackCallback? onFeedback;
  final ValueChanged<double>? onLiveFontSizeChanged;
  final ValueChanged<double>? onLiveBgOpacityChanged;
  final bool Function()? playbackPaused;
  final bool Function()? playbackSilenced;

  @override
  State<SubtitleMenuPanel> createState() => _SubtitleMenuPanelState();
}

class _SubtitleMenuPanelState extends State<SubtitleMenuPanel> {
  final _trackScrollCtrl = ScrollController();
  final _onlineScrollKey = GlobalKey();
  int _tab = 0;
  AsrProfileId? _guideProfile;
  AsrProfileId? _activateAfterInstallProfile;
  bool _trackCanScrollDown = false;

  @override
  void initState() {
    super.initState();
    widget.pluginManager?.addListener(_onPluginManagerChanged);
    _trackScrollCtrl.addListener(_syncTrackScrollFade);
  }

  @override
  void didUpdateWidget(covariant SubtitleMenuPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginManager != widget.pluginManager) {
      oldWidget.pluginManager?.removeListener(_onPluginManagerChanged);
      widget.pluginManager?.addListener(_onPluginManagerChanged);
    }
  }

  @override
  void dispose() {
    widget.pluginManager?.removeListener(_onPluginManagerChanged);
    _trackScrollCtrl.removeListener(_syncTrackScrollFade);
    _trackScrollCtrl.dispose();
    super.dispose();
  }

  void _syncTrackScrollFade() {
    if (!mounted) return;
    final canScrollDown = _trackScrollCtrl.hasClients &&
        _trackScrollCtrl.position.maxScrollExtent > 0.5 &&
        _trackScrollCtrl.position.pixels <
            _trackScrollCtrl.position.maxScrollExtent - 0.5;
    if (canScrollDown != _trackCanScrollDown) {
      setState(() => _trackCanScrollDown = canScrollDown);
    }
  }

  void _onPluginManagerChanged() {
    if (!mounted) return;
    final manager = widget.pluginManager;
    final pending = _activateAfterInstallProfile;
    if (manager == null || pending == null) return;
    final slot = manager.stateOf(pending);
    if (slot.installed) {
      _activateAfterInstallProfile = null;
      _guideProfile = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_activateProfile(pending));
      });
    } else if (!slot.busy && slot.hasError) {
      _activateAfterInstallProfile = null;
    }
  }

  static bool _sameTrack(BiliSubtitleTrack? a, BiliSubtitleTrack? b) =>
      a != null &&
      b != null &&
      a.lan == b.lan &&
      a.subtitleUrl == b.subtitleUrl;

  static String _baseLabel(BiliSubtitleTrack track) {
    final raw = track.lanDoc.trim().isNotEmpty ? track.lanDoc.trim() : track.lan;
    if (!track.isAi) return raw;
    final stripped = raw
        .replaceFirst(RegExp(r'\s*[\(（]AI[\)）]\s*$', caseSensitive: false), '')
        .trim();
    return stripped.isNotEmpty ? stripped : raw;
  }

  Future<void> _activateProfile(AsrProfileId profile) async {
    final manager = widget.pluginManager;
    final local = widget.localAsr;
    final owner = widget.owner;
    if (manager == null || local == null || owner == null) return;
    if (manager.isHydrating(profile)) await manager.ensureReady();
    if (!mounted || manager.isHydrating(profile)) return;
    if (!manager.isInstalled(profile)) {
      setState(() {
        _guideProfile = profile;
        _tab = 0;
      });
      return;
    }
    unawaited(widget.videoSession?.subtitles.selectPrimary(null, persist: false));
    unawaited(
      local.activate(
        owner: owner,
        threads: widget.threads,
        profile: profile,
        paused: widget.playbackPaused?.call() ?? false,
        silenced: widget.playbackSilenced?.call() ?? false,
      ),
    );
  }

  Future<void> _onTapProfileRow(AsrProfileId profile) async {
    final local = widget.localAsr;
    final manager = widget.pluginManager;
    final owner = widget.owner;
    if (local == null || manager == null || owner == null) return;
    if (manager.isHydrating(profile)) {
      await manager.ensureReady();
      if (!mounted) return;
    }
    final slot = manager.stateOf(profile);
    if (slot.busy || !slot.installed) {
      setState(() {
        _guideProfile = profile;
        _tab = 0;
      });
      return;
    }
    if (local.isProfileSelected(owner, profile)) {
      if (local.hasError) {
        unawaited(local.retry());
      } else {
        unawaited(local.disable(owner: owner));
        widget.onFeedback?.call(
          '已关闭${profile.trackLabel}',
          Icons.closed_caption_off_rounded,
        );
      }
      return;
    }
    await _activateProfile(profile);
    if (!mounted) return;
    widget.onFeedback?.call(profile.trackLabel, Icons.closed_caption_rounded);
  }

  void _selectOfficialPrimary(BiliSubtitleTrack? track) {
    final ctrl = widget.videoSession?.subtitles;
    final local = widget.localAsr;
    final owner = widget.owner;
    if (local != null && owner != null && local.isOwnerSelected(owner)) {
      unawaited(local.disable(owner: owner));
    }
    if (ctrl != null) {
      unawaited(ctrl.selectPrimary(track));
    }
    if (track == null) {
      widget.onFeedback?.call('已关闭字幕', Icons.closed_caption_off_rounded);
      widget.onClose();
    } else {
      widget.onFeedback?.call(
        '字幕：${track.displayLabel}',
        Icons.closed_caption_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final dividerH = snap(1.0);
    final dividerColor = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);
    final local = widget.localAsr;
    final manager = widget.pluginManager;
    final owner = widget.owner;
    final sources = <Listenable>[
      ?local,
      ?local?.translator,
      ?manager,
      ?widget.videoSession?.subtitles,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(sources),
      builder: (context, _) {
        final ctrl = widget.videoSession?.subtitles;
        final tracks = ctrl?.tracks ?? const <BiliSubtitleTrack>[];
        final primary = ctrl?.primaryTrack;
        final secondary = ctrl?.secondaryTrack;
        final canPair = primary != null && tracks.length >= 2;
        final showLocalRows = local != null && manager != null && owner != null;
        final localSelected = showLocalRows && local.isOwnerSelected(owner);
        final guideProfile = _guideProfile;
        final showGuide = _tab == 0 &&
            guideProfile != null &&
            manager != null &&
            !manager.isInstalled(guideProfile);
        final fontSize = ctrl?.fontSize ?? local?.fontSize ?? 18.0;
        final bgOpacity = ctrl?.bgOpacity ?? local?.bgOpacity ?? 0.65;
        return Container(
          key: const Key('subtitle-menu-panel'),
          width: 288,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.32),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.12),
              width: 1.5,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: PixelSnappedHeight(
              devicePixelRatio: dpr,
              child: Padding(
                padding: EdgeInsets.all(snap(6.0)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        snap(4),
                        snap(2),
                        snap(2),
                        snap(6),
                      ),
                      child: Row(
                        children: [
                          BiliSegmentedControl<int>(
                            values: const [0, 1],
                            selected: _tab,
                            label: (v) => v == 0 ? '字幕轨道' : '显示样式',
                            scrollable: false,
                            onSelected: (v) => setState(() {
                              _tab = v;
                              if (v == 1) _guideProfile = null;
                            }),
                          ),
                          if (ctrl?.loading == true) ...[
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: cs.primary,
                              ),
                            ),
                          ],
                          const Spacer(),
                          SizedBox(
                            width: snap(26),
                            height: snap(26),
                            child: IconButton(
                              tooltip: '关闭',
                              padding: EdgeInsets.zero,
                              iconSize: 15,
                              onPressed: widget.onClose,
                              icon: Icon(
                                Icons.close_rounded,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(height: dividerH, color: dividerColor),
                    Flexible(
                      child: _tab == 0
                          ? (showGuide
                                ? _buildDownloadGuide(
                                    cs,
                                    dark,
                                    dividerColor,
                                    guideProfile,
                                  )
                                : _buildTracksTab(
                                    cs: cs,
                                    dark: dark,
                                    dpr: dpr,
                                    dividerColor: dividerColor,
                                    tracks: tracks,
                                    primary: primary,
                                    secondary: secondary,
                                    canPair: canPair,
                                    loginRequiredForAi:
                                        ctrl?.loginRequiredForAi ?? false,
                                    error: ctrl?.error,
                                    localSelected: localSelected,
                                    showLocalRows: showLocalRows,
                                  ))
                          : _buildStyleTab(
                              cs: cs,
                              dark: dark,
                              fontSize: fontSize,
                              bgOpacity: bgOpacity,
                              hasSecondary: secondary != null,
                              onFontSize: (value) {
                                if (ctrl != null) {
                                  ctrl.setFontSize(value);
                                } else {
                                  local?.updatePreferences(fontSize: value);
                                  widget.onLiveFontSizeChanged?.call(value);
                                }
                              },
                              onBgOpacity: (value) {
                                if (ctrl != null) {
                                  ctrl.setBgOpacity(value);
                                } else {
                                  local?.updatePreferences(bgOpacity: value);
                                  widget.onLiveBgOpacityChanged?.call(value);
                                }
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDownloadGuide(
    ColorScheme cs,
    bool dark,
    Color dividerColor,
    AsrProfileId profile,
  ) {
    final manager = widget.pluginManager!;
    final slot = manager.stateOf(profile);
    final blocked = manager.isBlockedByOtherDownload(profile);
    final busy = slot.busy;
    final error = slot.error == null
        ? null
        : AsrErrorMessages.sanitizeUiMessage(slot.error);
    final progressPercent = (slot.progress * 100).round();
    final isGpu = profile.isGpu;
    final estBytes = manager.estimatedDownloadBytesFor(profile);
    final guideKey = isGpu
        ? const Key('subtitle-local-sensevoice-download-guide')
        : const Key('subtitle-local-live-download-guide');
    final desc = isGpu
        ? '中/英/日/韩/粤多语种 · Vulkan 加速，约 0.5 GB 显存'
        : '中英双语流式识别 · 纯 CPU 推理，不占显存';
    final phaseLabel = switch (slot.phase) {
      LocalAsrInstallPhase.hydrating => '正在检查本地组件…',
      LocalAsrInstallPhase.loadingManifest => '正在获取组件清单…',
      LocalAsrInstallPhase.downloading => '正在下载语音包…',
      LocalAsrInstallPhase.verifying => '正在校验下载文件…',
      LocalAsrInstallPhase.extracting => '正在解压语音包…',
      LocalAsrInstallPhase.installing => '正在安装语音包…',
      LocalAsrInstallPhase.corrupted => '文件不完整',
      LocalAsrInstallPhase.error => '安装失败',
      LocalAsrInstallPhase.installed => '已安装',
      LocalAsrInstallPhase.idle => '准备下载',
    };
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.closed_caption_rounded, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  profile.trackLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
              _ProfileBadge(profile: profile, dark: dark, selected: false),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            desc,
            style: TextStyle(
              fontSize: 11,
              height: 1.35,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            key: guideKey,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: dark
                  ? Colors.white.withValues(alpha: 0.04)
                  : Colors.black.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: dividerColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '预估下载：约 ${_formatWholeMb(estBytes)}',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  blocked
                      ? '另一档位语音包正在下载，请等待完成后再试。'
                      : '下载完成后按需运行，关闭字幕或离开播放页立即释放资源。',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (busy) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    phaseLabel,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ),
                Text(
                  '$progressPercent%',
                  key: const Key('subtitle-local-live-progress'),
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: slot.progress,
                minHeight: 4,
                backgroundColor: cs.onSurface.withValues(alpha: 0.12),
                color: cs.primary,
              ),
            ),
            if (slot.totalBytes > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${formatStorageBytes(slot.receivedBytes)} / ${formatStorageBytes(slot.totalBytes)}'
                  '${slot.phase == LocalAsrInstallPhase.downloading && slot.bytesPerSecond > 0 ? ' · ${formatDownloadSpeed(slot.bytesPerSecond)}' : ''}',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
          if (error != null && !blocked) ...[
            const SizedBox(height: 8),
            Text(
              error,
              key: const Key('subtitle-local-live-error'),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, height: 1.35, color: cs.error),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (busy)
                _SubtitleFooterAction(
                  key: const Key('subtitle-local-live-download-cancel'),
                  label: '取消下载',
                  onTap: () => manager.cancelInstall(profile: profile),
                )
              else ...[
                _SubtitleFooterAction(
                  key: const Key('subtitle-local-live-download-dismiss'),
                  label: '取消',
                  onTap: () => setState(() => _guideProfile = null),
                ),
                const SizedBox(width: 4),
                _GuideActionButton(
                  key: const Key('subtitle-local-live-download-confirm'),
                  label: error != null ? '重试' : '下载并启用',
                  onTap: blocked
                      ? null
                      : () {
                          _activateAfterInstallProfile = profile;
                          unawaited(manager.startInstall(profile: profile));
                        },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTracksTab({
    required ColorScheme cs,
    required bool dark,
    required double dpr,
    required Color dividerColor,
    required List<BiliSubtitleTrack> tracks,
    required BiliSubtitleTrack? primary,
    required BiliSubtitleTrack? secondary,
    required bool canPair,
    required bool loginRequiredForAi,
    required String? error,
    required bool localSelected,
    required bool showLocalRows,
  }) {
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final gap2 = snap(2.0);
    final dividerH = snap(1.0);
    final scrollThumb = dark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.18);
    final hasOnlineTracks = widget.videoSession != null && tracks.isNotEmpty;
    final gpuSelected = showLocalRows &&
        widget.localAsr!.isProfileSelected(
          widget.owner!,
          AsrProfileId.sensevoiceMultiVulkan,
        );
    final onlineScrollContent = KeyedSubtree(
      key: _onlineScrollKey,
      child: RawScrollbar(
        controller: _trackScrollCtrl,
        thickness: 3.5,
        radius: const Radius.circular(2),
        thumbColor: scrollThumb,
        child: SingleChildScrollView(
          key: const Key('subtitle-online-scroll'),
          controller: _trackScrollCtrl,
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(0, snap(4), 0, snap(10)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < tracks.length; i++) ...[
                if (i > 0) SizedBox(height: gap2),
                _SubtitleTrackRow(
                  key: ValueKey('subtitle-track-${tracks[i].lan}'),
                  label: _baseLabel(tracks[i]),
                  isAi: tracks[i].isAi,
                  isPrimary: _sameTrack(primary, tracks[i]),
                  isSecondary: _sameTrack(secondary, tracks[i]),
                  showSecondaryToggle:
                      canPair && !_sameTrack(primary, tracks[i]),
                  showPrimaryTag:
                      canPair && _sameTrack(primary, tracks[i]),
                  secondaryKey: ValueKey(
                    'subtitle-secondary-${tracks[i].lan}',
                  ),
                  dark: dark,
                  onSelectPrimary: () => _selectOfficialPrimary(tracks[i]),
                  onToggleSecondary: () {
                    final active = _sameTrack(secondary, tracks[i]);
                    unawaited(
                      widget.videoSession!.subtitles.selectSecondary(
                        active ? null : tracks[i],
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(0, snap(6), 0, snap(4)),
          child: Column(
            key: const Key('subtitle-fixed-tracks'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SubtitleTrackRow(
                key: const Key('subtitle-track-off'),
                label: '关闭字幕',
                isAi: false,
                isPrimary: primary == null && !localSelected,
                isSecondary: false,
                showSecondaryToggle: false,
                showPrimaryTag: false,
                dark: dark,
                onSelectPrimary: () => _selectOfficialPrimary(null),
              ),
              if (showLocalRows) ...[
                SizedBox(height: gap2),
                _LocalLiveTrackRow(
                  key: const Key('subtitle-track-local-live'),
                  profile: AsrProfileId.zipformerZhEnCpu,
                  localAsr: widget.localAsr!,
                  manager: widget.pluginManager!,
                  owner: widget.owner!,
                  dark: dark,
                  selected: widget.localAsr!.isProfileSelected(
                    widget.owner!,
                    AsrProfileId.zipformerZhEnCpu,
                  ),
                  onTap: () => unawaited(
                    _onTapProfileRow(AsrProfileId.zipformerZhEnCpu),
                  ),
                  onRetry: () => unawaited(widget.localAsr!.retry()),
                ),
                SizedBox(height: gap2),
                _LocalLiveTrackRow(
                  key: const Key('subtitle-track-local-sensevoice'),
                  profile: AsrProfileId.sensevoiceMultiVulkan,
                  localAsr: widget.localAsr!,
                  manager: widget.pluginManager!,
                  owner: widget.owner!,
                  dark: dark,
                  selected: gpuSelected,
                  onTap: () => unawaited(
                    _onTapProfileRow(AsrProfileId.sensevoiceMultiVulkan),
                  ),
                  onRetry: () => unawaited(widget.localAsr!.retry()),
                ),
                if (localSelected) ...[
                  SizedBox(height: snap(3)),
                  _LocalActiveSubPanel(
                    key: const Key('subtitle-local-subpanel'),
                    gpuSelected: gpuSelected,
                    localAsr: widget.localAsr!,
                    dark: dark,
                  ),
                ],
              ],
            ],
          ),
        ),
        if (hasOnlineTracks) ...[
          Container(
            key: const Key('subtitle-online-divider'),
            height: dividerH,
            margin: EdgeInsets.only(top: gap2),
            color: dividerColor,
          ),
          Flexible(
            child: RepaintBoundary(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: snap(176)),
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _syncTrackScrollFade();
                    });
                    return false;
                  },
                  // Skip offscreen ShaderMask saveLayer when all tracks fit;
                  // Windows ClearType text shimmers inside dstIn layers.
                  child: _trackCanScrollDown
                      ? ShaderMask(
                          key: const Key('subtitle-online-scroll-mask'),
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (bounds) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.78, 1.0],
                            colors: [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                          ).createShader(bounds),
                          child: onlineScrollContent,
                        )
                      : onlineScrollContent,
                ),
              ),
            ),
          ),
        ] else if (widget.videoSession != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Text(
              loginRequiredForAi
                  ? '登录后可加载 B 站 AI / CC 字幕'
                  : '当前视频暂无字幕',
              style: TextStyle(
                fontSize: 11,
                color: cs.onSurfaceVariant,
                height: 1.35,
              ),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
            child: Text(
              error,
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ),
        if (canPair && primary != null && widget.videoSession != null) ...[
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.fromLTRB(8, 6, 6, 2),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: dividerColor)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    secondary == null
                        ? '点行选主字幕 · 点右侧「副」叠加双语'
                        : '双语：${_baseLabel(primary)} + ${_baseLabel(secondary)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (secondary != null) ...[
                  const SizedBox(width: 6),
                  _SubtitleFooterAction(
                    key: const Key('subtitle-clear-secondary'),
                    label: '清除副轨',
                    onTap: () => unawaited(
                      widget.videoSession!.subtitles.selectSecondary(null),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStyleTab({
    required ColorScheme cs,
    required bool dark,
    required double fontSize,
    required double bgOpacity,
    required bool hasSecondary,
    required ValueChanged<double> onFontSize,
    required ValueChanged<double> onBgOpacity,
  }) {
    final clampedOpacity = bgOpacity.clamp(0.0, 0.9);
    final previewPrimarySize = (fontSize * 0.78).clamp(11.0, 16.0);
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: hasSecondary ? 64 : 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF141418),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.12),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: clampedOpacity),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '字幕预览效果',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: previewPrimarySize,
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                      shadows: clampedOpacity < 0.2
                          ? const [
                              Shadow(
                                color: Colors.black87,
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                  ),
                  if (hasSecondary)
                    Text(
                      'Subtitle preview',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: (previewPrimarySize * 0.82).clamp(9.5, 13.0),
                        height: 1.2,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '字号',
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
              const Spacer(),
              BiliSegmentedControl<double>(
                values: const [14.0, 18.0, 22.0],
                selected: fontSize,
                label: (v) => v <= 15 ? '小' : (v >= 20 ? '大' : '中'),
                scrollable: false,
                onSelected: onFontSize,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '背景不透明度',
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
              const Spacer(),
              Text(
                '${(clampedOpacity * 100).round()}%',
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          KiramiDanmakuSlider(
            value: clampedOpacity,
            min: 0.0,
            max: 0.9,
            onChanged: onBgOpacity,
          ),
        ],
      ),
    );
  }
}

class _ProfileBadge extends StatelessWidget {
  const _ProfileBadge({
    required this.profile,
    required this.dark,
    required this.selected,
  });

  final AsrProfileId profile;
  final bool dark;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tint = profile.isGpu
        ? (dark ? const Color(0xFF8CC7A1) : const Color(0xFF2E7D5B))
        : (dark ? const Color(0xFF9EB4CC) : const Color(0xFF4D647A));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: selected ? 0.22 : (dark ? 0.14 : 0.10)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        profile.badgeLabel,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          height: 1.2,
          color: tint,
        ),
      ),
    );
  }
}

class _LocalActiveSubPanel extends StatelessWidget {
  const _LocalActiveSubPanel({
    super.key,
    required this.gpuSelected,
    required this.localAsr,
    required this.dark,
  });

  final bool gpuSelected;
  final LocalAsrController localAsr;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final panelBg = dark
        ? Colors.white.withValues(alpha: 0.035)
        : Colors.black.withValues(alpha: 0.025);
    final innerDivider = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);
    final guideColor = cs.primary.withValues(alpha: dark ? 0.55 : 0.45);
    final dividerH = snap(1.0);

    return Padding(
      padding: EdgeInsets.fromLTRB(snap(2), snap(1), snap(2), snap(1)),
      child: PixelSnappedHeight(
        devicePixelRatio: dpr,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Container(
            color: panelBg,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(width: snap(2.5), color: guideColor),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    snap(10),
                    snap(2),
                    snap(8),
                    snap(2),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (gpuSelected) ...[
                        _SenseVoiceQuickBar(
                          key: const Key('subtitle-sensevoice-microbar'),
                          localAsr: localAsr,
                          dark: dark,
                        ),
                        Container(height: dividerH, color: innerDivider),
                      ] else if (localAsr.isLookaheadMode ||
                          localAsr.lookaheadFallbackReason != null) ...[
                        _CpuLookaheadStatusBar(
                          key: const Key('subtitle-cpu-lookahead-bar'),
                          localAsr: localAsr,
                          dark: dark,
                        ),
                        Container(height: dividerH, color: innerDivider),
                      ],
                      _LocalTranslationQuickBar(
                        key: const Key('subtitle-translate-microbar'),
                        localAsr: localAsr,
                        dark: dark,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalTranslationQuickBar extends StatelessWidget {
  const _LocalTranslationQuickBar({
    super.key,
    required this.localAsr,
    required this.dark,
  });

  final LocalAsrController localAsr;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final translator = localAsr.translator;
    final translateOn = localAsr.translateEnabled;
    final bilingualOn = localAsr.bilingual;

    String statusLabel = '实时翻译';
    Color statusColor = cs.onSurfaceVariant;
    if (translateOn && translator != null) {
      if (!translator.hasCredentials) {
        statusLabel = '需配置密钥';
        statusColor = dark ? const Color(0xFFE0B472) : const Color(0xFF996215);
      } else if (translator.statusHint != null &&
          translator.statusHint!.isNotEmpty) {
        statusLabel = translator.statusHint!;
        statusColor = translator.isCircuitOpen
            ? cs.error
            : (dark ? const Color(0xFFE0B472) : const Color(0xFF996215));
      } else if (translator.status == TranslatorStatusKind.translating) {
        statusLabel = '翻译中…';
        statusColor = cs.primary;
      }
    }

    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Expanded(
            child: Text(
              statusLabel,
              key: const Key('subtitle-translate-status'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: statusColor,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _QuickLangChip(
            key: const Key('subtitle-translate-toggle'),
            label: '显示译文',
            selected: translateOn,
            dark: dark,
            onTap: () => localAsr.setTranslateEnabled(!translateOn),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: Alignment.centerRight,
            child: translateOn
                ? Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: _QuickLangChip(
                      key: const Key('subtitle-bilingual-toggle'),
                      label: '双语对照',
                      selected: bilingualOn,
                      dark: dark,
                      onTap: () => localAsr.setBilingual(!bilingualOn),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _CpuLookaheadStatusBar extends StatelessWidget {
  const _CpuLookaheadStatusBar({
    super.key,
    required this.localAsr,
    required this.dark,
  });

  final LocalAsrController localAsr;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String bufferTag = '';
    if (localAsr.isLookaheadActive) {
      final aheadSec = (localAsr.lookaheadBufferedAheadMs / 1000).floor();
      if (localAsr.lookaheadEof) {
        bufferTag = ' · 已预读完';
      } else if (aheadSec > 0) {
        bufferTag = ' · +${aheadSec}s';
      } else {
        bufferTag = ' · 预读中';
      }
    } else if (localAsr.lookaheadFallbackReason != null) {
      bufferTag = ' · 实时';
    }
    final statusColor = dark ? const Color(0xFF9FB0C4) : const Color(0xFF475B73);
    return SizedBox(
      height: 24,
      child: Row(
        children: [
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Text(
              'CPU$bufferTag',
              key: const Key('subtitle-cpu-lookahead-status'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SenseVoiceQuickBar extends StatelessWidget {
  const _SenseVoiceQuickBar({
    super.key,
    required this.localAsr,
    required this.dark,
  });

  final LocalAsrController localAsr;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String backendLabel;
    final Color backendColor;
    if (localAsr.isUsingCpuFallback) {
      backendLabel = 'CPU 回退';
      backendColor = dark ? const Color(0xFFE0B472) : const Color(0xFF996215);
    } else if (!localAsr.preferGpu || localAsr.detectedBackend == 'cpu') {
      backendLabel = 'CPU';
      backendColor = cs.onSurfaceVariant;
    } else {
      backendLabel = 'Vulkan';
      backendColor = dark ? const Color(0xFF8CC7A1) : const Color(0xFF2E7D5B);
    }
    String bufferTag = '';
    if (localAsr.isLookaheadActive) {
      final aheadSec = (localAsr.lookaheadBufferedAheadMs / 1000).floor();
      if (localAsr.lookaheadEof) {
        bufferTag = ' · 已预读完';
      } else if (aheadSec > 0) {
        bufferTag = ' · +${aheadSec}s';
      } else {
        bufferTag = ' · 预读中';
      }
    } else if (localAsr.lookaheadFallbackReason != null) {
      bufferTag = ' · 实时';
    }

    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(
              color: backendColor,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Text(
              '$backendLabel$bufferTag',
              key: const Key('subtitle-sensevoice-backend'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: backendColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 8),
          for (var i = 0; i < kAsrQuickLanguages.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            _QuickLangChip(
              key: Key('subtitle-sensevoice-lang-${kAsrQuickLanguages[i]}'),
              label: asrLanguageShortLabel(kAsrQuickLanguages[i]),
              selected: localAsr.activeLanguage == kAsrQuickLanguages[i],
              dark: dark,
              onTap: () => unawaited(
                localAsr.setSessionLanguage(kAsrQuickLanguages[i]),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickLangChip extends StatefulWidget {
  const _QuickLangChip({
    super.key,
    required this.label,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  State<_QuickLangChip> createState() => _QuickLangChipState();
}

class _QuickLangChipState extends State<_QuickLangChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.selected
        ? cs.primary.withValues(
            alpha: widget.dark ? (_hover ? 0.28 : 0.21) : (_hover ? 0.18 : 0.14),
          )
        : (widget.dark
              ? Colors.white.withValues(alpha: _hover ? 0.11 : 0.055)
              : Colors.black.withValues(alpha: _hover ? 0.08 : 0.04));
    final fg = widget.selected
        ? (widget.dark ? Color.lerp(cs.primary, Colors.white, 0.2)! : cs.primary)
        : (_hover ? cs.onSurface : cs.onSurfaceVariant);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
              height: 1.0,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideActionButton extends StatelessWidget {
  const _GuideActionButton({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: enabled
                ? cs.primary.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: enabled
                  ? cs.primary.withValues(alpha: 0.38)
                  : cs.onSurfaceVariant.withValues(alpha: 0.24),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: enabled
                  ? cs.onSurface
                  : cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalLiveTrackRow extends StatefulWidget {
  const _LocalLiveTrackRow({
    super.key,
    required this.profile,
    required this.localAsr,
    required this.manager,
    required this.owner,
    required this.dark,
    required this.selected,
    required this.onTap,
    required this.onRetry,
  });

  final AsrProfileId profile;
  final LocalAsrController localAsr;
  final LocalAsrPluginManager manager;
  final Object owner;
  final bool dark;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onRetry;

  @override
  State<_LocalLiveTrackRow> createState() => _LocalLiveTrackRowState();
}

class _LocalLiveTrackRowState extends State<_LocalLiveTrackRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rowBg = widget.selected
        ? cs.secondaryContainer
        : (widget.dark
              ? Colors.white.withValues(alpha: _hover ? 0.07 : 0.0)
              : Colors.black.withValues(alpha: _hover ? 0.05 : 0.0));
    final local = widget.localAsr;
    final manager = widget.manager;
    final slot = manager.stateOf(widget.profile);
    final blocked = manager.isBlockedByOtherDownload(widget.profile);
    final selectedForOwner = local.isProfileSelected(
      widget.owner,
      widget.profile,
    );
    final uninstalledIdle = !slot.hydrating && !slot.busy && !slot.installed;
    final fg = widget.selected
        ? cs.onSecondaryContainer
        : uninstalledIdle
            ? cs.onSurface.withValues(alpha: 0.62)
            : cs.onSurface;

    // Calm single-row principle: only show inline status for active/alert states.
    String? status;
    var isErrorStatus = false;
    if (slot.hydrating) {
      status = '正在检查本地组件…';
    } else if (slot.busy) {
      status = '正在下载 ${(slot.progress * 100).round()}%';
    } else if (uninstalledIdle && slot.hasError) {
      status = AsrErrorMessages.sanitizeUiMessage(slot.error);
      isErrorStatus = true;
    } else if (uninstalledIdle && blocked) {
      status = '等待当前下载完成';
    } else if (selectedForOwner && local.isStarting) {
      status = '正在加载引擎…';
    } else if (selectedForOwner && local.hasError) {
      status = AsrErrorMessages.sanitizeUiMessage(local.errorMessage);
      isErrorStatus = true;
    } else if (selectedForOwner && local.isRunning && local.silenced) {
      status = LocalAsrController.mutedHint;
    }

    final statusKey = widget.profile.isGpu
        ? const Key('subtitle-local-sensevoice-status')
        : const Key('subtitle-local-live-status');
    final retryKey = widget.profile.isGpu
        ? const Key('subtitle-local-sensevoice-retry')
        : const Key('subtitle-local-live-retry');

    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: PixelSnappedHeight(
          devicePixelRatio: dpr,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            constraints: BoxConstraints(minHeight: snap(32)),
            padding: EdgeInsets.fromLTRB(snap(8), snap(5), snap(6), snap(5)),
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: PixelSnappedVerticalCenter(
              devicePixelRatio: dpr,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.profile.trackLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: widget.selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: fg,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _ProfileBadge(
                              profile: widget.profile,
                              dark: widget.dark,
                              selected: widget.selected,
                            ),
                          ],
                        ),
                      ),
                      if (selectedForOwner && local.isStarting) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.4,
                            color: cs.primary,
                          ),
                        ),
                      ] else if (selectedForOwner && local.hasError) ...[
                        const SizedBox(width: 6),
                        _SubtitleFooterAction(
                          key: retryKey,
                          label: '重试',
                          onTap: widget.onRetry,
                        ),
                      ] else if (widget.selected) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.check_rounded, size: 14, color: cs.primary),
                      ] else if (uninstalledIdle) ...[
                        const SizedBox(width: 6),
                        Text(
                          '需下载',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (status != null) ...[
                    SizedBox(height: snap(2)),
                    Text(
                      status,
                      key: statusKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: isErrorStatus ? cs.error : cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubtitleTrackRow extends StatefulWidget {
  const _SubtitleTrackRow({
    super.key,
    required this.label,
    required this.isAi,
    required this.isPrimary,
    required this.isSecondary,
    required this.showSecondaryToggle,
    required this.showPrimaryTag,
    required this.dark,
    required this.onSelectPrimary,
    this.secondaryKey,
    this.onToggleSecondary,
  });

  final String label;
  final bool isAi;
  final bool isPrimary;
  final bool isSecondary;
  final bool showSecondaryToggle;
  final bool showPrimaryTag;
  final bool dark;
  final Key? secondaryKey;
  final VoidCallback onSelectPrimary;
  final VoidCallback? onToggleSecondary;

  @override
  State<_SubtitleTrackRow> createState() => _SubtitleTrackRowState();
}

class _SubtitleTrackRowState extends State<_SubtitleTrackRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rowBg = widget.isPrimary
        ? cs.secondaryContainer
        : (widget.dark
              ? Colors.white.withValues(alpha: _hover ? 0.07 : 0.0)
              : Colors.black.withValues(alpha: _hover ? 0.05 : 0.0));
    final badgeBg = widget.dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: PixelSnappedHeight(
        devicePixelRatio: dpr,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          constraints: BoxConstraints(minHeight: snap(32)),
          padding: EdgeInsets.fromLTRB(snap(8), snap(3), snap(6), snap(3)),
          decoration: BoxDecoration(
            color: rowBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: PixelSnappedVerticalCenter(
            devicePixelRatio: dpr,
            child: Row(
              children: [
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onSelectPrimary,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: snap(3)),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: widget.isPrimary
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: widget.isPrimary
                                      ? cs.onSecondaryContainer
                                      : cs.onSurface,
                                ),
                              ),
                            ),
                            if (widget.isAi) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: badgeBg,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'AI',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.2,
                                    color: widget.isPrimary
                                        ? cs.onSecondaryContainer.withValues(
                                            alpha: 0.82,
                                          )
                                        : cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.isPrimary) ...[
                  const SizedBox(width: 6),
                  if (widget.showPrimaryTag) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '主',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Icon(Icons.check_rounded, size: 14, color: cs.primary),
                ] else if (widget.showSecondaryToggle &&
                    widget.onToggleSecondary != null) ...[
                  const SizedBox(width: 6),
                  _SubtitleSecondaryPill(
                    key: widget.secondaryKey,
                    selected: widget.isSecondary,
                    dark: widget.dark,
                    onTap: widget.onToggleSecondary!,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubtitleSecondaryPill extends StatefulWidget {
  const _SubtitleSecondaryPill({
    super.key,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  State<_SubtitleSecondaryPill> createState() => _SubtitleSecondaryPillState();
}

class _SubtitleSecondaryPillState extends State<_SubtitleSecondaryPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.selected
        ? cs.primaryContainer
        : (widget.dark
              ? Colors.white.withValues(alpha: _hover ? 0.13 : 0.06)
              : Colors.black.withValues(alpha: _hover ? 0.10 : 0.05));
    final fg = widget.selected
        ? cs.onPrimaryContainer
        : (_hover ? cs.onSurface : cs.onSurfaceVariant);
    return Tooltip(
      message: widget.selected ? '取消双语副轨' : '设为双语副轨',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              '副',
              style: TextStyle(
                fontSize: 10,
                fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                height: 1.2,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubtitleFooterAction extends StatelessWidget {
  const _SubtitleFooterAction({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: cs.primary,
            ),
          ),
        ),
      ),
    );
  }
}
