import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/asr/asr_error_messages.dart';
import '../../../core/asr/asr_manifest.dart';
import '../../../core/asr/asr_protocol.dart';
import '../../../core/asr/local_asr_plugin_manager.dart';
import '../../../core/asr/subtitle_translator.dart';
import '../../../core/security/dpapi_secret_store.dart';
import '../../../core/live/live_timeshift.dart';
import '../../../core/player/audio_loudness_normalizer.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/webview/in_app_link_policy.dart';
import '../../../core/widgets/matte_popover.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../models/download_task.dart' show formatDownloadSpeed;
import '../../../features/settings/widgets/pili_about_hero.dart';
import '../../../models/app_settings.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/local_asr_provider.dart';
import '../../../providers/storage_provider.dart';
import '../../../providers/update_provider.dart';
import '../../widgets/bili_text_field.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../widgets/changelog_dialog.dart';
import '../../widgets/m3e_controls.dart';
import '../../widgets/update_dialog.dart';
import '../../widgets/update_metrics.dart';
import '../../widgets/pili_segmented_control.dart';
import '../../widgets/pili_settings_button.dart';
import '../../widgets/pili_switch.dart';
import 'widgets/shortcut_settings_section.dart';

enum _SettingsTab { appearance, playback, anime, shortcuts, advanced, about }

