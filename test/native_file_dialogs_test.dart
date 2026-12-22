import 'dart:async';
import 'dart:io';

import 'package:bilipure/core/platform/native_file_dialogs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Windows directory and open-file dialogs bridge via bilipure/file_dialogs without re-entry or busy throws',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      if (!Platform.isWindows) return;

      const channel = MethodChannel('bilipure/file_dialogs');
      final calls = <MethodCall>[];
      Completer<String?>? gate;
      String? nextResult = r'D:\Kirami\Downloads';

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (gate != null) return gate.future;
            return nextResult;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final dir = await pickDirectoryPath(
        title: '选择下载目录',
        initialDirectory: r'C:\Users\demo\Videos',
        confirmButtonText: '选择此目录',
      );
      expect(dir, r'D:\Kirami\Downloads');
      expect(calls, hasLength(1));
      expect(calls.single.method, 'showDirectoryDialog');
      expect(Map<Object?, Object?>.from(calls.single.arguments as Map), {
        'title': '选择下载目录',
        'initialDirectory': r'C:\Users\demo\Videos',
        'confirmButtonText': '选择此目录',
      });

      calls.clear();
      nextResult = null;
      final cancelledDir = await pickDirectoryPath(title: '选择下载目录');
      expect(cancelledDir, isNull);
      expect(calls.single.method, 'showDirectoryDialog');

      calls.clear();
      nextResult = r'C:\sources\rules.json';
      final file = await pickOpenFilePath(
        title: '导入 Kirami 源',
        initialDirectory: r'C:\sources',
        confirmButtonText: '导入',
        filterLabel: 'Kirami 源',
        extensions: const ['json'],
      );
      expect(file, r'C:\sources\rules.json');
      expect(calls.single.method, 'showOpenFileDialog');
      expect(Map<Object?, Object?>.from(calls.single.arguments as Map), {
        'title': '导入 Kirami 源',
        'initialDirectory': r'C:\sources',
        'confirmButtonText': '导入',
        'filterLabel': 'Kirami 源',
        'extensions': ['json'],
      });

      // Re-entrant dialog calls (even across different modes) return null while in flight.
      calls.clear();
      gate = Completer<String?>();
      final pendingDir = pickDirectoryPath();
      await Future<void>.delayed(Duration.zero);
      final concurrentOpen = await pickOpenFilePath(extensions: const ['json']);
      expect(concurrentOpen, isNull);
      expect(calls, hasLength(1));
      gate.complete(null);
      expect(await pendingDir, isNull);
      gate = null;

      // Native 'busy' response maps to clean null cancellation.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(code: 'busy', message: 'already open');
          });
      expect(await pickDirectoryPath(), isNull);
      expect(await pickOpenFilePath(), isNull);
    },
  );
}
