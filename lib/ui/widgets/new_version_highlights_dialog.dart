import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/update_manifest.dart';
import 'changelog_dialog.dart';
import 'editorial_release_notes.dart';
import 'update_dialog_atoms.dart';

/// One-time post-upgrade summary. Closing it (or opening the full changelog)
/// invokes [onDone] so the caller can persist `lastSeenAppVersion`.
Future<void> showNewVersionHighlightsDialog(
  BuildContext context, {
  required UpdateRelease release,
  required String currentVersion,
  required VoidCallback onDone,
}) async {
  final action = await showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.46),
    builder: (_) => _HighlightsDialog(release: release),
  );
  onDone();
  if (action == 'changelog' && context.mounted) {
    await showChangelogDialog(context, initialVersion: release.version);
  }
}

class _HighlightsDialog extends StatelessWidget {
  const _HighlightsDialog({required this.release});

  final UpdateRelease release;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final maxHeight = math.min(660.0, MediaQuery.sizeOf(context).height * 0.82);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
        child: Container(
          key: const Key('new-version-highlights'),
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 28, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        VersionPill(version: release.version),
                        if (release.date.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            release.date,
                            style: TextStyle(
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.65,
                              ),
                              fontSize: 11,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                        const Spacer(),
                        UpdateCloseButton(
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Kirami 已更新至 v${release.version}',
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 22,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                      ),
                    ),
                    if (release.highlights.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        release.highlights,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 14,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: dark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(32, 20, 32, 4),
                  child: EditorialReleaseNotes(release: release),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
                child: Row(
                  children: [
                    QuietTextButton(
                      key: const Key('highlights-open-changelog'),
                      label: '查看完整更新日志',
                      onPressed: () => Navigator.of(context).pop('changelog'),
                    ),
                    const Spacer(),
                    FilledButton(
                      key: const Key('highlights-dismiss'),
                      onPressed: () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      child: const Text('知道了'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
