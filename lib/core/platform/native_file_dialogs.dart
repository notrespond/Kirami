import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

const _fileDialogChannel = MethodChannel('bilipure/file_dialogs');
bool _dialogInFlight = false;

Future<String?> _invokeNativeDialog(
  String method,
  Map<String, Object?> arguments,
  Future<String?> Function() fallback,
) async {
  if (_dialogInFlight) return null;
  _dialogInFlight = true;
  try {
    if (!kIsWeb && Platform.isWindows) {
      try {
        return await _fileDialogChannel.invokeMethod<String>(method, arguments);
      } on PlatformException catch (error) {
        if (error.code == 'busy') return null;
        rethrow;
      } on MissingPluginException {
        // Fallback when running under tests or an embedding without the runner bridge.
      }
    }
    return await fallback();
  } finally {
    _dialogInFlight = false;
  }
}

/// Opens a native save-file dialog on a dedicated Windows STA thread so the
/// UI/platform loop cannot freeze, falling back to `file_selector` elsewhere.
Future<String?> pickSaveFilePath({
  String title = '保存文件',
  required String suggestedName,
  String confirmButtonText = '保存',
  String? defaultExtension,
  String filterLabel = '文件',
  List<String> extensions = const [],
}) => _invokeNativeDialog(
  'showSaveFileDialog',
  <String, Object?>{
    'title': title,
    'suggestedName': suggestedName,
    'confirmButtonText': confirmButtonText,
    'defaultExtension': ?defaultExtension,
    'filterLabel': filterLabel,
    'extensions': extensions,
  },
  () async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      confirmButtonText: confirmButtonText,
      acceptedTypeGroups: [
        if (extensions.isNotEmpty)
          XTypeGroup(label: filterLabel, extensions: extensions),
      ],
    );
    return location?.path;
  },
);

/// Opens a native folder-picker dialog on a dedicated Windows STA thread so
/// Flutter's message loop remains responsive.
Future<String?> pickDirectoryPath({
  String title = '选择文件夹',
  String? initialDirectory,
  String? confirmButtonText,
}) => _invokeNativeDialog(
  'showDirectoryDialog',
  <String, Object?>{
    'title': title,
    if (initialDirectory != null && initialDirectory.isNotEmpty)
      'initialDirectory': initialDirectory,
    if (confirmButtonText != null && confirmButtonText.isNotEmpty)
      'confirmButtonText': confirmButtonText,
  },
  () => getDirectoryPath(
    initialDirectory: initialDirectory != null && initialDirectory.isNotEmpty
        ? initialDirectory
        : null,
    confirmButtonText: confirmButtonText,
  ),
);

/// Opens a native open-file dialog on a dedicated Windows STA thread so
/// Flutter's message loop remains responsive.
Future<String?> pickOpenFilePath({
  String title = '选择文件',
  String? initialDirectory,
  String? confirmButtonText,
  String? filterLabel,
  List<String> extensions = const [],
}) => _invokeNativeDialog(
  'showOpenFileDialog',
  <String, Object?>{
    'title': title,
    if (initialDirectory != null && initialDirectory.isNotEmpty)
      'initialDirectory': initialDirectory,
    if (confirmButtonText != null && confirmButtonText.isNotEmpty)
      'confirmButtonText': confirmButtonText,
    if (filterLabel != null && filterLabel.isNotEmpty)
      'filterLabel': filterLabel,
    if (extensions.isNotEmpty) 'extensions': extensions,
  },
  () async {
    final file = await openFile(
      initialDirectory: initialDirectory != null && initialDirectory.isNotEmpty
          ? initialDirectory
          : null,
      confirmButtonText: confirmButtonText,
      acceptedTypeGroups: extensions.isEmpty
          ? const []
          : [XTypeGroup(label: filterLabel ?? '文件', extensions: extensions)],
    );
    return file?.path;
  },
);
