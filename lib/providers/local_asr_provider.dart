import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/asr/local_asr_plugin_manager.dart';
import '../core/asr/local_asr_subtitle_controller.dart';
import '../core/asr/subtitle_translator.dart';
import '../core/security/dpapi_secret_store.dart';
import '../models/app_settings.dart';
import 'app_settings_provider.dart';

final translatorSecretStoreProvider = Provider<SecretStore>(
  (ref) => FileDpapiSecretStore(),
);

class TranslatorApiKeyController extends ChangeNotifier {
  TranslatorApiKeyController({
    required this._store,
    required this._translator,
  });

  final SecretStore _store;
  final OpenAiSubtitleTranslator _translator;

  bool _hydrated = false;
  bool _hasKey = false;
  String _maskedKey = '';

  bool get hydrated => _hydrated;
  bool get isSupported => _store.isAvailable;
  bool get hasKey => _hasKey;
  String get maskedKey => _maskedKey;

  Future<void> initialize() async {
    if (_hydrated) return;
    final key = await _store.read();
    _hydrated = true;
    _hasKey = key != null && key.isNotEmpty;
    _maskedKey = _hasKey ? maskApiKey(key!) : '';
    _translator.updateConfig(
      apiKey: _hasKey ? key : '',
      clearApiKey: !_hasKey,
    );
    notifyListeners();
  }

  Future<void> saveKey(String rawKey) async {
    final trimmed = rawKey.trim();
    if (trimmed.isEmpty) {
      await clearKey();
      return;
    }
    await _store.write(trimmed);
    _hydrated = true;
    _hasKey = true;
    _maskedKey = maskApiKey(trimmed);
    _translator.updateConfig(apiKey: trimmed);
    notifyListeners();
  }

  Future<void> clearKey() async {
    await _store.clear();
    _hydrated = true;
    _hasKey = false;
    _maskedKey = '';
    _translator.updateConfig(clearApiKey: true);
    notifyListeners();
  }
}

final subtitleTranslatorProvider =
    ChangeNotifierProvider<OpenAiSubtitleTranslator>((ref) {
      final initial = ref.read(appSettingsProvider);
      final translator = OpenAiSubtitleTranslator(
        preset: TranslatorProviderPreset.fromId(
          initial.offlineAsrTranslateProvider,
        ),
        baseUrl: initial.offlineAsrTranslateBaseUrl,
        model: initial.offlineAsrTranslateModel,
      );
      ref.listen<AppSettings>(appSettingsProvider, (previous, next) {
        translator.updateConfig(
          preset: TranslatorProviderPreset.fromId(
            next.offlineAsrTranslateProvider,
          ),
          baseUrl: next.offlineAsrTranslateBaseUrl,
          model: next.offlineAsrTranslateModel,
        );
      });
      return translator;
    });

final translatorApiKeyProvider =
    ChangeNotifierProvider<TranslatorApiKeyController>((ref) {
      final store = ref.read(translatorSecretStoreProvider);
      final translator = ref.read(subtitleTranslatorProvider);
      final controller = TranslatorApiKeyController(
        store: store,
        translator: translator,
      );
      unawaited(controller.initialize());
      return controller;
    });

final localAsrPluginManagerProvider =
    ChangeNotifierProvider<LocalAsrPluginManager>((ref) {
      final manager = LocalAsrPluginManager();
      // Hydrate from local disk immediately at provider creation (zero
      // network); the initial phase is [hydrating] and listeners are notified
      // when verification finishes.
      unawaited(manager.initialize());
      return manager;
    });

final localAsrControllerProvider =
    ChangeNotifierProvider<LocalAsrController>((ref) {
      // Read (not watch): manager progress/state notifications must not
      // recreate the session controller or its running sidecar.
      final manager = ref.read(localAsrPluginManagerProvider);
      final translator = ref.read(subtitleTranslatorProvider);
      // Ensure DPAPI key hydrates alongside the controller.
      ref.read(translatorApiKeyProvider);
      final initial = ref.read(appSettingsProvider);
      final controller = LocalAsrController(
        manager: manager,
        translator: translator,
        fontSize: initial.biliSubtitleFontSize,
        bgOpacity: initial.biliSubtitleBgOpacity,
        threads: initial.offlineAsrThreads,
        defaultLanguage: initial.offlineAsrDefaultLanguage,
        preferGpu: initial.offlineAsrPreferGpu,
        translateEnabled: initial.offlineAsrTranslateEnabled,
        bilingual: initial.offlineAsrBilingual,
        onTranslateEnabledChanged: (value) => unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setOfflineAsrTranslateEnabled(value),
        ),
        onBilingualChanged: (value) => unawaited(
          ref.read(appSettingsProvider.notifier).setOfflineAsrBilingual(value),
        ),
      );
      ref.listen<AppSettings>(appSettingsProvider, (previous, next) {
        controller.updatePreferences(
          fontSize: next.biliSubtitleFontSize,
          bgOpacity: next.biliSubtitleBgOpacity,
          threads: next.offlineAsrThreads,
          defaultLanguage: next.offlineAsrDefaultLanguage,
          preferGpu: next.offlineAsrPreferGpu,
          translateEnabled: next.offlineAsrTranslateEnabled,
          bilingual: next.offlineAsrBilingual,
        );
      });
      return controller;
    });

/// Eagerly hydrates local ASR plugin state at app startup so the settings page
/// and player CC menus never observe a stale `notInstalled` default before
/// disk verification completes (zero network dependency).
final localAsrBootstrapProvider = Provider<void>((ref) {
  final manager = ref.read(localAsrPluginManagerProvider);
  unawaited(manager.ensureReady());
});
