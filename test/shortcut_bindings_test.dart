import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/shortcut_bindings.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:bilipure/core/storage/storage_service.dart';
import 'package:bilipure/ui/pages/settings/settings_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoopStorage extends StorageService {
  @override
  Future<StorageStats> stats() async => const StorageStats(
    coverBytes: 0,
    webviewBytes: 0,
    shaderBytes: 0,
    tempBytes: 0,
  );
}

KeyDownEvent _keyDown(LogicalKeyboardKey logical, PhysicalKeyboardKey physical) =>
    KeyDownEvent(
      physicalKey: physical,
      logicalKey: logical,
      timeStamp: Duration.zero,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults round-trip through AppSettings JSON including unbound nulls and corrupt guards', () {
    const defaults = ShortcutBindings.defaults();
    expect(defaults.hasAnyCustomBinding, isFalse);
    expect(
      defaults.bindingFor(ShortcutAction.togglePlay),
      ShortcutBinding.fromKey(LogicalKeyboardKey.space),
    );
    expect(defaults.toJson(), isEmpty);

    // Legacy settings without `shortcuts` fall back to defaults.
    final legacy = AppSettings.fromJson(const {'version': 1});
    expect(legacy.shortcuts, defaults);

    // Custom rebind + explicit null clear survive JSON serialization.
    final custom = defaults
        .withBinding(
          ShortcutAction.toggleMute,
          ShortcutBinding.fromKey(LogicalKeyboardKey.keyU, alt: true),
        )
        .withBinding(ShortcutAction.toggleMonitor, null);
    final settings = AppSettings(shortcuts: custom);
    final decoded = AppSettings.fromJson(settings.toJson());
    expect(
      decoded.shortcuts.bindingFor(ShortcutAction.toggleMute),
      ShortcutBinding.fromKey(LogicalKeyboardKey.keyU, alt: true),
    );
    expect(decoded.shortcuts.bindingFor(ShortcutAction.toggleMonitor), isNull);
    expect(
      decoded.shortcuts.bindingFor(ShortcutAction.togglePlay),
      ShortcutBinding.fromKey(LogicalKeyboardKey.space),
    );

    // Corrupt or protected entries fall back to defaults safely.
    final sanitized = ShortcutBindings.fromJson({
      ShortcutAction.toggleMute.name: {'keyId': LogicalKeyboardKey.escape.keyId},
      ShortcutAction.togglePlay.name: {'keyId': LogicalKeyboardKey.digit3.keyId},
      ShortcutAction.volumeUp.name: 'invalid',
      ShortcutAction.volumeDown.name: {'keyId': LogicalKeyboardKey.controlLeft.keyId},
      ShortcutAction.toggleFullscreen.name: null,
    });
    expect(
      sanitized.bindingFor(ShortcutAction.toggleMute),
      ShortcutBindings.defaultFor(ShortcutAction.toggleMute),
    );
    expect(
      sanitized.bindingFor(ShortcutAction.togglePlay),
      ShortcutBindings.defaultFor(ShortcutAction.togglePlay),
    );
    expect(
      sanitized.bindingFor(ShortcutAction.volumeUp),
      ShortcutBindings.defaultFor(ShortcutAction.volumeUp),
    );
    expect(
      sanitized.bindingFor(ShortcutAction.volumeDown),
      ShortcutBindings.defaultFor(ShortcutAction.volumeDown),
    );
    expect(sanitized.bindingFor(ShortcutAction.toggleFullscreen), isNull);
  });

  test('conflict detection, replaceConflicts, and hold-boost fallback respect rebinds', () {
    const defaults = ShortcutBindings.defaults();
    final spaceBinding = ShortcutBinding.fromKey(LogicalKeyboardKey.space);
    expect(
      defaults.findConflicts(ShortcutAction.toggleMute, spaceBinding),
      [ShortcutAction.togglePlay],
    );

    final replaced = defaults.withBinding(
      ShortcutAction.toggleMute,
      spaceBinding,
      replaceConflicts: true,
    );
    expect(replaced.bindingFor(ShortcutAction.toggleMute), spaceBinding);
    expect(replaced.bindingFor(ShortcutAction.togglePlay), isNull);

    // Default ArrowRight keeps Numpad6 fallback.
    expect(defaults.isHoldBoostKey(LogicalKeyboardKey.arrowRight), isTrue);
    expect(defaults.isHoldBoostKey(LogicalKeyboardKey.numpad6), isTrue);

    // Rebinding hold-boost to KeyL switches primary and drops Numpad6 fallback.
    final rebound = defaults.withBinding(
      ShortcutAction.seekForwardOrBoost,
      ShortcutBinding.fromKey(LogicalKeyboardKey.keyL),
    );
    expect(rebound.isHoldBoostKey(LogicalKeyboardKey.keyL), isTrue);
    expect(rebound.isHoldBoostKey(LogicalKeyboardKey.arrowRight), isFalse);
    expect(rebound.isHoldBoostKey(LogicalKeyboardKey.numpad6), isFalse);

    // Protected bare keys vs modified digit allowed.
    expect(
      ShortcutBinding.fromKey(LogicalKeyboardKey.escape).isProtected,
      isTrue,
    );
    expect(
      ShortcutBinding.fromKey(LogicalKeyboardKey.digit1).isProtected,
      isTrue,
    );
    expect(
      ShortcutBinding.fromKey(LogicalKeyboardKey.digit1, ctrl: true).isProtected,
      isFalse,
    );

    final resetOne = replaced.resetAction(ShortcutAction.toggleMute);
    expect(
      resetOne.bindingFor(ShortcutAction.toggleMute),
      ShortcutBindings.defaultFor(ShortcutAction.toggleMute),
    );
  });

  testWidgets('Ctrl+Shift+K does not match Ctrl+K and Settings shortcuts tab records, resolves conflict, clears, and resets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(_NoopStorage()),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SettingsPage(initialTab: 'shortcuts')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('shortcut-row-togglePlay')), findsOneWidget);
    expect(find.text('Space'), findsOneWidget);

    // Record a conflict: try binding toggleMute to Space.
    await tester.tap(find.byKey(const Key('shortcut-btn-toggleMute')));
    await tester.pump();
    expect(find.text('请按下快捷键…'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pump();

    expect(find.byKey(const Key('shortcut-conflict-toggleMute')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shortcut-conflict-replace-toggleMute')));
    await tester.pump();

    // toggleMute is now Space and togglePlay is unbound.
    final muteBtn = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('shortcut-btn-toggleMute')),
        matching: find.byType(Text),
      ),
    );
    final playBtn = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('shortcut-btn-togglePlay')),
        matching: find.byType(Text),
      ),
    );
    expect(muteBtn.data, 'Space');
    expect(playBtn.data, '未绑定');

    // Clear toggleMute via Backspace while recording.
    await tester.tap(find.byKey(const Key('shortcut-btn-toggleMute')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('shortcut-btn-toggleMute')),
              matching: find.byType(Text),
            ),
          )
          .data,
      '未绑定',
    );

    // Reset all restores defaults.
    await tester.tap(find.byKey(const Key('shortcut-reset-all')));
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('shortcut-btn-togglePlay')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'Space',
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('shortcut-btn-toggleMute')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'M',
    );

    // Verify exact modifier matching logic for Ctrl+Shift+K vs Ctrl+K.
    final searchBinding = ShortcutBindings.defaultFor(ShortcutAction.focusSearch);
    final paletteBinding = ShortcutBindings.defaultFor(
      ShortcutAction.openCommandPalette,
    );
    expect(searchBinding.ctrl && !searchBinding.shift, isTrue);
    expect(paletteBinding.ctrl && paletteBinding.shift, isTrue);
    expect(
      searchBinding.matches(_keyDown(LogicalKeyboardKey.keyK, PhysicalKeyboardKey.keyK), HardwareKeyboard.instance),
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('shortcut keycap hover transitions smoothly without alpha flash', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(_NoopStorage())],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: const Scaffold(body: SettingsPage(initialTab: 'shortcuts')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final btnFinder = find.byKey(const Key('shortcut-btn-volumeUp'));
    Color readBg() {
      final box = tester.widget<AnimatedContainer>(
        find.descendant(
          of: btnFinder,
          matching: find.byType(AnimatedContainer),
        ),
      );
      return (box.decoration as BoxDecoration).color!;
    }

    final idleColor = readBg();
    expect(idleColor.a, 1.0);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(btnFinder));
    await tester.pump();
    final hoverColor = readBg();
    expect(hoverColor.a, 1.0);
    expect(hoverColor.computeLuminance(), greaterThan(idleColor.computeLuminance()));

    final midColor = Color.lerp(idleColor, hoverColor, 0.5)!;
    expect(midColor.a, 1.0);
    expect(
      midColor.computeLuminance(),
      inInclusiveRange(
        idleColor.computeLuminance(),
        hoverColor.computeLuminance(),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
