import 'dart:convert';

import 'package:bilipure/core/update/app_version.dart';
import 'package:bilipure/core/update/changelog_repository.dart';
import 'package:bilipure/core/update/update_highlights.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:bilipure/providers/changelog_provider.dart';
import 'package:bilipure/providers/update_provider.dart';
import 'package:bilipure/ui/widgets/changelog_dialog.dart';
import 'package:bilipure/ui/widgets/new_version_highlights_dialog.dart';
import 'package:bilipure/ui/widgets/update_dialog_atoms.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _current = UpdateRelease(
  version: '0.1.2',
  date: '2026-12-01',
  notes: [],
  downloadUrl: 'https://example.com/Kirami-Setup-0.1.2-x64.exe',
  sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  buildNumber: 3,
  highlights: '收藏夹与个人空间升级。',
  releaseNotesUrl:
      'https://github.com/notrespond/pilipala-releases/releases/tag/v0.1.2',
  sections: {
    'added': ['新增收藏夹管理'],
    'improved': ['优化返回 Tab 保活'],
    'fixed': ['修复失效统计'],
  },
);

const _preview = UpdateRelease(
  version: '0.1.3',
  date: '2026-12-02',
  notes: [],
  downloadUrl: 'https://example.com/Kirami-Setup-0.1.3-x64.exe',
  sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  channel: 'preview',
  buildNumber: 4,
  highlights: '预览通道测试。',
  sections: {
    'added': ['预览版专属功能'],
  },
);

class _FakeChangelogController extends ChangelogController {
  _FakeChangelogController(this.releases);

  final List<UpdateRelease> releases;

