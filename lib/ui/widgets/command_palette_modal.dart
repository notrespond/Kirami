import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/player/active_player_registry.dart';
import '../../core/player/playback_session_controller.dart';
import '../../core/player/shader_service.dart';
import '../../core/player/video_link.dart';
import '../../core/router/kirami_page_transitions.dart';
import '../../models/app_settings.dart';
import '../../providers/account_provider.dart';
import '../../providers/app_providers.dart';
import '../../providers/app_settings_provider.dart';
import '../../providers/player_providers.dart';
import '../../providers/preview_playback_provider.dart';
import '../../providers/profile_provider.dart';
import 'bili_text_field.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

Future<void> showCommandPalette(
  BuildContext context,
  WidgetRef ref, {
  String? initialQuery,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭命令中心',
    barrierColor: Colors.black.withValues(alpha: 0.38),
    transitionDuration: KiramiDesktopFadeTransitionBuilder.enterDuration,
    pageBuilder: (context, animation, secondaryAnimation) {
      return CommandPaletteModal(initialQuery: initialQuery);
    },
    transitionBuilder: KiramiDesktopFadeTransitionBuilder.buildRouteTransitions,
  );
}

class CommandPaletteModal extends ConsumerStatefulWidget {
  const CommandPaletteModal({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<CommandPaletteModal> createState() =>
      _CommandPaletteModalState();
}

class _CommandPaletteModalState extends ConsumerState<CommandPaletteModal> {
  late final TextEditingController _input;
  final FocusNode _focus = FocusNode(debugLabel: 'Command palette');
  String? _clipboardBvid;
  String? _error;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.initialQuery ?? '')
      ..addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    unawaited(_readClipboard());
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _input
      ..removeListener(_onChanged)
      ..dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() => _selectedIndex = 0);

