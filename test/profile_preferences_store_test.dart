import 'dart:io';

import 'package:bilipure/core/storage/profile_preferences_store.dart';
import 'package:bilipure/models/profile_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile preferences round-trip and defaults', () async {
    final directory = await Directory.systemTemp.createTemp(
      'kirami-profile-prefs-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = ProfilePreferencesStore(directory: directory);

    expect(await store.load(), const ProfilePreferences());

    const saved = ProfilePreferences(
      defaultTab: 3,
      showUid: false,
      showIp: false,
      showStats: false,
      headerStyle: ProfileHeaderStyle.topPhoto,
      density: ProfileGridDensity.compact,
    );
    await store.save(saved);
    final loaded = await store.load();
    expect(loaded.defaultTab, 3);
    expect(loaded.showUid, isFalse);
    expect(loaded.showIp, isFalse);
    expect(loaded.showStats, isFalse);
    expect(loaded.headerStyle, ProfileHeaderStyle.topPhoto);
    expect(loaded.density, ProfileGridDensity.compact);

    final file = File('${directory.path}/profile_preferences.json');
    await file.writeAsString('{"defaultTab": 99, "unknown": true}');
    final fallback = await store.load();
    expect(fallback.defaultTab, 3);
    expect(fallback.showUid, isTrue);
  });
}
