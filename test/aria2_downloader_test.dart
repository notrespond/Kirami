import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilipure/core/download/aria2_downloader.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    required this.stdoutController,
    required this.stderrController,
    required this.exitCompleter,
  });

  final StreamController<List<int>> stdoutController;
  final StreamController<List<int>> stderrController;
  final Completer<int> exitCompleter;
  bool killed = false;

  @override
  Future<int> get exitCode => exitCompleter.future;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  int get pid => 12345;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!exitCompleter.isCompleted) {
      exitCompleter.complete(-1);
    }
    if (!stdoutController.isClosed) unawaited(stdoutController.close());
    if (!stderrController.isClosed) unawaited(stderrController.close());
    return true;
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('aria2-test-');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('parseDownloadedBytes parses aria2 progress units', () {
    expect(
      Aria2Downloader.parseDownloadedBytes(
        '[#15d304 22MiB/30MiB(73%) CN:14 DL:8.6MiB ETA:2s]',
      ),
      22 * 1024 * 1024,
    );
    expect(
      Aria2Downloader.parseDownloadedBytes(
        '[#15d304 512.5KiB/1MiB(50%) CN:8 DL:1MiB]',
      ),
      (512.5 * 1024).round(),
    );
    expect(
      Aria2Downloader.parseDownloadedBytes(
        '[#15d304 1.5GiB/2GiB(75%) CN:16]',
      ),
      (1.5 * 1024 * 1024 * 1024).round(),
    );
    expect(Aria2Downloader.parseDownloadedBytes('Download complete'), isNull);
  });

  test('buildArguments configures multi-connection and headers', () {
    final args = Aria2Downloader.buildArguments(
      url: 'https://cdn.example.com/video.m4s',
      outputPath: '${dir.path}/v.video.m4s',
      headers: const {
        'Referer': 'https://www.bilibili.com',
        'User-Agent': 'UA',
      },
    );
    expect(args, containsAll(['-x16', '-s16', '-k1M', '--disable-ipv6=true']));
    expect(args, contains('--out=v.video.m4s'));
    expect(args, contains('--header=Referer: https://www.bilibili.com'));
    expect(args, contains('--header=User-Agent: UA'));
    expect(args.last, 'https://cdn.example.com/video.m4s');
  });

  test('returns false when aria2c binary is missing', () async {
    final downloader = Aria2Downloader(
      searchDirectories: const [],
      pathLookup: () async => null,
    );
    final handled = await downloader.download(
      url: 'https://cdn.example.com/v.m4s',
      outputPath: '${dir.path}/v.m4s',
      headers: const {},
      onProgress: (_) {},
    );
    expect(handled, isFalse);
  });

  test('streams CR-delimited progress, deletes .aria2 and completes', () async {
    final outPath = '${dir.path}/v.m4s';
    final progress = <int>[];
    final downloader = Aria2Downloader(
      searchDirectories: const [],
      pathLookup: () async => 'aria2c-fake',
      starter: (exe, args) async {
        final out = StreamController<List<int>>();
        final err = StreamController<List<int>>();
        final done = Completer<int>();
        Future<void>.microtask(() async {
          await File(outPath).writeAsBytes(List.filled(4096, 1));
          await File('$outPath.aria2').writeAsString('ctrl');
          out.add(utf8.encode('[#1 1KiB/4KiB(25%) CN:16 DL:1MiB]\r'));
          out.add(utf8.encode('[#1 2KiB/4KiB(50%) CN:16 DL:2MiB]\r'));
          await out.close();
          await err.close();
          done.complete(0);
        });
        return _FakeProcess(
          stdoutController: out,
          stderrController: err,
          exitCompleter: done,
        );
      },
    );

    final handled = await downloader.download(
      url: 'https://cdn.example.com/v.m4s',
      outputPath: outPath,
      headers: const {},
      onProgress: progress.add,
    );
    expect(handled, isTrue);
    expect(progress, [1024, 2048, 4096]);
    expect(File('$outPath.aria2').existsSync(), isFalse);
    expect(File(outPath).lengthSync(), 4096);
  });

  test('cleans up partial files and throws on non-zero exit', () async {
    final outPath = '${dir.path}/bad.m4s';
    final downloader = Aria2Downloader(
      searchDirectories: const [],
      pathLookup: () async => 'aria2c-fake',
      starter: (exe, args) async {
        final out = StreamController<List<int>>();
        final err = StreamController<List<int>>();
        final done = Completer<int>();
        Future<void>.microtask(() async {
          await File(outPath).writeAsString('partial');
          await File('$outPath.aria2').writeAsString('ctrl');
          err.add(utf8.encode('ERROR: 403 Forbidden\n'));
          await out.close();
          await err.close();
          done.complete(22);
        });
        return _FakeProcess(
          stdoutController: out,
          stderrController: err,
          exitCompleter: done,
        );
      },
    );

    await expectLater(
      downloader.download(
        url: 'https://cdn.example.com/bad.m4s',
        outputPath: outPath,
        headers: const {},
        onProgress: (_) {},
      ),
      throwsA(
        isA<Aria2Exception>()
            .having((e) => e.exitCode, 'exitCode', 22)
            .having((e) => e.message, 'message', contains('403 Forbidden')),
      ),
    );
    expect(File(outPath).existsSync(), isFalse);
    expect(File('$outPath.aria2').existsSync(), isFalse);
  });

  test('kills process and cleans up when cancelled', () async {
    final outPath = '${dir.path}/cancel.m4s';
    late _FakeProcess spawned;
    final token = CancelToken();
    final downloader = Aria2Downloader(
      searchDirectories: const [],
      pathLookup: () async => 'aria2c-fake',
      starter: (exe, args) async {
        await File(outPath).writeAsString('partial');
        await File('$outPath.aria2').writeAsString('ctrl');
        spawned = _FakeProcess(
          stdoutController: StreamController<List<int>>(),
          stderrController: StreamController<List<int>>(),
          exitCompleter: Completer<int>(),
        );
        unawaited(Future<void>.delayed(
          const Duration(milliseconds: 20),
          () => token.cancel('user cancelled'),
        ));
        return spawned;
      },
    );

    await expectLater(
      downloader.download(
        url: 'https://cdn.example.com/cancel.m4s',
        outputPath: outPath,
        headers: const {},
        cancelToken: token,
        onProgress: (_) {},
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(spawned.killed, isTrue);
    expect(File(outPath).existsSync(), isFalse);
    expect(File('$outPath.aria2').existsSync(), isFalse);
  });

  test('kills process and preserves partial files when paused', () async {
    final outPath = '${dir.path}/pause.m4s';
    late _FakeProcess spawned;
    final token = CancelToken();
    final downloader = Aria2Downloader(
      searchDirectories: const [],
      pathLookup: () async => 'aria2c-fake',
      starter: (exe, args) async {
        await File(outPath).writeAsString('partial');
        await File('$outPath.aria2').writeAsString('ctrl');
        spawned = _FakeProcess(
          stdoutController: StreamController<List<int>>(),
          stderrController: StreamController<List<int>>(),
          exitCompleter: Completer<int>(),
        );
        unawaited(
          Future<void>.delayed(
            const Duration(milliseconds: 20),
            () => token.cancel(kDownloadPauseCancelReason),
          ),
        );
        return spawned;
      },
    );

    await expectLater(
      downloader.download(
        url: 'https://cdn.example.com/pause.m4s',
        outputPath: outPath,
        headers: const {},
        cancelToken: token,
        onProgress: (_) {},
      ),
      throwsA(
        isA<DioException>().having(
          (e) => isDownloadPauseCancel(e, token),
          'isPause',
          isTrue,
        ),
      ),
    );
    expect(spawned.killed, isTrue);
    expect(File(outPath).existsSync(), isTrue);
    expect(File('$outPath.aria2').existsSync(), isTrue);
  });
}