extension on _SettingsTab {
  String get label => switch (this) {
    _SettingsTab.appearance => '外观',
    _SettingsTab.playback => '播放',
    _SettingsTab.anime => '看番',
    _SettingsTab.shortcuts => '快捷键',
    _SettingsTab.advanced => '高级',
    _SettingsTab.about => '关于',
  };
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.initialTab = ''});

  /// Optional route query (`/settings?tab=about`) so the update toast can
  /// land directly on the moved update card.
  final String initialTab;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late _SettingsTab _tab;
  StorageStats? _stats;
  bool _statsLoading = false;
  bool _clearing = false;
  bool _resetting = false;
  String? _storageError;
  final Set<StorageCacheCategory> _selectedCategories = {
    ...StorageCacheCategory.values,
  };

  static _SettingsTab _tabFor(String value) => switch (value) {
    'playback' => _SettingsTab.playback,
    'anime' => _SettingsTab.anime,
    'shortcuts' => _SettingsTab.shortcuts,
    'advanced' => _SettingsTab.advanced,
    'about' => _SettingsTab.about,
    _ => _SettingsTab.appearance,
  };

  @override
  void initState() {
    super.initState();
    _tab = _tabFor(widget.initialTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(localAsrPluginManagerProvider).refreshLocalState());
      unawaited(_refreshStorage());
    });
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      setState(() => _tab = _tabFor(widget.initialTab));
    }
  }

  Future<void> _refreshStorage() async {
    if (_statsLoading) return;
    setState(() {
      _statsLoading = true;
      _storageError = null;
    });
    try {
      final value = await ref.read(storageServiceProvider).stats();
      if (!mounted) return;
      setState(() {
        _stats = value;
        _statsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statsLoading = false;
        _storageError = '缓存统计失败：$error';
      });
    }
  }

  Future<void> _clearStorage() async {
    if (_clearing || _selectedCategories.isEmpty) return;
    setState(() => _clearing = true);
    try {
      final result = await ref
          .read(storageServiceProvider)
          .clearCategories(Set<StorageCacheCategory>.from(_selectedCategories));
      await _refreshStorage();
      if (!mounted) return;
      final freed = result.clearedBytes > 0
          ? '已清理 ${formatStorageBytes(result.clearedBytes)}'
          : '所选缓存已清理';
      final message = result.skippedLockedCount > 0
          ? '$freed（${result.skippedLockedCount} 项占用中已跳过）'
          : freed;
      _toast(message);
    } catch (error) {
      if (!mounted) return;
      _toast('缓存清理失败：$error');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  void _toggleStorageCategory(StorageCacheCategory category) {
    setState(() {
      if (_selectedCategories.contains(category)) {
        _selectedCategories.remove(category);
      } else {
        _selectedCategories.add(category);
      }
    });
  }

  Future<void> _apply(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      _toast('设置保存失败：$error');
    }
  }

  Future<void> _reset() async {
    if (_resetting) return;
    // Commit an in-progress text edit before resetting, so its focus-loss
    // handler cannot write the old value back after reset.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _resetting = true);
    try {
      await ref.read(appSettingsProvider.notifier).reset();
      if (!mounted) return;
      _toast('已恢复默认设置');
    } catch (error) {
      if (!mounted) return;
      _toast('恢复默认失败：$error');
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  Future<void> _confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (context) => const _ResetConfirmDialog(),
    );
    if (confirmed == true) await _reset();
  }

  void _toast(String message) {
    PiliToast.show(context, message);
  }

  Future<void> _switchUpdateChannel(UpdateChannel value) async {
    // Update the in-memory setting synchronously and check immediately; the
    // disk write continues in the background so the channel result is instant.
    unawaited(ref.read(appSettingsProvider.notifier).setUpdateChannel(value));
    await ref.read(updateProvider.notifier).check(force: true, silent: true);
    if (!mounted) return;
    final state = ref.read(updateProvider);
    if (state.readyToInstall && state.release != null) {
      _toast('已切换到${value.label} · v${state.release!.version} 安装包已就绪');
    } else if (state.available && state.release != null) {
      _toast('已切换到${value.label} · 发现 v${state.release!.version}');
    } else if (state.hasError && state.error != null) {
      _toast('已切换到${value.label} · ${state.error}');
    } else {
      _toast('已切换到${value.label} · 当前已是最新版本');
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    ref.listen(settingsSaveErrorProvider, (previous, next) {
      if (next == null) return;
      _toast('设置保存失败：$next');
      ref.read(settingsSaveErrorProvider.notifier).clear();
    });
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    '设置',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const Spacer(),
                  PiliSettingsButton(
                    key: const Key('settings-reset'),
                    label: '恢复默认',
                    icon: Icons.restart_alt_rounded,
                    variant: PiliSettingsButtonVariant.ghost,
                    onPressed: _resetting ? null : _confirmReset,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _SettingsTabBar(
                key: const Key('settings-tabs'),
                selected: _tab,
                onSelected: (value) => setState(() => _tab = value),
              ),
              const SizedBox(height: 14),
              switch (_tab) {
                _SettingsTab.appearance => _appearanceTab(settings),
                _SettingsTab.playback => _playbackTab(settings),
                _SettingsTab.anime => _animeTab(settings),
                _SettingsTab.shortcuts => ShortcutSettingsSection(
                  onToast: _toast,
                ),
                _SettingsTab.advanced => _advancedTab(settings),
                _SettingsTab.about => _aboutTab(settings),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _appearanceTab(AppSettings settings) {
    return _SettingsCard(
      title: '主题',
      children: [
        _SettingRow(
          title: '深浅色模式',
          control: PiliSegmentedControl<ThemeMode>(
            values: const [ThemeMode.dark, ThemeMode.light],
            selected: settings.themeMode,
            label: (value) => value == ThemeMode.dark ? '深色' : '浅色',
            onSelected: (value) => unawaited(
              _apply(
                () =>
                    ref.read(appSettingsProvider.notifier).setThemeMode(value),
              ),
            ),
          ),
        ),
        _SettingRow(
          title: '主题色',
          control: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                for (final palette in AppPalette.values)
                  _PaletteDot(
                    palette: palette,
                    selected: settings.palette == palette,
                    onTap: () => unawaited(
                      _apply(
                        () => ref
                            .read(appSettingsProvider.notifier)
                            .setPalette(palette),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _SettingRow(
          title: '跟随视频封面取色',
          control: PiliSwitch(
            key: const Key('settings-follow-cover'),
            value: settings.followCoverColor,
            semanticLabel: '跟随视频封面取色',
            onChanged: (value) => unawaited(
              _apply(
                () => ref
                    .read(appSettingsProvider.notifier)
                    .setFollowCoverColor(value),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _playbackTab(AppSettings settings) {
    final divider = _dividerColor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          title: '画面增强',
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SettingRow(
                  title: '画质增强模式',
                  control: _ShaderProfileDropdown(
                    value: settings.shaderProfile,
                    onSelected: (value) => unawaited(
                      _apply(
                        () => ref
                            .read(appSettingsProvider.notifier)
                            .setShaderProfile(value),
                      ),
                    ),
                  ),
                ),
                _NoDividerBefore(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: settings.shaderProfile == UpscaleProfile.off
                        ? const SizedBox(width: double.infinity)
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Divider(height: 1, thickness: 1, color: divider),
                              _SettingRow(
                                title: '增强档位',
                                control: PiliSegmentedControl<ShaderTier>(
                                  key: const Key('settings-shader-tier'),
                                  values: ShaderTier.values,
                                  selected: settings.shaderTier,
                                  label: (value) => value.label,
                                  onSelected: (value) => unawaited(
                                    _apply(
                                      () => ref
                                          .read(appSettingsProvider.notifier)
                                          .setShaderTier(value),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '音量均衡',
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SettingRow(
                  title: '自动音量均衡',
                  control: PiliSwitch(
                    key: const Key('settings-audio-norm'),
                    value: settings.audioNormalizationEnabled,
                    semanticLabel: '自动音量均衡',
                    onChanged: (value) => unawaited(
                      _apply(
                        () => ref
                            .read(appSettingsProvider.notifier)
                            .setAudioNormalizationEnabled(value),
                      ),
                    ),
                  ),
                ),
                _NoDividerBefore(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: !settings.audioNormalizationEnabled
                        ? const SizedBox(width: double.infinity)
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Divider(height: 1, thickness: 1, color: divider),
                              _SettingRow(
                                title: '目标响度',
                                control:
                                    PiliSegmentedControl<
                                      AudioNormalizationTarget
                                    >(
                                      key: const Key(
                                        'settings-audio-norm-target',
                                      ),
                                      values: AudioNormalizationTarget.values,
                                      selected:
                                          settings.audioNormalizationTarget,
                                      label: (value) => value.shortLabel,
                                      onSelected: (value) => unawaited(
                                        _apply(
                                          () => ref
                                              .read(
                                                appSettingsProvider.notifier,
                                              )
                                              .setAudioNormalizationTarget(
                                                value,
                                              ),
                                        ),
                                      ),
                                    ),
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '直播',
          children: [
            _SettingRow(
              title: '时移缓存',
              subtitle: _timeshiftSubtitle(settings.liveTimeshiftCacheTier),
              control: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: PiliSegmentedControl<LiveTimeshiftCacheTier>(
                  key: const Key('settings-live-timeshift-tier'),
                  values: LiveTimeshiftCacheTier.values,
                  selected: settings.liveTimeshiftCacheTier,
                  label: (value) => value.label,
                  onSelected: (value) => unawaited(
                    _apply(
                      () => ref
                          .read(appSettingsProvider.notifier)
                          .setLiveTimeshiftCacheTier(value),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const _OfflineAsrSettingsCard(),
      ],
    );
  }

  static String _timeshiftSubtitle(LiveTimeshiftCacheTier tier) {
    const base = '支持暂停与回看';
    if (tier == LiveTimeshiftCacheTier.off) return base;
    return '$base · 约 ${tier.estimatedMinutes} 分钟';
  }

  Widget _animeTab(AppSettings settings) {
    return _SettingsCard(
      title: '番剧与元数据',
      children: [
        _SettingRow(
          title: '动态嗅探（实验）',
          subtitle: '解析失败时尝试加载隐藏播放器',
          control: KeyedSubtree(
            key: const Key('anime-webview-sniff-toggle'),
            child: PiliSwitch(
              value: settings.animeWebViewSniffEnabled,
              semanticLabel: '动态嗅探',
              onChanged: (value) => unawaited(
                _apply(
                  () => ref
                      .read(appSettingsProvider.notifier)
                      .setAnimeWebViewSniffEnabled(value),
                ),
              ),
            ),
          ),
        ),
        _SettingRow(
          title: '使用 Bangumi 元数据',
          badge: '建议开启',
          control: PiliSwitch(
            key: const Key('settings-anime-bangumi'),
            value: settings.animeBangumiEnabled,
            semanticLabel: '使用 Bangumi 元数据',
            onChanged: (value) => unawaited(
              _apply(
                () => ref
                    .read(appSettingsProvider.notifier)
                    .setAnimeBangumiEnabled(value),
              ),
            ),
          ),
        ),
        const _SettingRow(title: 'Bangumi 代理', control: _ProxyField()),
      ],
    );
  }

  Widget _advancedTab(AppSettings settings) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          title: '播放与硬件',
          children: [
            _SettingRow(
              title: '硬件加速解码',
              control: PiliSwitch(
                key: const Key('settings-hardware-decoding'),
                value: settings.hardwareDecoding,
                semanticLabel: '硬件加速解码',
                onChanged: (value) => unawaited(
                  _apply(
                    () => ref
                        .read(appSettingsProvider.notifier)
                        .setHardwareDecoding(value),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '评论与交互',
          children: [
            _SettingRow(
              title: '评论与简介网盘链接识别',
              control: PiliSwitch(
                key: const Key('settings-comment-cloud-link'),
                value: settings.commentCloudLinkEnabled,
                semanticLabel: '评论与简介网盘链接识别',
                onChanged: (value) => unawaited(
                  _apply(
                    () => ref
                        .read(appSettingsProvider.notifier)
                        .setCommentCloudLinkEnabled(value),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '存储',
          children: [
            _SettingRow(
              title: '本地缓存',
              subtitle: _storageText(),
              control: _StorageActions(
                loading: _statsLoading,
                clearing: _clearing,
                canClear: _selectedCategories.isNotEmpty,
                hasError: _storageError != null,
                onRefresh: _refreshStorage,
                onClear: _clearStorage,
              ),
            ),
            _NoDividerBefore(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _StorageCategoryList(
                  stats: _stats,
                  loading: _statsLoading,
                  selected: _selectedCategories,
                  onToggle: _toggleStorageCategory,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _aboutTab(AppSettings settings) {
    final appVersion = ref.watch(appVersionProvider);
    final version = appVersion.known ? appVersion.version : '未知';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PiliAboutHero(
          version: version,
          outputDriver: settings.outputDriver.label,
        ),
        const SizedBox(height: 12),
        _SettingsCard(
          title: '更新',
          children: [
            _SettingRow(
              title: '更新通道',
              control: PiliSegmentedControl<UpdateChannel>(
                values: UpdateChannel.values,
                selected: settings.updateChannel,
                label: (value) => value.label,
                onSelected: (value) =>
                    unawaited(_switchUpdateChannel(value)),
              ),
            ),
            _SettingRow(
              title: '启动时自动检查更新',
              control: KeyedSubtree(
                key: const Key('auto-check-updates-toggle'),
                child: PiliSwitch(
                  value: settings.autoCheckUpdates,
                  semanticLabel: '启动时自动检查更新',
                  onChanged: (value) => unawaited(
                    _apply(
                      () => ref
                          .read(appSettingsProvider.notifier)
                          .setAutoCheckUpdates(value),
                    ),
                  ),
                ),
              ),
            ),
            const _UpdateRow(),
          ],
        ),
      ],
    );
  }

  String _storageText() {
    if (_storageError != null) return _storageError!;
    final stats = _stats;
    if (stats == null) return _statsLoading ? '正在统计缓存…' : '尚未统计';
    var selectedBytes = 0;
    for (final category in _selectedCategories) {
      selectedBytes += stats.bytesFor(category);
    }
    return '总占用 ${formatStorageBytes(stats.totalBytes)} · 已选 ${formatStorageBytes(selectedBytes)}';
  }
}

class _SettingsTabBar extends StatefulWidget {
  const _SettingsTabBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final _SettingsTab selected;
  final ValueChanged<_SettingsTab> onSelected;

  @override
  State<_SettingsTabBar> createState() => _SettingsTabBarState();
}

class _SettingsTabBarState extends State<_SettingsTabBar> {
  final GlobalKey _barKey = GlobalKey();
  final List<GlobalKey> _tabKeys = List.generate(
    _SettingsTab.values.length,
    (_) => GlobalKey(),
  );
  double _indicatorLeft = 0;
  double _indicatorWidth = 0;
  bool _hasPosition = false;
  bool _animate = false;
  double? _lastBarWidth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _measure(animate: false),
    );
  }

  @override
  void didUpdateWidget(covariant _SettingsTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _measure(animate: _hasPosition),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _measure(animate: _hasPosition),
    );
  }

  void _measure({required bool animate}) {
    if (!mounted) return;
    final bar = _barKey.currentContext?.findRenderObject() as RenderBox?;
    final index = _SettingsTab.values.indexOf(widget.selected);
    final tab = index < 0
        ? null
        : _tabKeys[index].currentContext?.findRenderObject() as RenderBox?;
    if (bar == null || tab == null) return;
    final left = tab.localToGlobal(Offset.zero, ancestor: bar).dx;
    final width = tab.size.width;
    setState(() {
      _indicatorLeft = left;
      _indicatorWidth = width;
      _hasPosition = true;
      _animate = animate;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final divider = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final primary = Theme.of(context).colorScheme.primary;
    final tabTextStyle = DefaultTextStyle.of(context).style.merge(
      const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, height: 1),
    );
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final tabItemWidths = [
      for (final tab in _SettingsTab.values)
        () {
          final painter = TextPainter(
            text: TextSpan(text: tab.label, style: tabTextStyle),
            textDirection: textDirection,
            textScaler: textScaler,
            maxLines: 1,
          )..layout();
          final width = painter.width;
          painter.dispose();
          return width + 4; // _SettingsTabItem horizontal padding: 2 * 2.
        }(),
    ];
    return Container(
      key: _barKey,
      height: 36,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (_lastBarWidth != constraints.maxWidth) {
                _lastBarWidth = constraints.maxWidth;
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _measure(animate: false),
                );
              }
              final contentWidth =
                  2 + tabItemWidths.fold<double>(0, (sum, w) => sum + w);
              final available = constraints.maxWidth;
              final gap = available.isFinite && available > contentWidth
                  ? ((available - contentWidth) / _SettingsTab.values.length)
                        .clamp(0.0, 24.0)
                  : 24.0;
              return Row(
                children: [
                  const SizedBox(width: 2),
                  for (var i = 0; i < _SettingsTab.values.length; i++)
                    Padding(
                      padding: EdgeInsets.only(right: gap),
                      child: _SettingsTabItem(
                        key: _tabKeys[i],
                        label: _SettingsTab.values[i].label,
                        selected: _SettingsTab.values[i] == widget.selected,
                        onTap: () => widget.onSelected(_SettingsTab.values[i]),
                      ),
                    ),
                ],
              );
            },
          ),
          if (_hasPosition)
            AnimatedPositioned(
              duration: _animate
                  ? const Duration(milliseconds: 200)
                  : Duration.zero,
              curve: Curves.easeOutCubic,
              left: _indicatorLeft,
              bottom: 0,
              width: _indicatorWidth,
              height: 2,
              child: DecoratedBox(
                key: const Key('settings-tab-indicator'),
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsTabItem extends StatefulWidget {
  const _SettingsTabItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SettingsTabItem> createState() => _SettingsTabItemState();
}

class _SettingsTabItemState extends State<_SettingsTabItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final color = widget.selected
        ? (dark ? const Color(0xFFF4F4F5) : cs.onSurface)
        : _hover
        ? (dark ? const Color(0xFFC8C8D0) : cs.onSurface)
        : (dark ? const Color(0xFF8E8E96) : cs.onSurfaceVariant);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          alignment: Alignment.center,
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: color,
              height: 1,
            ),
            child: Text(widget.label, maxLines: 1),
          ),
        ),
      ),
    );
  }
}

class _OfflineAsrSettingsCard extends ConsumerStatefulWidget {
  const _OfflineAsrSettingsCard();

  @override
  ConsumerState<_OfflineAsrSettingsCard> createState() =>
      _OfflineAsrSettingsCardState();
}

class _OfflineAsrSettingsCardState
    extends ConsumerState<_OfflineAsrSettingsCard> {
  AsrProfileId? _uninstallingProfile;

  Future<void> _startInstall(AsrProfileId profile) async {
    try {
      await ref
          .read(localAsrPluginManagerProvider)
          .startInstall(profile: profile);
    } catch (error) {
      debugPrint('[asr] settings install action failed (${profile.wireId}): $error');
      if (!mounted) return;
      final slot = ref.read(localAsrPluginManagerProvider).stateOf(profile);
      final message = slot.hasError
          ? AsrErrorMessages.sanitizeUiMessage(slot.error)
          : AsrErrorMessages.forError(error);
      PiliToast.show(context, message);
    }
  }

  Future<void> _confirmUninstall(AsrProfileId profile) async {
    if (_uninstallingProfile != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (context) => _AsrUninstallConfirmDialog(profile: profile),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _uninstallingProfile = profile);
    try {
      await ref
          .read(localAsrControllerProvider)
          .stopForUninstall(profile: profile);
      final freed = await ref
          .read(localAsrPluginManagerProvider)
          .uninstall(profile: profile);
      if (!mounted) return;
      PiliToast.show(
        context,
        freed > 0
            ? '已卸载${profile.title}，释放 ${_formatWholeMb(freed)}'
            : '已卸载${profile.title}',
      );
    } catch (error) {
      debugPrint('[asr] settings uninstall failed (${profile.wireId}): $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.uninstallFailed);
    } finally {
      if (mounted) setState(() => _uninstallingProfile = null);
    }
  }

  Future<void> _setThreads(int value) async {
    try {
      await ref.read(appSettingsProvider.notifier).setOfflineAsrThreads(value);
    } catch (error) {
      debugPrint('[asr] settings save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  Future<void> _setDefaultLanguage(String value) async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrDefaultLanguage(value);
    } catch (error) {
      debugPrint('[asr] settings save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  Future<void> _setPreferGpu(bool value) async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrPreferGpu(value);
    } catch (error) {
      debugPrint('[asr] settings save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  Future<void> _setTranslateEnabled(bool value) async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrTranslateEnabled(value);
    } catch (error) {
      debugPrint('[asr] settings save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  Future<void> _setBilingual(bool value) async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrBilingual(value);
    } catch (error) {
      debugPrint('[asr] settings save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  static String _formatWholeMb(int bytes) {
    if (bytes < 1024 * 1024) return formatStorageBytes(bytes);
    return '${(bytes / (1024 * 1024)).round()} MB';
  }

  static String _phaseLabel(LocalAsrInstallPhase phase) => switch (phase) {
    LocalAsrInstallPhase.hydrating => '正在检查本地组件',
    LocalAsrInstallPhase.loadingManifest => '正在获取组件清单',
    LocalAsrInstallPhase.downloading => '正在下载语音包',
    LocalAsrInstallPhase.verifying => '正在校验下载文件',
    LocalAsrInstallPhase.extracting => '正在解压语音包',
    LocalAsrInstallPhase.installing => '正在安装语音包',
    LocalAsrInstallPhase.installed => '已安装',
    LocalAsrInstallPhase.corrupted => '文件不完整',
    LocalAsrInstallPhase.error => '安装失败',
    LocalAsrInstallPhase.idle => '未安装',
  };

  Widget _buildSlotRow({
    required BuildContext context,
    required LocalAsrPluginManager manager,
    required AsrProfileId profile,
    required bool dark,
  }) {
    final cs = Theme.of(context).colorScheme;
    final slot = manager.stateOf(profile);
    final blocked = manager.isBlockedByOtherDownload(profile);
    final uninstalling = _uninstallingProfile == profile;
    final isGpu = profile.isGpu;
    final rowKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-plugin')
        : const Key('settings-offline-asr-plugin');
    final downloadKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-download')
        : const Key('settings-offline-asr-download');
    final uninstallKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-uninstall')
        : const Key('settings-offline-asr-uninstall');
    final progressKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-progress')
        : const Key('settings-offline-asr-progress');
    final cancelKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-cancel')
        : const Key('settings-offline-asr-cancel');
    final loadingKey = isGpu
        ? const Key('settings-offline-asr-sensevoice-loading')
        : const Key('settings-offline-asr-loading');
    final badgeKey = isGpu
        ? const Key('settings-offline-asr-gpu-badge')
        : const Key('settings-offline-asr-cpu-badge');
    final badgeColor = isGpu
        ? (dark ? const Color(0xFF8CC7A1) : const Color(0xFF2E7D5B))
        : (dark ? const Color(0xFF9EB4CC) : const Color(0xFF4D647A));

    final String subtitle;
    final Widget control;
    if (slot.hydrating) {
      subtitle = '正在检查本地语音包';
      control = _AsrHydratingDot(key: loadingKey);
    } else if (slot.busy) {
      final percent = (slot.progress * 100).round();
      final speed = slot.phase == LocalAsrInstallPhase.downloading &&
              slot.bytesPerSecond > 0
          ? ' · ${formatDownloadSpeed(slot.bytesPerSecond)}'
          : '';
      subtitle = '${_phaseLabel(slot.phase)}$speed';
      control = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$percent%',
            key: progressKey,
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          PiliSettingsButton(
            key: cancelKey,
            label: '取消',
            variant: PiliSettingsButtonVariant.ghost,
            onPressed: () => manager.cancelInstall(profile: profile),
          ),
        ],
      );
    } else if (slot.installed) {
      final modeDetail = isGpu
          ? 'Vulkan 加速 · 关闭或离页即释放'
          : '纯 CPU · 0 显存 · 关闭或离页即释放';
      subtitle =
          '已安装 · 约 ${_formatWholeMb(slot.installedBytes)} · $modeDetail';
      control = PiliSettingsButton(
        key: uninstallKey,
        label: uninstalling ? '卸载中…' : '卸载',
        icon: Icons.delete_outline_rounded,
        variant: PiliSettingsButtonVariant.secondary,
        hoverDanger: true,
        busy: uninstalling,
        onPressed: _uninstallingProfile != null
            ? null
            : () => unawaited(_confirmUninstall(profile)),
      );
    } else if (slot.corrupted || slot.hasError) {
      final baseError = slot.corrupted
          ? '${AsrErrorMessages.corruptedInstall}${slot.hasFilesOnDisk ? ' · 约 ${_formatWholeMb(slot.installedBytes)}' : ''}'
          : AsrErrorMessages.sanitizeUiMessage(slot.error);
      subtitle = blocked ? '等待当前下载完成' : baseError;
      control = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (slot.hasFilesOnDisk) ...[
            PiliSettingsButton(
              key: uninstallKey,
              label: uninstalling ? '卸载中…' : '卸载',
              variant: PiliSettingsButtonVariant.secondary,
              hoverDanger: true,
              busy: uninstalling,
              onPressed: _uninstallingProfile != null
                  ? null
                  : () => unawaited(_confirmUninstall(profile)),
            ),
            const SizedBox(width: 6),
          ],
          PiliSettingsButton(
            key: downloadKey,
            label: slot.corrupted ? '重新下载' : '重试',
            icon: Icons.download_rounded,
            variant: PiliSettingsButtonVariant.primary,
            onPressed: blocked ? null : () => unawaited(_startInstall(profile)),
          ),
        ],
      );
    } else {
      final est = manager.estimatedDownloadBytesFor(profile);
      final idleDesc = isGpu
          ? 'Vulkan 加速 · 混说与抗噪更强 · 约 0.5 GB 显存 · 需下载约 ${_formatWholeMb(est)}'
          : '纯 CPU 运行、不占显存 · 逐字低延迟 · 需下载约 ${_formatWholeMb(est)}';
      subtitle = blocked ? '等待当前下载完成' : idleDesc;
      control = PiliSettingsButton(
        key: downloadKey,
        label: '下载',
        icon: Icons.download_rounded,
        variant: PiliSettingsButtonVariant.primary,
        onPressed: blocked ? null : () => unawaited(_startInstall(profile)),
      );
    }

    return KeyedSubtree(
      key: rowKey,
      child: _SettingRow(
        title: profile.title,
        badge: profile.badgeLabel,
        badgeColor: badgeColor,
        badgeKey: badgeKey,
        subtitle: subtitle,
        control: control,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = ref.watch(localAsrPluginManagerProvider);
    final settings = ref.watch(appSettingsProvider);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cpuInstalled = manager.isInstalled(AsrProfileId.zipformerZhEnCpu);
    final gpuInstalled = manager.isInstalled(
      AsrProfileId.sensevoiceMultiVulkan,
    );
    final showThreads =
        cpuInstalled || (gpuInstalled && !settings.offlineAsrPreferGpu);
    return _SettingsCard(
      title: '离线实时字幕',
      children: [
        _buildSlotRow(
          context: context,
          manager: manager,
          profile: AsrProfileId.zipformerZhEnCpu,
          dark: dark,
        ),
        _buildSlotRow(
          context: context,
          manager: manager,
          profile: AsrProfileId.sensevoiceMultiVulkan,
          dark: dark,
        ),
        if (cpuInstalled || gpuInstalled) ...[
          if (showThreads)
            KeyedSubtree(
              key: const Key('settings-offline-asr-threads'),
              child: _SettingRow(
                title: '推理 CPU 线程上限',
                subtitle: '推荐 2 线程，调高可加快识别但会增加 CPU 占用',
                control: PiliSegmentedControl<int>(
                  values: const [1, 2, 3, 4],
                  selected: settings.offlineAsrThreads,
                  label: (value) => '$value',
                  onSelected: (value) => unawaited(_setThreads(value)),
                ),
              ),
            ),
          if (gpuInstalled) ...[
            KeyedSubtree(
              key: const Key('settings-offline-asr-language'),
              child: _SettingRow(
                title: '默认识别语种',
                control: _AsrLanguageDropdown(
                  value: settings.offlineAsrDefaultLanguage,
                  onSelected: (value) =>
                      unawaited(_setDefaultLanguage(value)),
                ),
              ),
            ),
            KeyedSubtree(
              key: const Key('settings-offline-asr-prefer-gpu'),
              child: _SettingRow(
                title: 'GPU 硬件加速',
                subtitle: '优先使用 Vulkan 加速，关闭后以纯 CPU 运行（不占显存）',
                control: PiliSwitch(
                  value: settings.offlineAsrPreferGpu,
                  semanticLabel: 'GPU 硬件加速',
                  onChanged: (value) => unawaited(_setPreferGpu(value)),
                ),
              ),
            ),
          ],
          KeyedSubtree(
            key: const Key('settings-offline-asr-translate-section'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KeyedSubtree(
                  key: const Key('settings-offline-asr-translate-enabled'),
                  child: _SettingRow(
                    title: '显示译文',
                    subtitle: '实时翻译当前字幕句，通过兼容 API 转为简体中文（不占显存）',
                    control: PiliSwitch(
                      value: settings.offlineAsrTranslateEnabled,
                      semanticLabel: '显示译文',
                      onChanged: (value) =>
                          unawaited(_setTranslateEnabled(value)),
                    ),
                  ),
                ),
                _NoDividerBefore(
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: !settings.offlineAsrTranslateEnabled
                        ? const SizedBox(width: double.infinity)
                        : Container(
                            key: const Key('settings-offline-asr-translate-subpanel'),
                            margin: const EdgeInsets.only(left: 10, bottom: 12),
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: dark
                                  ? Colors.white.withValues(alpha: 0.03)
                                  : Colors.black.withValues(alpha: 0.025),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary
                                        .withValues(alpha: dark ? 0.45 : 0.35),
                                    width: 2.5,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 2,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    KeyedSubtree(
                                      key: const Key(
                                        'settings-offline-asr-bilingual',
                                      ),
                                      child: _SettingRow(
                                        title: '双语对照',
                                        subtitle: '开启同时显示原文与译文，关闭后仅显示译文',
                                        control: PiliSwitch(
                                          value: settings.offlineAsrBilingual,
                                          semanticLabel: '双语对照',
                                          onChanged: (value) =>
                                              unawaited(_setBilingual(value)),
                                        ),
                                      ),
                                    ),
                                    const _TranslatorApiSettingsRows(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _TranslatorModelDropdown extends StatelessWidget {
  const _TranslatorModelDropdown({
    required this.options,
    required this.value,
    required this.onSelected,
  });

  final List<TranslatorModelOption> options;
  final String value;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final background = dark
        ? Colors.black.withValues(alpha: 0.24)
        : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final selected = options.firstWhere(
      (opt) => opt.id == value,
      orElse: () => options.first,
    );
    return PiliPopoverMenu<String>(
      key: const Key('settings-translator-model-menu'),
      tooltip: '模型名称',
      width: 248,
      onSelected: onSelected,
      items: [
        for (final option in options)
          PiliPopoverMenuItem(
            key: Key('translator-model-${option.id}'),
            value: option.id,
            label: option.label,
            selected: option.id == selected.id,
          ),
      ],
      triggerBuilder: (context, open) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              selected.label,
              style: TextStyle(fontSize: 11.5, color: cs.onSurface),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: open ? 0.5 : 0.0,
              duration: kMattePopoverEnterDuration,
              curve: kMattePopoverEnterCurve,
              child: Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranslatorPresetDropdown extends StatelessWidget {
  const _TranslatorPresetDropdown({
    required this.value,
    required this.onSelected,
  });

  final TranslatorProviderPreset value;
  final ValueChanged<TranslatorProviderPreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final background = dark
        ? Colors.black.withValues(alpha: 0.24)
        : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    return PiliPopoverMenu<TranslatorProviderPreset>(
      key: const Key('settings-translator-preset-menu'),
      tooltip: '翻译服务商',
      width: 172,
      onSelected: onSelected,
      items: [
        for (final preset in TranslatorProviderPreset.values)
          PiliPopoverMenuItem(
            key: Key('translator-preset-${preset.id}'),
            value: preset,
            label: preset.label,
            selected: preset == value,
          ),
      ],
      triggerBuilder: (context, open) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value.label,
              style: TextStyle(fontSize: 11.5, color: cs.onSurface),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: open ? 0.5 : 0.0,
              duration: kMattePopoverEnterDuration,
              curve: kMattePopoverEnterCurve,
              child: Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranslatorApiSettingsRows extends ConsumerStatefulWidget {
  const _TranslatorApiSettingsRows();

  @override
  ConsumerState<_TranslatorApiSettingsRows> createState() =>
      _TranslatorApiSettingsRowsState();
}

class _TranslatorApiSettingsRowsState
    extends ConsumerState<_TranslatorApiSettingsRows> {
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final FocusNode _baseUrlFocus;
  late final FocusNode _modelFocus;
  late final FocusNode _apiKeyFocus;
  bool _testing = false;
  bool _savingKey = false;
  String? _statusMessage;
  bool _statusIsError = false;
  String? _endpointError;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appSettingsProvider);
    _baseUrlCtrl = TextEditingController(
      text: settings.offlineAsrTranslateBaseUrl,
    );
    _modelCtrl = TextEditingController(text: settings.offlineAsrTranslateModel);
    _apiKeyCtrl = TextEditingController();
    _baseUrlFocus = FocusNode(debugLabel: 'Translator base URL');
    _modelFocus = FocusNode(debugLabel: 'Translator model');
    _apiKeyFocus = FocusNode(debugLabel: 'Translator API key');
    _baseUrlFocus.addListener(() {
      if (!_baseUrlFocus.hasFocus && mounted) {
        unawaited(_commitBaseUrl(_baseUrlCtrl.text));
      }
    });
    _modelFocus.addListener(() {
      if (!_modelFocus.hasFocus && mounted) {
        unawaited(_commitModel(_modelCtrl.text));
      }
    });
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    _baseUrlFocus.dispose();
    _modelFocus.dispose();
    _apiKeyFocus.dispose();
    super.dispose();
  }

  Future<void> _selectPreset(TranslatorProviderPreset preset) async {
    setState(() {
      _endpointError = null;
      _statusMessage = null;
    });
    final nextBase = preset == TranslatorProviderPreset.custom
        ? ref.read(appSettingsProvider).offlineAsrTranslateBaseUrl
        : preset.defaultBaseUrl;
    final nextModel = preset == TranslatorProviderPreset.custom
        ? ref.read(appSettingsProvider).offlineAsrTranslateModel
        : preset.defaultModel;
    if (preset != TranslatorProviderPreset.custom) {
      _baseUrlCtrl.text = nextBase;
      _modelCtrl.text = nextModel;
    }
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrTranslateConfig(
            provider: preset.id,
            baseUrl: nextBase,
            model: nextModel,
          );
    } catch (error) {
      debugPrint('[translator] preset save failed: $error');
      if (!mounted) return;
      PiliToast.show(context, AsrErrorMessages.settingsSaveFailed);
    }
  }

  Future<void> _commitBaseUrl(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) {
      try {
        resolveChatCompletionsUri(trimmed);
        if (mounted && _endpointError != null) {
          setState(() => _endpointError = null);
        }
      } on TranslatorEndpointException catch (error) {
        if (mounted) setState(() => _endpointError = error.message);
        return;
      }
    } else if (mounted && _endpointError != null) {
      setState(() => _endpointError = null);
    }
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrTranslateConfig(baseUrl: trimmed);
    } catch (error) {
      debugPrint('[translator] baseUrl save failed: $error');
    }
  }

  Future<void> _commitModel(String raw) async {
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .setOfflineAsrTranslateConfig(model: raw.trim());
    } catch (error) {
      debugPrint('[translator] model save failed: $error');
    }
  }

  Future<void> _saveApiKey() async {
    final raw = _apiKeyCtrl.text.trim();
    if (raw.isEmpty || _savingKey) return;
    setState(() {
      _savingKey = true;
      _statusMessage = null;
    });
    try {
      await ref.read(translatorApiKeyProvider).saveKey(raw);
      _apiKeyCtrl.clear();
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusMessage = null;
      });
    } on SecretStoreUnavailableException catch (error) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = '密钥加密保存失败';
      });
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  Future<void> _clearApiKey() async {
    if (_savingKey) return;
    setState(() {
      _savingKey = true;
      _statusMessage = null;
    });
    try {
      await ref.read(translatorApiKeyProvider).clearKey();
      _apiKeyCtrl.clear();
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusMessage = '已清除本地加密密钥';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMessage = '清除本地加密密钥失败';
      });
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    await _commitBaseUrl(_baseUrlCtrl.text);
    await _commitModel(_modelCtrl.text);
    if (_endpointError != null) return;
    setState(() {
      _testing = true;
      _statusMessage = null;
    });
    final translator = ref.read(subtitleTranslatorProvider);
    final typedKey = _apiKeyCtrl.text.trim();
    final result = await translator.testConnection(
      apiKeyOverride: typedKey.isNotEmpty ? typedKey : null,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _statusIsError = !result.ok;
      _statusMessage = result.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final settings = ref.watch(appSettingsProvider);
    final keyState = ref.watch(translatorApiKeyProvider);
    final preset = TranslatorProviderPreset.fromId(
      settings.offlineAsrTranslateProvider,
    );
    ref.listen(appSettingsProvider, (previous, next) {
      if (!_baseUrlFocus.hasFocus &&
          _baseUrlCtrl.text != next.offlineAsrTranslateBaseUrl) {
        _baseUrlCtrl.text = next.offlineAsrTranslateBaseUrl;
      }
      if (!_modelFocus.hasFocus &&
          _modelCtrl.text != next.offlineAsrTranslateModel) {
        _modelCtrl.text = next.offlineAsrTranslateModel;
      }
    });

    final keySubtitle = !keyState.isSupported
        ? '当前平台不支持系统 DPAPI 加密，拒绝明文保存'
        : keyState.hasKey
        ? '已使用系统 DPAPI 加密保存（${keyState.maskedKey}），仅当前 Windows 账户可解密'
        : (preset.requiresApiKey
              ? '未配置 · 输入后点击保存（仅系统 DPAPI 密文落盘，不写入 settings.json）'
              : '本地 Ollama 可留空；如需鉴权可加密保存');

    final divider = _dividerColor(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(height: 1, color: divider),
        _SettingRow(
          title: '翻译服务商',
          control: _TranslatorPresetDropdown(
            value: preset,
            onSelected: (value) => unawaited(_selectPreset(value)),
          ),
        ),
        Container(height: 1, color: divider),
        _SettingRow(
          title: '接口地址',
          subtitle: _endpointError ?? '非本机地址须使用 HTTPS，自动拼接 /chat/completions',
          control: SizedBox(
            width: 240,
            child: BiliTextField(
              fieldKey: const Key('settings-translator-base-url'),
              controller: _baseUrlCtrl,
              focusNode: _baseUrlFocus,
              hintText: 'https://api.deepseek.com',
              height: 32,
              fontSize: 11.5,
              showBorder: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (value) => unawaited(_commitBaseUrl(value)),
            ),
          ),
        ),
        Container(height: 1, color: divider),
        _SettingRow(
          title: '模型名称',
          control: preset.modelOptions.isNotEmpty
              ? _TranslatorModelDropdown(
                  options: preset.modelOptions,
                  value: settings.offlineAsrTranslateModel,
                  onSelected: (value) {
                    _modelCtrl.text = value;
                    unawaited(_commitModel(value));
                  },
                )
              : SizedBox(
                  width: 200,
                  child: BiliTextField(
                    fieldKey: const Key('settings-translator-model'),
                    controller: _modelCtrl,
                    focusNode: _modelFocus,
                    hintText: preset.defaultModel.isEmpty
                        ? '输入模型名称'
                        : preset.defaultModel,
                    height: 32,
                    fontSize: 11.5,
                    showBorder: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (value) => unawaited(_commitModel(value)),
                  ),
                ),
        ),
        Container(height: 1, color: divider),
        _SettingRow(
          title: 'API Key',
          subtitle: _statusMessage ?? keySubtitle,
          control: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.end,
            children: [
              SizedBox(
                width: 170,
                child: BiliTextField(
                  fieldKey: const Key('settings-translator-api-key'),
                  controller: _apiKeyCtrl,
                  focusNode: _apiKeyFocus,
                  obscureText: true,
                  hintText: keyState.hasKey ? '输入新密钥覆盖' : 'sk-...',
                  height: 32,
                  fontSize: 11.5,
                  showBorder: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_saveApiKey()),
                ),
              ),
              PiliSettingsButton(
                key: const Key('settings-translator-key-save'),
                label: '保存',
                variant: PiliSettingsButtonVariant.primary,
                busy: _savingKey,
                onPressed: (!keyState.isSupported || _savingKey)
                    ? null
                    : () => unawaited(_saveApiKey()),
              ),
              if (keyState.hasKey)
                PiliSettingsButton(
                  key: const Key('settings-translator-key-clear'),
                  label: '清除',
                  variant: PiliSettingsButtonVariant.secondary,
                  hoverDanger: true,
                  onPressed: _savingKey ? null : () => unawaited(_clearApiKey()),
                ),
              PiliSettingsButton(
                key: const Key('settings-translator-test'),
                label: _testing ? '测试中…' : '测试连接',
                variant: PiliSettingsButtonVariant.secondary,
                busy: _testing,
                onPressed: _testing ? null : () => unawaited(_testConnection()),
              ),
              if (_statusMessage != null && _statusIsError)
                Icon(
                  Icons.error_outline_rounded,
                  size: 14,
                  color: cs.error,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Static three-dot matte indicator for the brief local-disk hydration window.
/// Uses opacity only (no scale transition or BackdropFilter) so it stays calm
/// and does not block `pumpAndSettle` in widget tests.
class _AsrHydratingDot extends StatelessWidget {
  const _AsrHydratingDot({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.35 + i * 0.2),
              shape: BoxShape.circle,
            ),
          ),
        ],
      ],
    );
  }
}

class _AsrUninstallConfirmDialog extends StatelessWidget {
  const _AsrUninstallConfirmDialog({required this.profile});

  final AsrProfileId profile;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final card = dark ? cs.surfaceContainerHigh : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    return AlertDialog(
      backgroundColor: card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: border),
      ),
      title: Text(
        '卸载${profile.title}？',
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      content: Text(
        '将彻底删除该语音包并释放磁盘空间；另一档位插件与参数偏好会保留。',
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
      actions: [
        TextButton(
          key: const Key('settings-offline-asr-uninstall-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          key: const Key('settings-offline-asr-uninstall-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('卸载'),
        ),
      ],
    );
  }
}

class _AsrLanguageDropdown extends StatelessWidget {
  const _AsrLanguageDropdown({
    required this.value,
    required this.onSelected,
  });

  final String value;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final background = dark
        ? Colors.black.withValues(alpha: 0.24)
        : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final current = normalizeAsrLanguage(value);
    return PiliPopoverMenu<String>(
      key: const Key('settings-offline-asr-language-menu'),
      tooltip: '默认识别语种',
      width: 148,
      onSelected: onSelected,
      items: [
        for (final lang in kAsrSenseVoiceLanguages)
          PiliPopoverMenuItem(
            key: Key('asr-lang-$lang'),
            value: lang,
            label: asrLanguageLabel(lang),
            selected: lang == current,
          ),
      ],
      triggerBuilder: (context, open) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              asrLanguageLabel(current),
              style: TextStyle(fontSize: 11.5, color: cs.onSurface),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: open ? 0.5 : 0.0,
              duration: kMattePopoverEnterDuration,
              curve: kMattePopoverEnterCurve,
              child: Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final card = dark
        ? Colors.white.withValues(alpha: 0.04)
        : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final divider = _dividerColor(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 4),
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0 && children[index] is! _NoDividerBefore)
              Divider(height: 1, thickness: 1, color: divider),
            children[index],
          ],
        ],
      ),
    );
  }
}

class _NoDividerBefore extends StatelessWidget {
  const _NoDividerBefore({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

const double _kSettingRowDesktopGap = 20.0;

/// Quiet low-saturation green capsule matching the existing soft-tinted badge
/// language (no heavy border, compact height, w500 label).
class _SettingTitleBadge extends StatelessWidget {
  const _SettingTitleBadge({
    required this.label,
    this.color,
    this.badgeKey,
  });

  final String label;
  final Color? color;
  final Key? badgeKey;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = color ?? (dark ? const Color(0xFF8CC7A1) : const Color(0xFF2E7D5B));
    return Container(
      key: badgeKey ?? const Key('settings-row-badge'),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: dark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: tint.withValues(alpha: dark ? 0.24 : 0.18),
        ),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: tint,
            fontSize: 10,
            height: 1,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
          ),
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.title,
    this.subtitle,
    this.badge,
    this.badgeColor,
    this.badgeKey,
    required this.control,
  });

  final String title;
  final String? subtitle;

  /// Optional compact status badge shown immediately after [title].
  final String? badge;
  final Color? badgeColor;
  final Key? badgeKey;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(
      color: cs.onSurface,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
    );
    final titleWidget = badge == null
        ? Text(title, style: titleStyle)
        : Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
              const SizedBox(width: 6),
              _SettingTitleBadge(
                label: badge!,
                color: badgeColor,
                badgeKey: badgeKey,
              ),
            ],
          );
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        titleWidget,
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 11,
              height: 1.35,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
    return ConstrainedBox(
      key: const Key('settings-row'),
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 520) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KeyedSubtree(
                    key: const Key('settings-row-label'),
                    child: label,
                  ),
                  const SizedBox(height: 8),
                  KeyedSubtree(
                    key: const Key('settings-row-control'),
                    child: control,
                  ),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: const Key('settings-row-label'),
                    child: label,
                  ),
                ),
                const SizedBox(width: _kSettingRowDesktopGap),
                KeyedSubtree(
                  key: const Key('settings-row-control'),
                  child: control,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ShaderProfileDropdown extends StatelessWidget {
  const _ShaderProfileDropdown({required this.value, required this.onSelected});

  final UpscaleProfile value;
  final ValueChanged<UpscaleProfile> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final background = dark
        ? Colors.black.withValues(alpha: 0.24)
        : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    return PiliPopoverMenu<UpscaleProfile>(
      key: const Key('settings-shader-profile'),
      tooltip: '画质增强模式',
      width: 210,
      onSelected: onSelected,
      items: [
        for (final profile in UpscaleProfile.values)
          PiliPopoverMenuItem(
            key: Key('shader-profile-${profile.name}'),
            value: profile,
            label: profile.label,
            selected: profile == value,
          ),
      ],
      triggerBuilder: (context, open) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value.label,
              style: TextStyle(fontSize: 11.5, color: cs.onSurface),
            ),
            const SizedBox(width: 6),
            AnimatedRotation(
              turns: open ? 0.5 : 0.0,
              duration: kMattePopoverEnterDuration,
              curve: kMattePopoverEnterCurve,
              child: Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProxyField extends ConsumerStatefulWidget {
  const _ProxyField();

  @override
  ConsumerState<_ProxyField> createState() => _ProxyFieldState();
}

class _ProxyFieldState extends ConsumerState<_ProxyField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(appSettingsProvider).animeBangumiProxy,
    );
    _focus = FocusNode(debugLabel: 'Bangumi HTTP proxy');
    _focus.addListener(() {
      if (!_focus.hasFocus && mounted) {
        unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setAnimeBangumiProxy(_controller.text),
        );
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appSettingsProvider, (previous, next) {
      if (!_focus.hasFocus && _controller.text != next.animeBangumiProxy) {
        _controller.text = next.animeBangumiProxy;
      }
    });
    return SizedBox(
      width: 220,
      child: BiliTextField(
        fieldKey: const Key('anime-bangumi-proxy'),
        controller: _controller,
        focusNode: _focus,
        hintText: '留空直连',
        height: 32,
        fontSize: 11.5,
        showBorder: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (value) => unawaited(
          ref.read(appSettingsProvider.notifier).setAnimeBangumiProxy(value),
        ),
      ),
    );
  }
}

class _StorageActions extends StatelessWidget {
  const _StorageActions({
    required this.loading,
    required this.clearing,
    required this.canClear,
    required this.hasError,
    required this.onRefresh,
    required this.onClear,
  });

  final bool loading;
  final bool clearing;
  final bool canClear;
  final bool hasError;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        PiliSettingsButton(
          key: const Key('settings-refresh-storage'),
          label: hasError ? '重试' : '刷新',
          busy: loading,
          onPressed: loading ? null : () => unawaited(onRefresh()),
        ),
        PiliSettingsButton(
          key: const Key('settings-clear-cache'),
          label: '清理所选',
          busy: clearing,
          onPressed: (!canClear || clearing) ? null : () => unawaited(onClear()),
        ),
      ],
    );
  }
}

class _StorageCategoryList extends StatelessWidget {
  const _StorageCategoryList({
    required this.stats,
    required this.loading,
    required this.selected,
    required this.onToggle,
  });

  final StorageStats? stats;
  final bool loading;
  final Set<StorageCacheCategory> selected;
  final ValueChanged<StorageCacheCategory> onToggle;

  @override
  Widget build(BuildContext context) {
    const categories = StorageCacheCategory.values;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < categories.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          _StorageCategoryRow(
            category: categories[i],
            radius: m3eGroupedRadius(i, categories.length),
            bytes: stats?.bytesFor(categories[i]),
            loading: loading,
            checked: selected.contains(categories[i]),
            onTap: () => onToggle(categories[i]),
          ),
        ],
      ],
    );
  }
}

class _StorageCategoryRow extends StatefulWidget {
  const _StorageCategoryRow({
    required this.category,
    required this.radius,
    required this.bytes,
    required this.loading,
    required this.checked,
    required this.onTap,
  });

  final StorageCacheCategory category;
  final BorderRadius radius;
  final int? bytes;
  final bool loading;
  final bool checked;
  final VoidCallback onTap;

  @override
  State<_StorageCategoryRow> createState() => _StorageCategoryRowState();
}

class _StorageCategoryRowState extends State<_StorageCategoryRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final checked = widget.checked;
    final baseBg = checked
        ? Color.lerp(scheme.surfaceContainerHigh, scheme.primaryContainer, 0.16)!
        : scheme.surfaceContainer;
    final hoverBg = checked
        ? Color.lerp(scheme.surfaceContainerHigh, scheme.primaryContainer, 0.28)!
        : scheme.surfaceContainerHigh;
    final sizeText = widget.bytes != null
        ? formatStorageBytes(widget.bytes!)
        : (widget.loading ? '统计中…' : '—');
    final hasBytes = (widget.bytes ?? 0) > 0;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        key: Key('settings-cache-cat-${widget.category.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: _hovered ? hoverBg : baseBg,
            borderRadius: widget.radius,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: checked
                      ? scheme.primary
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(5),
                ),
                alignment: Alignment.center,
                child: checked
                    ? Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: scheme.onPrimary,
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.category.label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      widget.category.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                sizeText,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: hasBytes ? FontWeight.w600 : FontWeight.w500,
                  color: hasBytes && checked
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateRow extends ConsumerWidget {
  const _UpdateRow();

  String _status(UpdateState update) {
    if (update.readyToInstall) return '安装包已就绪，等待重启安装';
    if (update.verifying) return '正在校验安装包…';
    if (update.downloading) {
      return '正在下载 v${update.release?.version ?? ''} · '
          '${(update.progress * 100).toStringAsFixed(0)}%';
    }
    if (update.checking) return '正在检查更新…';
    if (update.ignored && update.release != null) {
      return '已忽略 v${update.release!.version}';
    }
    if (update.available && update.release != null) {
      return '发现新版本 v${update.release!.version}';
    }
    if (update.hasError) return '更新失败';
    if (!update.configured) return '未配置更新源';
    if (update.upToDate) return '当前已是最新版本';
    return '尚未检查';
  }

  Future<void> _check(BuildContext context, WidgetRef ref) async {
    await ref.read(updateProvider.notifier).check();
    if (!context.mounted) return;
    final state = ref.read(updateProvider);
    if (state.available) {
      await showUpdateDialog(context);
    } else if (state.hasError && state.error != null) {
      PiliToast.show(
        context,
        state.error!,
        icon: Icons.error_outline_rounded,
      );
    } else {
      PiliToast.show(
        context,
        '当前已是最新版本',
        icon: Icons.check_circle_outline_rounded,
      );
    }
  }

  Future<void> _openManualDownload(String url) async {
    if (url.isEmpty) return;
    try {
      await launchExternalBrowserUrl(url);
    } catch (_) {
      // Opening a browser is best-effort; the URL is also visible in the
      // update dialog.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider);
    final appVersion = ref.watch(appVersionProvider);
    final cs = Theme.of(context).colorScheme;
    final release = update.release;
    final busy =
        update.checking || update.downloading || update.verifying ||
        update.installing;
    final downloading = update.downloading || update.verifying;
    final canInstall = update.readyToInstall && update.downloadedPath != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingRow(
          title: '更新',
          subtitle: '${_status(update)} · ${appVersion.display}',
          control: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (canInstall)
                PiliSettingsButton(
                  key: const Key('settings-restart-update'),
                  label: update.installing ? '正在退出…' : '立即重启更新',
                  variant: PiliSettingsButtonVariant.primary,
                  onPressed: update.installing
                      ? null
                      : () => unawaited(
                          ref.read(updateProvider.notifier).installDownloaded(),
                        ),
                )
              else if (update.available && release != null)
                PiliSettingsButton(
                  key: const Key('settings-download-update'),
                  label: downloading
                      ? '查看下载进度'
                      : '立即更新 v${release.version}',
                  variant: PiliSettingsButtonVariant.primary,
                  onPressed: () => unawaited(showUpdateDialog(context)),
                ),
              if (update.hasError && release != null)
                PiliSettingsButton(
                  key: const Key('settings-update-retry'),
                  label: '重试',
                  variant: PiliSettingsButtonVariant.primary,
                  onPressed: busy
                      ? null
                      : () => unawaited(
                          ref.read(updateProvider.notifier).download(),
                        ),
                ),
              if (update.hasError &&
                  release != null &&
                  release.fallbackUrl.isNotEmpty)
                PiliSettingsButton(
                  key: const Key('settings-update-fallback'),
                  label: '切换备用源',
                  onPressed: busy
                      ? null
                      : () => unawaited(
                          ref
                              .read(updateProvider.notifier)
                              .download(preferFallback: true),
                        ),
                ),
              if (update.hasError &&
                  release != null &&
                  release.downloadUrl.isNotEmpty)
                PiliSettingsButton(
                  key: const Key('settings-update-manual'),
                  label: '手动下载',
                  onPressed: () => unawaited(
                    _openManualDownload(release.downloadUrl),
                  ),
                ),
              if (update.ignored)
                PiliSettingsButton(
                  key: const Key('settings-clear-ignored-update'),
                  label: '取消忽略',
                  onPressed: () async {
                    await ref
                        .read(updateProvider.notifier)
                        .clearIgnoredVersion();
                    await ref.read(updateProvider.notifier).check();
                  },
                ),
              if (!canInstall && !downloading)
                PiliSettingsButton(
                  key: const Key('settings-check-update'),
                  label: update.checking ? '检查中…' : '检查更新',
                  variant: update.hasError
                      ? PiliSettingsButtonVariant.primary
                      : PiliSettingsButtonVariant.secondary,
                  onPressed: busy ? null : () => unawaited(_check(context, ref)),
                ),
              PiliSettingsButton(
                key: const Key('settings-changelog'),
                label: '更新日志',
                onPressed: () => unawaited(showChangelogDialog(context)),
              ),
            ],
          ),
        ),
        if (downloading)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: update.progress,
                    minHeight: 3,
                    backgroundColor: cs.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        update.verifying
                            ? '正在校验安装包…'
                            : '${(update.progress * 100).toStringAsFixed(0)}% · '
                                  '${formatUpdateBytes(update.receivedBytes)} / '
                                  '${formatUpdateBytes(update.totalBytes)} · '
                                  '${formatUpdateSpeed(update.bytesPerSecond)} · '
                                  '${formatUpdateEta(update.etaSeconds)}'
                                  '${update.downloadSource.isEmpty ? '' : ' · ${updateSourceLabel(update.downloadSource)}'}',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                    if (update.downloading)
                      TextButton(
                        key: const Key('settings-cancel-update'),
                        onPressed: () => ref
                            .read(updateProvider.notifier)
                            .cancelDownload(),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 24),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text(
                          '取消',
                          style: TextStyle(fontSize: 10),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (update.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              update.error!,
              style: TextStyle(color: cs.error, fontSize: 10),
            ),
          ),
      ],
    );
  }
}

class _PaletteDot extends StatefulWidget {
  const _PaletteDot({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PaletteDot> createState() => _PaletteDotState();
}

class _PaletteDotState extends State<_PaletteDot> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors = widget.palette.swatch;
    return Tooltip(
      message: widget.palette.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: InkResponse(
          onTap: widget.onTap,
          radius: 14,
          child: Container(
            width: 22,
            height: 22,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: widget.selected ? cs.primary : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: AnimatedScale(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
              scale: _hover ? 1.12 : 1,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.first,
                  gradient: colors.length > 1
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: colors,
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResetConfirmDialog extends StatelessWidget {
  const _ResetConfirmDialog();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final card = dark ? cs.surfaceContainerHigh : cs.surfaceContainerLow;
    final border = dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    return AlertDialog(
      backgroundColor: card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: border),
      ),
      title: const Text(
        '恢复默认设置？',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      content: Text(
        '将清除本机保存的主题、播放与看番设置，操作不可撤销。',
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
      actions: [
        TextButton(
          key: const Key('settings-reset-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          key: const Key('settings-reset-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('恢复默认'),
        ),
      ],
    );
  }
}

Color _dividerColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? Colors.white.withValues(alpha: 0.05)
      : Colors.black.withValues(alpha: 0.05);
}