  @override
  Future<List<UpdateRelease>> build() async => releases;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled changelog is structured and available offline', () async {
    final raw = await rootBundle.loadString('assets/changelog.json');
    final releases = parseUpdateReleases(jsonDecode(raw));
    expect(releases, isNotEmpty);
    final current = releases.firstWhere((item) => item.version == '0.1.2');
    expect(current.hasSections, isTrue);
    expect(current.highlights, isNotEmpty);
    expect(current.addedNotes, isNotEmpty);
    expect(current.releaseNotesUrl, startsWith('https://'));
  });

  test('legacy changelog arrays still parse', () {
    final releases = parseUpdateReleases({
      'releases': [
        {
          'version': '0.1.0',
          'changelog': ['旧版条目一', '旧版条目二'],
        },
      ],
    });
    expect(releases.single.notes, ['旧版条目一', '旧版条目二']);
    expect(releases.single.hasSections, isFalse);
  });

  test('merges local and remote logs by version', () {
    const local = UpdateRelease(
      version: '0.1.2',
      date: '',
      notes: ['local'],
      downloadUrl: '',
      sha256: '',
    );
    const remote = UpdateRelease(
      version: '0.1.2',
      date: '2026-12-01',
      notes: ['remote'],
      downloadUrl: '',
      sha256: '',
      highlights: '远程亮点',
    );
    final merged = mergeChangelog([
      [local],
      [remote],
    ]);
    expect(merged.single.highlights, '远程亮点');
  });

  test('post-update highlights only trigger for a newer seen version', () {
    expect(
      shouldShowPostUpdateHighlights(
        currentVersion: '0.1.2',
        lastSeenVersion: '0.1.1',
      ),
      isTrue,
    );
    expect(
      shouldShowPostUpdateHighlights(
        currentVersion: '0.1.2',
        lastSeenVersion: '0.1.2',
      ),
      isFalse,
    );
    expect(
      shouldShowPostUpdateHighlights(
        currentVersion: '0.1.2',
        lastSeenVersion: '',
      ),
      isFalse,
    );
    expect(
      shouldShowPostUpdateHighlights(
        currentVersion: '0.1.1',
        lastSeenVersion: '0.1.2',
      ),
      isFalse,
    );
  });

  testWidgets('changelog dialog switches versions and copies a section', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map?)?['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          changelogProvider.overrideWith(
            () => _FakeChangelogController([_preview, _current]),
          ),
          appVersionProvider.overrideWithValue(
            const AppVersionInfo(version: '0.1.3', buildNumber: 4),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showChangelogDialog(context),
                child: const Text('open-changelog'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-changelog'));
    await tester.pumpAndSettle();
    expect(find.text('版本更新日志'), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('预览版'), findsOneWidget);
    expect(find.text('预览版专属功能'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    // Status tags live in the header row and shrink-wrap their content instead
    // of stretching across the summary.
    final currentTag = find.widgetWithText(StatusTag, '当前版本');
    expect(currentTag, findsOneWidget);
    expect(tester.getSize(currentTag).height, 22);
    expect(tester.getSize(currentTag).width, lessThan(80));
    final tagTop = tester.getTopLeft(currentTag).dy;
    expect(tagTop, lessThan(tester.getTopLeft(find.text('v0.1.3 更新内容')).dy));
    final headerDate = find.descendant(
      of: find.byType(Wrap),
      matching: find.text('2026-12-02'),
    );
    expect(headerDate, findsOneWidget);
    expect(
      tester.getTopRight(currentTag).dx,
      lessThanOrEqualTo(tester.getTopLeft(headerDate).dx),
    );

    await tester.tap(find.text('v0.1.2'));
    await tester.pumpAndSettle();
    expect(find.text('新增'), findsOneWidget);
    expect(find.text('优化'), findsOneWidget);
    expect(find.text('修复'), findsOneWidget);
    expect(find.text('新增收藏夹管理'), findsOneWidget);
    await tester.tap(find.byKey(const Key('changelog-copy')));
    await tester.pump();
    expect(copied, contains('【新增】'));
    expect(copied, contains('新增收藏夹管理'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('new version highlights dialog dismisses once', (tester) async {
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showNewVersionHighlightsDialog(
                context,
                release: _current,
                currentVersion: '0.1.2',
                onDone: () => done = true,
              ),
              child: const Text('open-highlights'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-highlights'));
    await tester.pumpAndSettle();
    expect(find.text('Kirami 已更新至 v0.1.2'), findsOneWidget);
    expect(find.text('收藏夹与个人空间升级。'), findsOneWidget);
    expect(find.text('新增收藏夹管理'), findsOneWidget);
    expect(find.byKey(const Key('new-version-highlights')), findsOneWidget);
    await tester.tap(find.byKey(const Key('highlights-dismiss')));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.byKey(const Key('new-version-highlights')), findsNothing);
  });

  testWidgets(
    'changelog dialog transitions strictly exit before entering without ghosting or blinking fixed chrome',
    (tester) async {
      final longVersion = UpdateRelease(
        version: '0.1.1',
        date: '2026-11-30',
        notes: const [],
        downloadUrl: 'https://example.com/Kirami-Setup-0.1.1-x64.exe',
        sha256: 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        buildNumber: 2,
        highlights: '长列表滚动重置测试版本。',
        sections: {
          'added': List.generate(20, (i) => '功能条目 ${i + 1}：补充播放器与详情页体验优化'),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            changelogProvider.overrideWith(
              () => _FakeChangelogController([_preview, _current, longVersion]),
            ),
            appVersionProvider.overrideWithValue(
              const AppVersionInfo(version: '0.1.3', buildNumber: 4),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ChangelogDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> assertZeroGhostingSteps() async {
        for (final stepMs in [20, 40, 20, 4, 20, 60, 120]) {
          await tester.pump(Duration(milliseconds: stepMs));
          final fades = tester
              .widgetList<FadeTransition>(
                find.descendant(
                  of: find.byType(AnimatedSwitcher),
                  matching: find.byType(FadeTransition),
                ),
              )
              .where((f) => f.opacity.value > 0.001)
              .toList();
          expect(
            fades.length,
            lessThanOrEqualTo(1),
            reason:
                'Ghosting detected: ${fades.length} visible fades simultaneously',
          );
          expect(
            find.descendant(
              of: find.byType(AnimatedSwitcher),
              matching: find.byKey(const Key('changelog-copy')),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byType(AnimatedSwitcher),
              matching: find.byType(UpdateCloseButton),
            ),
            findsNothing,
          );
        }
      }

      // Switch down to older version (0.1.3 -> 0.1.2).
      await tester.tap(find.byKey(const Key('changelog-version-0.1.2')));
      await assertZeroGhostingSteps();
      await tester.pumpAndSettle();
      expect(find.text('v0.1.2 更新内容'), findsOneWidget);

      // Switch down to 0.1.1, scroll down, then switch back up to 0.1.2.
      await tester.tap(find.byKey(const Key('changelog-version-0.1.1')));
      await tester.pumpAndSettle();
      final scrollFinder = find.descendant(
        of: find.byType(AnimatedSwitcher),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(scrollFinder.last, const Offset(0, -300));
      await tester.pumpAndSettle();

      // Switch up to newer version (0.1.1 -> 0.1.2) and verify scroll resets.
      await tester.tap(find.byKey(const Key('changelog-version-0.1.2')));
      await assertZeroGhostingSteps();
      await tester.pumpAndSettle();
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: scrollFinder.last,
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.pixels, 0);

      // Rapid back-and-forth switch settles cleanly without exceptions.
      await tester.tap(find.byKey(const Key('changelog-version-0.1.3')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const Key('changelog-version-0.1.1')));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.byKey(const Key('changelog-version-0.1.2')));
      await tester.pumpAndSettle();
      expect(find.text('v0.1.2 更新内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
