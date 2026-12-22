import 'package:bilipure/core/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('external stream commands', () {
    test('clears the shared engine headers before appending new ones', () {
      final commands = PlayerEngine.externalHeaderCommands({
        'Referer': 'https://example.com/',
        'User-Agent': 'PiliPala',
      });

      expect(commands, [
        ['change-list', 'http-header-fields', 'clr', ''],
        [
          'change-list',
          'http-header-fields',
          'append',
          'Referer: https://example.com/',
        ],
        ['change-list', 'http-header-fields', 'append', 'User-Agent: PiliPala'],
      ]);
    });

    test('empty headers still clear leftover Bilibili headers', () {
      expect(PlayerEngine.externalHeaderCommands(const {}), [
        ['change-list', 'http-header-fields', 'clr', ''],
      ]);
    });

    test('loadfile omits start when no resume position is requested', () {
      expect(PlayerEngine.loadFileCommand('https://cdn.example/a.m3u8', null), [
        'loadfile',
        'https://cdn.example/a.m3u8',
      ]);
      expect(
        PlayerEngine.loadFileCommand(
          'https://cdn.example/a.m3u8',
          Duration.zero,
        ),
        ['loadfile', 'https://cdn.example/a.m3u8'],
      );
    });

    test('loadfile carries the resume position as a per-file option', () {
      expect(
        PlayerEngine.loadFileCommand(
          'https://cdn.example/a.m3u8',
          const Duration(minutes: 1, seconds: 30, milliseconds: 500),
          useInsertIndex: false,
        ),
        ['loadfile', 'https://cdn.example/a.m3u8', 'replace', 'start=90.500'],
      );
      expect(
        PlayerEngine.loadFileCommand(
          'https://cdn.example/a.m3u8',
          const Duration(minutes: 1, seconds: 30, milliseconds: 500),
          useInsertIndex: true,
        ),
        [
          'loadfile',
          'https://cdn.example/a.m3u8',
          'replace',
          '-1',
          'start=90.500',
        ],
      );
    });

    test('parses mpv version capability and detects missing lavfi audio filters', () {
      expect(
        PlayerEngine.parseSupportsLoadfileIndex('mpv v0.36.0-403-g652a1dd907'),
        isFalse,
      );
      expect(PlayerEngine.parseSupportsLoadfileIndex('mpv v0.38.0'), isTrue);
      expect(
        PlayerEngine.parseSupportsLoadfileIndex('mpv v0.42.0-269-gafd386480'),
        isTrue,
      );
      expect(PlayerEngine.parseSupportsLoadfileIndex(''), isFalse);

      expect(
        PlayerEngine.isMissingAudioFilterLog(
          "AVFilterGraph: No such filter: 'dynaudnorm'",
        ),
        isTrue,
      );
      expect(
        PlayerEngine.isMissingAudioFilterLog(
          "AVFilterGraph: No such filter: 'acompressor'",
        ),
        isTrue,
      );
      expect(
        PlayerEngine.isMissingAudioFilterLog(
          "AVFilterGraph: No such filter: 'alimiter'",
        ),
        isTrue,
      );
      expect(
        PlayerEngine.isMissingAudioFilterLog('Opening http stream'),
        isFalse,
      );
    });
  });
}