  bool _onKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || !_focus.hasFocus) return false;
    // While an IME composition is active the arrow keys move the candidate
    // window; consuming them here would break Chinese/Japanese input.
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return false;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return true;
    }
    return false;
  }

  Future<void> _readClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (!mounted) return;
      setState(() {
        _clipboardBvid = extractBvid(text);
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '无法读取剪贴板：$error');
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop();
  }

  void _goPlayer(String bvid) {
    final router = GoRouter.of(context);
    _close();
    router.go('/player?bvid=$bvid');
  }

  String? get _targetBvid =>
      ref.read(playbackSessionProvider).videoSession?.video?.bvid ??
      ActivePlayerRegistry.session?.video?.bvid ??
      ActivePlayerRegistry.lastBvid ??
      ref.read(previewPlaybackProvider).bvid ??
      _clipboardBvid;

  void _showError(String message) {
    setState(() => _error = message);
  }

  Future<void> _setShader(UpscaleProfile profile) async {
    ref.read(appSettingsProvider.notifier).setShaderProfile(profile);
    final session =
        ref.read(playbackSessionProvider).videoSession ??
        ActivePlayerRegistry.session;
    if (session != null) await session.setShaderProfile(profile);
    _close();
  }

  void _toggleMonitorMode() {
    if (ref.read(monitorModeProvider)) {
      ref.read(monitorModeProvider.notifier).setValue(false);
      _close();
      return;
    }
    final bvid = _targetBvid;
    if (bvid == null) {
      _showError('请先打开一个视频，再启用监视器模式');
      return;
    }
    if (ref.read(immersivePlayerProvider)) {
      ref.read(immersivePlayerProvider.notifier).setValue(false);
      ref.read(desktopWindowProvider).setFullScreen(false);
    }
    final router = GoRouter.of(context);
    ref.read(monitorModeProvider.notifier).setValue(true);
    _close();
    router.go('/player?bvid=$bvid');
  }

  Future<void> _startPip() async {
    final playback = ref.read(playbackSessionProvider);
    try {
      if (await playback.triggerActivePagePip()) {
        if (mounted) _close();
        return;
      }
      if (playback.pipActive && playback.hasSession) {
        if (mounted) _close();
        return;
      }
      final bvid = _targetBvid;
      if (bvid == null) {
        _showError('请先打开一个视频，再开启小窗画中画');
        return;
      }
      final session = ActivePlayerRegistry.session;
      final title = session?.video?.title ?? '小窗播放';
      final cover = session?.video?.pic ?? '';
      final started = await playback.startStandaloneVideoPip(
        bvid,
        title: title,
        coverUrl: cover,
      );
      if (!mounted) return;
      if (!started) {
        _showError('无法开启小窗');
        return;
      }
      final router = GoRouter.of(context);
      _close();
      router.go('/');
    } catch (error) {
      if (mounted) _showError('无法开启小窗：$error');
    }
  }

  void _moveSelection(int delta) {
    final raw = _input.text.trim();
    final length = raw.startsWith('>')
        ? _commands
              .where((item) => item.label.contains(raw.substring(1).trim()))
              .length
        : _commands.length;
    if (length == 0) return;
    setState(() {
      _selectedIndex = (_selectedIndex + delta).clamp(0, length - 1);
    });
  }

  Future<void> _submit() async {
    // Enter that commits an IME candidate must not also run the command.
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return;
    final raw = _input.text.trim();
    if (raw.startsWith('>')) {
      final commands = _commands
          .where((item) => item.label.contains(raw.substring(1).trim()))
          .toList();
      if (commands.isEmpty) return;
      final command = commands[_selectedIndex.clamp(0, commands.length - 1)];
      if (command.enabled) command.onSelect(context, ref);
      return;
    }
    if (raw.startsWith('@')) {
      final keyword = raw.substring(1).trim();
      if (keyword.isEmpty) {
        final account = ref.read(accountProvider).asData?.value;
        final router = GoRouter.of(context);
        _close();
        router.go(account == null ? '/vip' : '/profile?mid=${account.mid}');
        return;
      }
      try {
        final users = await ref.read(profileUserSearchProvider(keyword).future);
        if (!mounted) return;
        if (users.isEmpty) {
          PiliToast.show(context, '没有找到匹配的 UP 主');
          return;
        }
        final router = GoRouter.of(context);
        final mid = users.first.mid;
        _close();
        router.go('/profile?mid=$mid');
      } catch (error) {
        if (!mounted) return;
        PiliToast.show(context, 'UP 主搜索失败：$error');
      }
      return;
    }
    final bvid = extractBvid(raw) ?? (raw.isEmpty ? _clipboardBvid : null);
    if (bvid != null) {
      _goPlayer(bvid);
      return;
    }
    if (raw.isEmpty) return;
    final router = GoRouter.of(context);
    _close();
    router.go(Uri(path: '/search', queryParameters: {'q': raw}).toString());
  }

  List<_PaletteCommand> get _commands => [
    _PaletteCommand(
      icon: Icons.contrast_rounded,
      label: '切换深浅色模式',
      detail:
          '当前：${ref.read(appSettingsProvider).themeMode == ThemeMode.dark ? '深色' : '浅色'} · ${ref.read(appSettingsProvider).palette.label}',
      enabled: true,
      onSelect: (context, ref) {
        ref.read(appSettingsProvider.notifier).toggleThemeMode();
        _close();
      },
    ),
    _PaletteCommand(
      icon: Icons.hd_rounded,
      label: '切换画质增强：Anime4K',
      detail: null,
      enabled: true,
      onSelect: (_, _) => unawaited(_setShader(UpscaleProfile.anime4k)),
    ),
    _PaletteCommand(
      icon: Icons.auto_awesome_rounded,
      label: '切换画质增强：FSR + CAS',
      detail: null,
      enabled: true,
      onSelect: (_, _) => unawaited(_setShader(UpscaleProfile.videoFsr)),
    ),
    _PaletteCommand(
      icon: Icons.monitor_rounded,
      label: '开启 / 关闭 窗框级监视器模式 (W)',
      detail: '隐藏顶栏与侧栏，视频画面 100% 贴合窗口边缘',
      enabled: true,
      onSelect: (_, _) => _toggleMonitorMode(),
    ),
    _PaletteCommand(
      icon: Icons.picture_in_picture_alt_rounded,
      label: '开启右下角小窗画中画',
      detail: null,
      enabled: true,
      onSelect: (_, _) => unawaited(_startPip()),
    ),
    _PaletteCommand(
      icon: Icons.person_search_rounded,
      label: '@访问 UP 主空间',
      detail: null,
      enabled: true,
      onSelect: (context, ref) {
        final account = ref.read(accountProvider).asData?.value;
        final router = GoRouter.of(context);
        _close();
        router.go(account == null ? '/vip' : '/profile?mid=${account.mid}');
      },
    ),
    _PaletteCommand(
      icon: Icons.settings_rounded,
      label: '打开设置',
      detail: null,
      enabled: true,
      onSelect: (context, ref) {
        final router = GoRouter.of(context);
        _close();
        router.go('/settings');
      },
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final raw = _input.text.trim();
    final commandMode = raw.startsWith('>');
    final mentionMode = raw.startsWith('@');
    final profileCommand = _commands.where(
      (item) => item.label.startsWith('@'),
    );
    final filtered = commandMode
        ? _commands
              .where((item) => item.label.contains(raw.substring(1).trim()))
              .toList()
        : mentionMode
        ? profileCommand.toList()
        : _commands;
    final selected = filtered.isEmpty
        ? 0
        : _selectedIndex.clamp(0, filtered.length - 1);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(512, MediaQuery.sizeOf(context).width - 32),
          maxHeight: math.min(480, MediaQuery.sizeOf(context).height * 0.72),
        ),
        child: Material(
          color: Colors.transparent,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _close,
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.12),
                    width: 1.5,
                    strokeAlign: BorderSide.strokeAlignInside,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: BiliTextField(
                                fieldKey: const Key('command-palette-input'),
                                controller: _input,
                                focusNode: _focus,
                                hintText: '搜索视频、番剧、UP 主，或输入 > / @',
                                height: 44,
                                fontSize: 13.5,
                                borderRadius: BorderRadius.circular(10),
                                fillColor: Colors.transparent,
                                showBorder: false,
                                padding: EdgeInsets.zero,
                                onSubmitted: (_) => _submit(),
                              ),
                            ),
                            const _CommandKeyHint(label: 'ESC'),
                          ],
                        ),
                      ),
                      if (_clipboardBvid != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                          child: InkWell(
                            key: const Key('clipboard-sniffer-banner'),
                            onTap: () => _goPlayer(_clipboardBvid!),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.content_paste_go_rounded,
                                    color: cs.onSecondaryContainer,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '检测到剪贴板视频链接 · 回车直达播放',
                                    style: TextStyle(
                                      color: cs.onSecondaryContainer,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Text(
                            _error!,
                            style: TextStyle(color: cs.error, fontSize: 11),
                          ),
                        ),
                      Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                      ),
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          children: [
                            if (filtered.isEmpty)
                              const _PaletteNotice(
                                icon: Icons.search_off_rounded,
                                title: '没有可用命令',
                                description: '试试 > 切换深浅色模式，或直接输入 BV 号。',
                              )
                            else
                              for (
                                var index = 0;
                                index < filtered.length;
                                index++
                              )
                                _CommandRow(
                                  command: filtered[index],
                                  selected: index == selected,
                                  onTap: filtered[index].enabled
                                      ? () => filtered[index].onSelect(
                                          context,
                                          ref,
                                        )
                                      : null,
                                ),
                            if (!commandMode && !mentionMode)
                              _CommandRow(
                                command: _PaletteCommand(
                                  icon: Icons.play_circle_outline_rounded,
                                  label: raw.isEmpty
                                      ? '输入 BV 号或搜索关键词'
                                      : '打开 BV / 搜索：$raw',
                                  detail: _clipboardBvid == null
                                      ? '支持 BV 号、视频链接与关键词'
                                      : '剪贴板：BV${_clipboardBvid!.substring(2)}',
                                  enabled:
                                      raw.isNotEmpty || _clipboardBvid != null,
                                  onSelect: (_, _) => _submit(),
                                ),
                                selected: false,
                                onTap: raw.isNotEmpty || _clipboardBvid != null
                                    ? _submit
                                    : null,
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.25),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              'Ctrl K 打开 · ESC 关闭',
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 10.5,
                              ),
                            ),
                            const Spacer(),
                            const _CommandKeyHint(label: 'ENTER'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    );
  }
}

class _PaletteCommand {
  const _PaletteCommand({
    required this.icon,
    required this.label,
    required this.detail,
    required this.enabled,
    required this.onSelect,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final bool enabled;
  final void Function(BuildContext context, WidgetRef ref) onSelect;
}

class _CommandRow extends StatelessWidget {
  const _CommandRow({
    required this.command,
    required this.selected,
    required this.onTap,
  });

  final _PaletteCommand command;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: selected ? cs.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Icon(
                  command.icon,
                  size: 18,
                  color: command.enabled ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        command.label,
                        style: TextStyle(
                          color: command.enabled
                              ? cs.onSurface
                              : cs.onSurfaceVariant,
                          fontSize: 12.5,
                        ),
                      ),
                      if (command.detail != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          command.detail!,
                          style: TextStyle(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: _CommandKeyHint(label: 'Enter ↵'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteNotice extends StatelessWidget {
  const _PaletteNotice({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: cs.onSurface, fontSize: 12.5),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 10.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommandKeyHint extends StatelessWidget {
  const _CommandKeyHint({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: cs.onSurfaceVariant,
          fontSize: 9,
          fontFamily: 'JetBrains Mono',
        ),
      ),
    );
  }
}
