import 'dart:io';

import 'package:bilipure/core/download/media_muxer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('muxer-');
    await File('${dir.path}/v.m4s').writeAsString('v');
    await File('${dir.path}/a.m4s').writeAsString('a');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('merges with ffmpeg copy and renames the temp output', () async {
    late List<String> args;
    final muxer = MediaMuxer(
      searchDirectories: const [],
      pathLookup: () async => 'ffmpeg-fake',
      runner: (exe, arguments) async {
        args = arguments;
        await File(arguments.last).writeAsString('mp4');
        return ProcessResult(0, 0, '', '');
      },
    );
    final out = '${dir.path}/out.mp4';
    final file = await muxer.merge(
      videoPath: '${dir.path}/v.m4s',
      audioPath: '${dir.path}/a.m4s',
      output: out,
    );
    expect(file.path, out);
    expect(await File(out).readAsString(), 'mp4');
    expect(args, containsAllInOrder(['-c', 'copy', '-strict', '-2']));
    expect(File('$out.merging.mp4').existsSync(), isFalse);
  });

  test('reports a missing ffmpeg', () async {
    final muxer = MediaMuxer(
      searchDirectories: const [],
      pathLookup: () async => null,
    );
    expect(
      muxer.merge(
        videoPath: 'v',
        audioPath: 'a',
        output: '${dir.path}/o.mp4',
      ),
      throwsA(isA<MediaMuxException>()),
    );
  });

  test('cleans up and reports ffmpeg failures', () async {
    final muxer = MediaMuxer(
      searchDirectories: const [],
      pathLookup: () async => 'ffmpeg-fake',
      runner: (exe, arguments) async {
        await File(arguments.last).writeAsString('partial');
        return ProcessResult(0, 1, '', 'bad input\nInvalid data found');
      },
    );
    final out = '${dir.path}/out.mp4';
    await expectLater(
      muxer.merge(
        videoPath: '${dir.path}/v.m4s',
        audioPath: '${dir.path}/a.m4s',
        output: out,
      ),
      throwsA(
        isA<MediaMuxException>().having(
          (e) => e.message,
          'message',
          contains('Invalid data found'),
        ),
      ),
    );
    expect(File(out).existsSync(), isFalse);
    expect(File('$out.merging.mp4').existsSync(), isFalse);
  });
}
