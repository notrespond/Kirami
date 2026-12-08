import 'package:bilipure/core/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('external stream commands', () {
    test('clears the shared engine headers before appending new ones', () {
      final commands = PlayerEngine.externalHeaderCommands({
        'Referer': 'https://example.com/',
        'User-Agent': 'Kirami',
      });

      expect(commands, [
        ['change-list', 'http-header-fields', 'clr', ''],
        [
          'change-list',
          'http-header-fields',
          'append',
          'Referer: https://example.com/',
        ],
        ['change-list', 'http-header-fields', 'append', 'User-Agent: Kirami'],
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
        ),
        ['loadfile', 'https://cdn.example/a.m3u8', 'replace', 'start=90.500'],
      );
    });
  });
}
