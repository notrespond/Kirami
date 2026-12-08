import 'package:bilipure/features/anime/engine/anime_source_health.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeSource _source(String id, {int latencyMs = 0}) => AnimeSource(
  id: id,
  name: id,
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://api.example.com/$id',
  latencyMs: latencyMs,
);

AnimeSource _webviewSource(String id, {int latencyMs = 0}) => AnimeSource(
  id: id,
  name: id,
  type: AnimeSourceType.htmlCss,
  baseUrl: 'https://example.com/',
  latencyMs: latencyMs,
  stream: const AnimeSourceStreamConfig(strategy: 'webview_sniff'),
);

void main() {
  final now = DateTime(2026, 11, 27, 12);

  test('two consecutive failures start a ten-minute cooldown', () {
    var health = const AnimeSourceHealth();
    health = health.failed(
      now,
      failureThreshold: 2,
      cooldown: const Duration(minutes: 10),
    );
    expect(health.consecutiveFailures, 1);
    expect(health.cooldownUntil, isNull);

    health = health.failed(
      now.add(const Duration(seconds: 1)),
      failureThreshold: 2,
      cooldown: const Duration(minutes: 10),
    );
    expect(health.consecutiveFailures, 2);
    expect(
      health.cooldownUntil,
      now.add(const Duration(minutes: 10, seconds: 1)),
    );
    expect(health.isCoolingDown(now.add(const Duration(minutes: 9))), isTrue);
    expect(health.isCoolingDown(now.add(const Duration(minutes: 11))), isFalse);

    final recovered = health.succeeded(now.add(const Duration(minutes: 11)));
    expect(recovered.consecutiveFailures, 0);
    expect(recovered.cooldownUntil, isNull);
  });

  test('ranks healthy low-latency sources first and cooldown sources last', () {
    final sources = [
      _source('slow', latencyMs: 500),
      _source('fast', latencyMs: 100),
      _source('cooling', latencyMs: 50),
      _source('timeout', latencyMs: AnimeSource.latencyTimeout),
      _source('unmeasured'),
    ];
    final health = {
      'cooling': AnimeSourceHealth(
        consecutiveFailures: 2,
        cooldownUntil: now.add(const Duration(minutes: 5)),
      ),
      'timeout': AnimeSourceHealth(consecutiveFailures: 1),
    };

    final ranked = rankAnimeSources(sources, health, now);
    expect(ranked.map((source) => source.id).toList(), [
      'fast',
      'slow',
      'unmeasured',
      'timeout',
      'cooling',
    ]);
  });

  test('uses the original order when health and latency are equal', () {
    final sources = [
      _source('a', latencyMs: 200),
      _source('b', latencyMs: 200),
      _source('c', latencyMs: 200),
    ];
    final ranked = rankAnimeSources(sources, const {}, now);
    expect(ranked.map((source) => source.id).toList(), ['a', 'b', 'c']);
  });

  test('puts webview-sniff sources last when sniffing is disabled', () {
    final sources = [
      _webviewSource('sniffy', latencyMs: 50),
      _source('http', latencyMs: 500),
    ];
    expect(
      rankAnimeSources(
        sources,
        const {},
        now,
        sniffEnabled: false,
      ).map((source) => source.id).toList(),
      ['http', 'sniffy'],
    );
    expect(
      rankAnimeSources(
        sources,
        const {},
        now,
        sniffEnabled: true,
      ).map((source) => source.id).toList(),
      ['sniffy', 'http'],
    );
  });
}
