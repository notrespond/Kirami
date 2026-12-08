import '../../models/update_manifest.dart';

/// True when the app was upgraded from a previously seen version. An empty
/// [lastSeenVersion] means a fresh install (or a settings file from before the
/// field existed); those should not receive the one-time upgrade prompt.
bool shouldShowPostUpdateHighlights({
  required String currentVersion,
  required String lastSeenVersion,
}) {
  final current = currentVersion.trim();
  final last = lastSeenVersion.trim();
  if (current.isEmpty || last.isEmpty) return false;
  return compareVersions(current, last) > 0;
}
