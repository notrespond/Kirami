import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/update/app_version.dart';
import '../../core/update/changelog_repository.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/update_manifest.dart';
import '../../providers/changelog_provider.dart';
import '../../providers/update_provider.dart';
import 'editorial_release_notes.dart';
import 'update_dialog.dart';
import 'update_dialog_atoms.dart';

Future<void> showChangelogDialog(
  BuildContext context, {
  String? initialVersion,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.46),
  builder: (_) => ChangelogDialog(initialVersion: initialVersion),
);

class ChangelogDialog extends ConsumerStatefulWidget {
  const ChangelogDialog({super.key, this.initialVersion});

  final String? initialVersion;

  @override
  ConsumerState<ChangelogDialog> createState() => _ChangelogDialogState();
}

class _ChangelogDialogState extends ConsumerState<ChangelogDialog> {
  String? _selectedVersion;
  int? _selectedIndex;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _selectedVersion = widget.initialVersion;
  }

  List<UpdateRelease> _releases(List<UpdateRelease> local) {
    final update = ref.read(updateProvider);
    return mergeChangelog([
      local,
      update.releases,
      if (update.release != null) [update.release!],
    ]);
  }

  UpdateRelease _selected(
    List<UpdateRelease> releases,
    AppVersionInfo version,
  ) {
    final requested = _selectedVersion;
    if (requested != null) {
      for (final release in releases) {
        if (release.version == requested) return release;
      }
    }
    for (final release in releases) {
      if (release.version == version.version) return release;
    }
    return releases.first;
  }

  String _logText(UpdateRelease release) {
    final buffer = StringBuffer()
      ..writeln(
        'Kirami v${release.version}${release.date.isEmpty ? '' : '（${release.date}）'}',
      );
    if (release.highlights.isNotEmpty) {
      buffer.writeln(release.highlights);
      buffer.writeln();
    }
    if (release.hasSections) {
      for (final entry in [
        ('新增', release.addedNotes),
        ('优化', release.improvedNotes),
        ('修复', release.fixedNotes),
      ]) {
        if (entry.$2.isEmpty) continue;
        buffer.writeln('【${entry.$1}】');
        for (final item in entry.$2) {
          buffer.writeln('• $item');
        }
        buffer.writeln();
      }
    } else {
      for (final item in release.notes) {
        buffer.writeln('• $item');
      }
    }
    return buffer.toString().trimRight();
  }

  Future<void> _copy(UpdateRelease release) async {
    await Clipboard.setData(ClipboardData(text: _logText(release)));
    if (!mounted) return;
    PiliToast.show(
      context,
      '本版更新日志已复制',
      icon: Icons.check_circle_outline_rounded,
    );
  }

  Future<void> _openReleasePage(UpdateRelease release) async {
    final url = release.releaseNotesUrl.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      PiliToast.show(context, '本版本未提供发布页', icon: Icons.info_outline_rounded);
      return;
    }
    try {
      await Process.start('cmd', ['/c', 'start', '', url], runInShell: true);
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        '无法打开发布页：$error',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(changelogProvider);
    final update = ref.watch(updateProvider);
    final version = ref.watch(appVersionProvider);
    final local = async.asData?.value ?? const <UpdateRelease>[];
    final releases = _releases(local);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final maxHeight = math.min(640.0, MediaQuery.sizeOf(context).height * 0.82);
    final Widget content;
    if (releases.isEmpty) {
      content = _EmptyChangelog(
        loading: async.isLoading,
        onRetry: () => ref.read(changelogProvider.notifier).refresh(),
      );
    } else {
      final selected = _selected(releases, version);
      final currentIndex = math.max(
        0,
        releases.indexWhere((r) => r.version == selected.version),
      );
      _selectedIndex ??= currentIndex;
      final bodyKey = ValueKey('changelog-body-${selected.version}');

      content = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 188,
            child: ColoredBox(
              color: cs.surfaceContainerLow,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 22, 18, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '版本更新日志',
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '历史版本',
                          style: TextStyle(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      itemCount: releases.length,
                      itemBuilder: (context, index) {
                        final release = releases[index];
                        return _VersionEntry(
                          key: Key('changelog-version-${release.version}'),
                          release: release,
                          selected: release.version == selected.version,
                          current: release.version == version.version,
                          onTap: () {
                            if (release.version == selected.version) return;
                            setState(() {
                              _selectedIndex = index;
                              _direction = index > currentIndex ? 1 : -1;
                              _selectedVersion = release.version;
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ClipRect(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 260),
                            reverseDuration: const Duration(milliseconds: 260),
                            layoutBuilder: (currentChild, previousChildren) =>
                                Stack(
                                  alignment: Alignment.topLeft,
                                  children: [
                                    ...previousChildren,
                                    ?currentChild,
                                  ],
                                ),
                            transitionBuilder: (child, animation) {
                              final isIncoming = child.key == bodyKey;
                              if (isIncoming) {
                                final inCurve = CurvedAnimation(
                                  parent: animation,
                                  curve: const Interval(
                                    0.32,
                                    1.0,
                                    curve: Curves.easeOutCubic,
                                  ),
                                );
                                final inOffset = Tween<Offset>(
                                  begin: Offset(0, 0.035 * _direction),
                                  end: Offset.zero,
                                ).animate(inCurve);
                                return FadeTransition(
                                  opacity: inCurve,
                                  child: SlideTransition(
                                    position: inOffset,
                                    child: child,
                                  ),
                                );
                              }
                              final outCurve = CurvedAnimation(
                                parent: animation,
                                curve: const Interval(
                                  0.70,
                                  1.0,
                                  curve: Curves.easeInCubic,
                                ),
                              );
                              final outOffset = Tween<Offset>(
                                begin: Offset(0, -0.025 * _direction),
                                end: Offset.zero,
                              ).animate(outCurve);
                              return FadeTransition(
                                opacity: outCurve,
                                child: SlideTransition(
                                  position: outOffset,
                                  child: child,
                                ),
                              );
                            },
                            child: RepaintBoundary(
                              key: bodyKey,
                              child: SingleChildScrollView(
                                primary: false,
                                padding: const EdgeInsets.fromLTRB(
                                  28,
                                  24,
                                  28,
                                  4,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(right: 40),
                                      child: Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          VersionPill(version: selected.version),
                                          if (selected.version ==
                                              version.version)
                                            StatusTag(
                                              label: '当前版本',
                                              background: cs.primary.withValues(
                                                alpha: 0.14,
                                              ),
                                              foreground: cs.primary,
                                            ),
                                          if (selected.version ==
                                              releases.first.version)
                                            StatusTag(
                                              label: '最新',
                                              background: cs.onSurface
                                                  .withValues(alpha: 0.08),
                                              foreground: cs.onSurfaceVariant,
                                            ),
                                          if (selected.channel == 'preview')
                                            StatusTag(
                                              label: '预览版',
                                              background: cs.onSurface
                                                  .withValues(alpha: 0.08),
                                              foreground: cs.onSurfaceVariant,
                                            ),
                                          if (selected.mandatory)
                                            StatusTag(
                                              label: '重要更新',
                                              background: cs.primary.withValues(
                                                alpha: 0.14,
                                              ),
                                              foreground: cs.primary,
                                            ),
                                          if (selected.date.isNotEmpty)
                                            Text(
                                              selected.date,
                                              style: TextStyle(
                                                color: cs.onSurfaceVariant
                                                    .withValues(alpha: 0.65),
                                                fontSize: 11,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      'v${selected.version} 更新内容',
                                      style: TextStyle(
                                        color: cs.onSurface,
                                        fontSize: 22,
                                        height: 1.25,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.1,
                                      ),
                                    ),
                                    if (selected.highlights.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        selected.highlights,
                                        style: TextStyle(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 14,
                                          height: 1.55,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 20),
                                    Container(
                                      height: 1,
                                      color: dark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.black.withValues(
                                              alpha: 0.06,
                                            ),
                                    ),
                                    const SizedBox(height: 20),
                                    EditorialReleaseNotes(release: selected),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 20,
                        right: 24,
                        child: UpdateCloseButton(
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 16, 28, 24),
                  child: Row(
                    children: [
                      QuietTextButton(
                        key: const Key('changelog-copy'),
                        label: '复制本版日志',
                        onPressed: () => _copy(selected),
                      ),
                      const SizedBox(width: 4),
                      QuietTextButton(
                        key: const Key('changelog-release-page'),
                        label: '查看发布页',
                        onPressed: selected.releaseNotesUrl.isEmpty
                            ? null
                            : () => _openReleasePage(selected),
                      ),
                      const Spacer(),
                      if (update.available &&
                          selected.version == update.release?.version)
                        FilledButton(
                          key: const Key('changelog-update'),
                          onPressed: () {
                            final navigator = Navigator.of(context);
                            navigator.pop();
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (navigator.mounted) {
                                showUpdateDialog(navigator.context);
                              }
                            });
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            shape: const StadiumBorder(),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          child: const Text('立即更新'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 760, maxHeight: maxHeight),
        child: Container(
          key: const Key('changelog-dialog'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.black.withValues(alpha: 0.06),
              strokeAlign: BorderSide.strokeAlignInside,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.38 : 0.16),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: content,
        ),
      ),
    );
  }
}

class _VersionEntry extends StatefulWidget {
  const _VersionEntry({
    super.key,
    required this.release,
    required this.selected,
    required this.current,
    required this.onTap,
  });

  final UpdateRelease release;
  final bool selected;
  final bool current;
  final VoidCallback onTap;

  @override
  State<_VersionEntry> createState() => _VersionEntryState();
}

class _VersionEntryState extends State<_VersionEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: widget.selected
                ? cs.primary.withValues(alpha: 0.12)
                : _hover
                ? cs.onSurface.withValues(alpha: 0.05)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.selected ? 14 : 10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'v${widget.release.version}',
                    style: TextStyle(
                      color: widget.selected ? cs.primary : cs.onSurface,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  AnimatedScale(
                    scale: widget.current ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: widget.current ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: cs.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.release.date.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  widget.release.date,
                  style: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    fontSize: 10.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyChangelog extends StatelessWidget {
  const _EmptyChangelog({required this.loading, required this.onRetry});

  final bool loading;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 300,
      child: Center(
        child: loading
            ? const PiliLoader.page()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '更新日志加载失败。',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试'),
                  ),
                ],
              ),
      ),
    );
  }
}
