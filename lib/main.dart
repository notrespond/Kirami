import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/storage/app_storage.dart';
import 'core/update/app_version.dart';
import 'core/storage/image_cache.dart';
import 'core/storage/mini_pip_preferences_store.dart';
import 'core/storage/player_volume_store.dart';
import 'core/storage/profile_preferences_store.dart';
import 'core/storage/settings_store.dart';
import 'core/window/desktop_window.dart';
import 'models/app_settings.dart';
import 'models/profile_preferences.dart';
import 'providers/app_providers.dart';
import 'providers/app_settings_provider.dart';
import 'providers/mini_pip_provider.dart';
import 'providers/player_volume_provider.dart';
import 'providers/profile_preferences_provider.dart';
import 'providers/update_provider.dart';
import 'services/window_resize_controller.dart';
import 'utils/memory_probe.dart';

Future<void> main() async {
  // Must run before settings, SQLite and WebView2 initialization: the app's
  // executable-adjacent data root changes from BiliPureData to KiramiData.
  try {
    AppStorage.migrateLegacyDataDirIfNeeded();
  } catch (error) {
    debugPrint('[storage] legacy data directory migration failed: $error');
  }
  final startup = Stopwatch()..start();
  void trace(String phase) {
    debugPrint('[startup] $phase ${startup.elapsedMilliseconds}ms');
  }

  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 300
    ..maximumSizeBytes = 64 * 1024 * 1024;
  MemoryProbe.ensureRegistered();
  trace('binding');
  WindowResizeController.instance.initialize();
  trace('resize-controller');
  // MediaKit / libmpv is deliberately initialized after the first frame: it
  // loads a 29 MB DLL synchronously, which antivirus scans can stretch into
  // seconds with no window on screen. PlayerEngine.ensureMediaKitReady() is the
  // idempotent guard every player entry point awaits.
  try {
    final root = await AppStorage.resolveRoot();
    trace('storage-root');
    try {
      // The product rename moves the path_provider folder; copy it first so a
      // stale executable-directory fallback cannot win over newer AppData.
      await AppStorage.migrateRenamedAppData(root);
    } catch (error) {
      debugPrint('迁移旧品牌数据目录失败：$error');
    }
    try {
      await AppStorage.migrateLegacyData(root);
    } catch (error) {
      debugPrint('迁移旧数据目录失败：$error');
    }
    trace('migrations');
    configureBiliImageCache(root);
  } catch (error) {
    debugPrint('初始化图片缓存目录失败，将使用应用数据目录回退：$error');
  }
  final store = SettingsStore();
  final profilePreferencesStore = ProfilePreferencesStore();
  final playerVolumeStore = PlayerVolumeStore();
  final miniPipStore = MiniPipPreferencesStore();
  final miniPipWidthFuture = miniPipStore.loadWidth();
  // Start the asynchronous settings read before the window's frameless style
  // transition. The first native title-bar call costs ~120 ms of one-time DWM
  // setup; the file read runs on the IO thread meanwhile, so its latency is
  // hidden instead of paid sequentially.
  final settingsFuture = store.load();
  final settingsExistedFuture = store.exists();
  final profilePreferencesFuture = profilePreferencesStore.load();
  final playerVolumesFuture = playerVolumeStore.load();
  final desktop = DesktopWindow.initialize();
  trace('window');
  AppSettings initial;
  try {
    initial = await settingsFuture;
  } catch (error) {
    debugPrint('读取设置失败，使用默认设置：$error');
    initial = const AppSettings();
  }
  bool settingsExisted;
  try {
    settingsExisted = await settingsExistedFuture;
  } catch (_) {
    settingsExisted = false;
  }
  ProfilePreferences initialProfilePreferences;
  try {
    initialProfilePreferences = await profilePreferencesFuture;
  } catch (error) {
    debugPrint('读取个人主页偏好失败，使用默认值：$error');
    initialProfilePreferences = const ProfilePreferences();
  }
  Map<String, PlayerVolumeEntry> initialVolumes;
  try {
    initialVolumes = await playerVolumesFuture;
  } catch (error) {
    debugPrint('读取独立音量记录失败，使用默认值：$error');
    initialVolumes = const {};
  }
  double miniPipWidth;
  try {
    miniPipWidth = await miniPipWidthFuture ?? MiniPipState.defaultWidth;
  } catch (_) {
    miniPipWidth = MiniPipState.defaultWidth;
  }
  trace('settings');
  // Read the executable's real version resource (synced from pubspec by the
  // Flutter build). A failure stays "unknown" instead of inventing a number.
  final appVersion = await loadAppVersion();
  trace('app-version');
  runApp(
    ProviderScope(
      // Fail fast: login/storage errors must surface immediately instead of
      // being retried silently while the QR dialog waits.
      retry: (_, _) => null,
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        settingsStoreProvider.overrideWithValue(store),
        initialSettingsProvider.overrideWithValue(initial),
        settingsExistedAtStartupProvider.overrideWithValue(settingsExisted),
        profilePreferencesStoreProvider.overrideWithValue(
          profilePreferencesStore,
        ),
        initialProfilePreferencesProvider.overrideWithValue(
          initialProfilePreferences,
        ),
        playerVolumeStoreProvider.overrideWithValue(playerVolumeStore),
        initialPlayerVolumesProvider.overrideWithValue(initialVolumes),
        miniPipPreferencesStoreProvider.overrideWithValue(miniPipStore),
        initialMiniPipWidthProvider.overrideWithValue(miniPipWidth),
        appVersionProvider.overrideWithValue(appVersion),
      ],
      child: const BiliPureApp(),
    ),
  );
  trace('runApp');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    trace('first-frame');
    desktop.show();
    trace('window-show');
  });
}
