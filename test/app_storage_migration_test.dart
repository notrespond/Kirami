import 'dart:io';

import 'package:bilipure/core/storage/app_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<Directory> _temp(String name) async =>
    Directory.systemTemp.createTemp('bilipure-migration-$name-');

Future<void> _writeCookies(
  Directory root,
  String session,
) async {
  final dir = Directory(p.join(root.path, 'cookies', 'ie0_ps1'));
  await dir.create(recursive: true);
  await File(p.join(dir.path, '.domains')).writeAsString(
    '{"bilibili.com":{"/":{"SESSDATA":"$session","buvid3":"buvid"}}}',
  );
  await File(p.join(dir.path, '.index')).writeAsString('["api.bilibili.com"]');
}

void main() {
  test('copies a legacy login and missing user files into a new root', () async {
    final current = await _temp('current');
    final legacy = await _temp('legacy');
    addTearDown(() => current.delete(recursive: true));
    addTearDown(() => legacy.delete(recursive: true));
    await _writeCookies(current, '');
    await _writeCookies(legacy, 'legacy-session');
    await File(p.join(legacy.path, 'account_profile.json')).writeAsString('{}');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{}');
    await File(p.join(legacy.path, 'history.json')).writeAsString('[]');

    await AppStorage.migrateLegacyData(current, legacyDirectory: legacy);

    final domains = await File(
      p.join(current.path, 'cookies', 'ie0_ps1', '.domains'),
    ).readAsString();
    expect(domains, contains('legacy-session'));
    expect(File(p.join(current.path, 'account_profile.json')).existsSync(), isTrue);
    expect(File(p.join(current.path, 'settings.json')).existsSync(), isTrue);
    expect(File(p.join(current.path, 'history.json')).existsSync(), isTrue);
    expect(
      File(p.join(current.path, AppStorage.migrationMarker)).existsSync(),
      isTrue,
    );
  });

  test('keeps an existing current login and only fills missing files', () async {
    final current = await _temp('current-session');
    final legacy = await _temp('legacy-session');
    addTearDown(() => current.delete(recursive: true));
    addTearDown(() => legacy.delete(recursive: true));
    await _writeCookies(current, 'current-session');
    await _writeCookies(legacy, 'legacy-session');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"x":1}');

    await AppStorage.migrateLegacyData(current, legacyDirectory: legacy);

    final domains = await File(
      p.join(current.path, 'cookies', 'ie0_ps1', '.domains'),
    ).readAsString();
    expect(domains, contains('current-session'));
    expect(domains, isNot(contains('legacy-session')));
    expect(
      await File(p.join(current.path, 'settings.json')).readAsString(),
      '{"x":1}',
    );
  });

  test('copies the pre-rename product folder into Kirami once', () async {
    final parent = await _temp('renamed-parent');
    addTearDown(() => parent.delete(recursive: true));
    final current = Directory(p.join(parent.path, 'Kirami'))..createSync();
    final legacy = Directory(p.join(parent.path, 'PiliPala'))..createSync();
    await _writeCookies(legacy, 'renamed-session');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":1}');
    await File(
      p.join(legacy.path, 'account_profile.json'),
    ).writeAsString('{"mid":2}');

    await AppStorage.migrateRenamedAppData(current);

    final domains = await File(
      p.join(current.path, 'cookies', 'ie0_ps1', '.domains'),
    ).readAsString();
    expect(domains, contains('renamed-session'));
    expect(
      await File(p.join(current.path, 'settings.json')).readAsString(),
      '{"v":1}',
    );
    expect(
      File(p.join(current.path, AppStorage.renamedMigrationMarker)).existsSync(),
      isTrue,
    );

    // A later write to the new folder must not be overwritten by a retry.
    await File(p.join(current.path, 'settings.json')).writeAsString('{"v":2}');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":3}');
    await AppStorage.migrateRenamedAppData(current);
    expect(
      await File(p.join(current.path, 'settings.json')).readAsString(),
      '{"v":2}',
    );
  });

  test('rename migration ignores roots that are not named Kirami', () async {
    final parent = await _temp('renamed-other');
    addTearDown(() => parent.delete(recursive: true));
    final current = Directory(p.join(parent.path, 'Cache'))..createSync();
    final legacy = Directory(p.join(parent.path, 'PiliPala'))..createSync();
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":1}');

    await AppStorage.migrateRenamedAppData(current);

    expect(
      File(p.join(current.path, 'settings.json')).existsSync(),
      isFalse,
    );
  });

  test('does not migrate twice and no-ops without a legacy root', () async {
    final current = await _temp('marker');
    final legacy = await _temp('marker-legacy');
    addTearDown(() => current.delete(recursive: true));
    addTearDown(() => legacy.delete(recursive: true));
    await _writeCookies(legacy, 'legacy-session');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":1}');

    await AppStorage.migrateLegacyData(current, legacyDirectory: legacy);
    final settings = File(p.join(current.path, 'settings.json'));
    await settings.writeAsString('{"v":2}');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":3}');
    await AppStorage.migrateLegacyData(current, legacyDirectory: legacy);
    expect(await settings.readAsString(), '{"v":2}');

    final missing = Directory(p.join(legacy.path, 'missing'));
    final empty = await _temp('empty');
    addTearDown(() => empty.delete(recursive: true));
    await AppStorage.migrateLegacyData(empty, legacyDirectory: missing);
    expect(
      File(p.join(empty.path, AppStorage.migrationMarker)).existsSync(),
      isFalse,
    );
  });

  test('copies the older BiliPure product folder into Kirami', () async {
    final parent = await _temp('renamed-older');
    addTearDown(() => parent.delete(recursive: true));
    final current = Directory(p.join(parent.path, 'Kirami'))..createSync();
    final legacy = Directory(p.join(parent.path, 'BiliPure'))..createSync();
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":4}');
    await File(p.join(legacy.path, 'history.json')).writeAsString('[]');

    await AppStorage.migrateRenamedAppData(current);

    expect(
      await File(p.join(current.path, 'settings.json')).readAsString(),
      '{"v":4}',
    );
    expect(File(p.join(current.path, 'history.json')).existsSync(), isTrue);
    expect(
      File(p.join(current.path, AppStorage.renamedOlderMigrationMarker))
          .existsSync(),
      isTrue,
    );
  });

  test('synchronously renames BiliPureData into KiramiData', () async {
    final parent = await _temp('sync-rename');
    addTearDown(() => parent.delete(recursive: true));
    final legacy = Directory(p.join(parent.path, 'BiliPureData'))
      ..createSync();
    final target = Directory(p.join(parent.path, 'KiramiData'));
    await _writeCookies(legacy, 'sync-session');
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":5}');
    await File(
      p.join(legacy.path, 'account_profile.json'),
    ).writeAsString('{"mid":2}');
    final vip = Directory(p.join(legacy.path, 'vip_webview', 'EBWebView'))
      ..createSync(recursive: true);
    await File(p.join(vip.path, 'marker')).writeAsString('cache');

    final ok = AppStorage.migrateDataDirectorySync(legacy, target);

    expect(ok, isTrue);
    expect(legacy.existsSync(), isFalse);
    expect(
      File(p.join(target.path, 'settings.json')).readAsStringSync(),
      '{"v":5}',
    );
    expect(
      File(p.join(target.path, 'account_profile.json')).readAsStringSync(),
      '{"mid":2}',
    );
    expect(
      File(p.join(target.path, 'vip_webview', 'EBWebView', 'marker'))
          .readAsStringSync(),
      'cache',
    );
    expect(
      File(p.join(target.path, AppStorage.dataDirMigrationMarker)).existsSync(),
      isTrue,
    );
  });

  test('fills a non-empty KiramiData without overwriting newer files', () async {
    final parent = await _temp('sync-merge');
    addTearDown(() => parent.delete(recursive: true));
    final legacy = Directory(p.join(parent.path, 'BiliPureData'))
      ..createSync();
    final target = Directory(p.join(parent.path, 'KiramiData'))
      ..createSync();
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":1}');
    await File(p.join(legacy.path, 'history.json')).writeAsString('[]');
    await File(p.join(target.path, 'settings.json')).writeAsString('{"v":2}');

    final ok = AppStorage.migrateDataDirectorySync(legacy, target);

    expect(ok, isTrue);
    expect(
      File(p.join(target.path, 'settings.json')).readAsStringSync(),
      '{"v":2}',
    );
    expect(File(p.join(target.path, 'history.json')).existsSync(), isTrue);
    expect(
      File(p.join(target.path, AppStorage.dataDirMigrationMarker)).existsSync(),
      isTrue,
    );
  });

  test('reattempts an incomplete copy on the next launch', () async {
    final parent = await _temp('sync-retry');
    addTearDown(() => parent.delete(recursive: true));
    final legacy = Directory(p.join(parent.path, 'BiliPureData'))
      ..createSync();
    final target = Directory(p.join(parent.path, 'KiramiData'))..createSync();
    await File(p.join(legacy.path, 'settings.json')).writeAsString('{"v":1}');
    await File(p.join(legacy.path, 'history.json')).writeAsString('[]');
    // Simulate a previous partial copy: target has one file but no marker.
    await File(p.join(target.path, 'settings.json')).writeAsString('{"v":1}');

    final ok = AppStorage.migrateDataDirectorySync(legacy, target);

    expect(ok, isTrue);
    expect(File(p.join(target.path, 'history.json')).existsSync(), isTrue);
    expect(
      File(p.join(target.path, AppStorage.dataDirMigrationMarker)).existsSync(),
      isTrue,
    );
  });

  test('sync migration ignores missing legacy data', () async {
    final parent = await _temp('sync-missing');
    addTearDown(() => parent.delete(recursive: true));
    final legacy = Directory(p.join(parent.path, 'BiliPureData'));
    final target = Directory(p.join(parent.path, 'KiramiData'));

    final ok = AppStorage.migrateDataDirectorySync(legacy, target);

    expect(ok, isFalse);
    expect(target.existsSync(), isFalse);
  });
}
