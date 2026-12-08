import 'package:package_info_plus/package_info_plus.dart';

/// Version metadata read from the running Windows executable.
class AppVersionInfo {
  const AppVersionInfo({required this.version, required this.buildNumber});

  /// Honest fallback when the platform cannot report a version. An empty
  /// version is treated as "unknown" and never used for update comparisons.
  const AppVersionInfo.unknown() : version = '', buildNumber = 0;

  final String version;
  final int buildNumber;

  bool get known => version.trim().isNotEmpty;
  String get display => known ? 'v$version' : '版本未知';
}

Future<AppVersionInfo>? _cached;

/// Reads the version once per process. `pubspec.yaml`'s `version` is copied
/// into the Windows version resource by the Flutter build, so no version is
/// hard-coded in Dart.
Future<AppVersionInfo> loadAppVersion() => _cached ??= _loadAppVersion();

Future<AppVersionInfo> _loadAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = info.version.trim();
    if (version.isEmpty) return const AppVersionInfo.unknown();
    return AppVersionInfo(
      version: version,
      buildNumber: int.tryParse(info.buildNumber.trim()) ?? 0,
    );
  } catch (_) {
    // A failed read stays retryable instead of poisoning the update check.
    _cached = null;
    return const AppVersionInfo.unknown();
  }
}
