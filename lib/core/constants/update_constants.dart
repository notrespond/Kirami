/// Update distribution endpoints.
///
/// Both entries accept `--dart-define` overrides so a local/mock manifest can
/// be tested without touching the shipped defaults. The GitHub repository is
/// the fallback when the primary host is unreachable; an invalid/empty
/// fallback is skipped and the primary source is still used.
abstract final class UpdateConstants {
  static const String primaryManifestUrl = String.fromEnvironment(
    'KIRAMI_UPDATE_URL',
    defaultValue: 'https://kirami.otakusdremingworld.xyz/latest.json',
  );

  static const String fallbackManifestUrl = String.fromEnvironment(
    'KIRAMI_UPDATE_FALLBACK_URL',
    defaultValue:
        'https://raw.githubusercontent.com/notrespond/kirami-releases/main/latest.json',
  );

  /// Optional remote changelog. The bundled `assets/changelog.json` is always
  /// shown first, so offline/up-to-date installs never see an empty dialog.
  static const String changelogUrl = String.fromEnvironment(
    'KIRAMI_CHANGELOG_URL',
    defaultValue: 'https://kirami.otakusdremingworld.xyz/changelog.json',
  );

  static const String changelogFallbackUrl = String.fromEnvironment(
    'KIRAMI_CHANGELOG_FALLBACK_URL',
    defaultValue:
        'https://raw.githubusercontent.com/notrespond/kirami-releases/main/changelog.json',
  );

  /// The primary manifest must answer within this window before the fallback
  /// source is tried.
  static const Duration manifestTimeout = Duration(seconds: 6);
}
