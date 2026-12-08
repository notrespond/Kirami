import 'dart:io';

import 'package:path/path.dart' as p;

Future<String?> lookupExecutableOnPath(String executableName) async {
  final query = executableName.endsWith('.exe')
      ? executableName.substring(0, executableName.length - 4)
      : executableName;
  try {
    final result = await Process.run('where.exe', [query]);
    if (result.exitCode != 0) return null;
    for (final line in '${result.stdout}'.split(RegExp(r'[\r\n]+'))) {
      final path = line.trim();
      if (path.isNotEmpty && await File(path).exists()) return path;
    }
  } catch (_) {}
  return null;
}

/// Locates a bundled Windows executable next to the running binary first,
/// falling back to `PATH` lookup when provided.
Future<String?> locateBundledExecutable(
  String executableName, {
  List<String> subDirectories = const ['tools'],
  List<String>? searchDirectories,
  Future<String?> Function()? pathLookup,
}) async {
  final exeDir = p.dirname(Platform.resolvedExecutable);
  final dirs =
      searchDirectories ??
      [exeDir, for (final sub in subDirectories) p.join(exeDir, sub)];
  for (final dir in dirs) {
    final file = File(p.join(dir, executableName));
    if (await file.exists()) return file.path;
  }
  if (pathLookup != null) return pathLookup();
  return lookupExecutableOnPath(executableName);
}
