import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/asr/builtin_subtitle_glossary.dart';
import 'package:bilipure/core/asr/subtitle_translator.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options, int callIndex)
  handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final idx = requests.length - 1;
    if (cancelFuture != null) {
      return Future.any([
        handler(options, idx),
        cancelFuture.then((_) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: 'cancelled',
          );
        }),
      ]);
    }
    return handler(options, idx);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonReply(String content, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode({
      'choices': [
        {
          'message': {'content': content},
        },
      ],
    }),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  test('validates HTTPS and allows HTTP only on loopback hosts', () {
    expect(
      resolveChatCompletionsUri('https://api.deepseek.com').toString(),
      'https://api.deepseek.com/chat/completions',
    );
    expect(
      resolveChatCompletionsUri('https://api.openai.com/v1/').toString(),
      'https://api.openai.com/v1/chat/completions',
    );
    expect(
      resolveChatCompletionsUri('http://127.0.0.1:11434/v1').toString(),
      'http://127.0.0.1:11434/v1/chat/completions',
    );
    expect(
      resolveChatCompletionsUri('http://localhost:8080').toString(),
      'http://localhost:8080/chat/completions',
    );
    expect(
      () => resolveChatCompletionsUri('http://api.example.com/v1'),
      throwsA(isA<TranslatorEndpointException>()),
    );
    expect(
      () => resolveChatCompletionsUri('ftp://api.example.com/v1'),
      throwsA(isA<TranslatorEndpointException>()),
    );
  });

  test('skips Mandarin Chinese in auto mode but translates Japanese/English/Cantonese', () {
    expect(
      shouldSkipSubtitleTranslation('今天天气真不错啊', sourceLang: 'auto'),
      isTrue,
    );
    expect(
      shouldSkipSubtitleTranslation('...', sourceLang: 'auto'),
      isTrue,
    );
    expect(
      shouldSkipSubtitleTranslation('こんにちは世界', sourceLang: 'auto'),
      isFalse,
    );
    expect(
      shouldSkipSubtitleTranslation('Good morning everyone', sourceLang: 'auto'),
      isFalse,
    );
    expect(
      shouldSkipSubtitleTranslation('我們用CT檢査點位', sourceLang: 'yue'),
      isFalse,
    );
    expect(
      shouldSkipSubtitleTranslation('今天打一局 CS2 rank match', sourceLang: 'auto'),
      isFalse,
    );
    expect(shouldSkipSubtitleTranslation('い', sourceLang: 'ja'), isTrue);
    expect(shouldSkipSubtitleTranslation('あ！', sourceLang: 'auto'), isTrue);
    expect(shouldSkipSubtitleTranslation('はい', sourceLang: 'ja'), isFalse);
  });

  test('cleans think tags, control tokens, and outer quotes', () {
    expect(
      cleanTranslatedSubtitle(
        '<think>reasoning here</think> <|zh|> “你好，\n世界” ',
      ),
      '你好， 世界',
    );
  });

  test('translates final sentences, caches hits, and cancels stale requests', () async {
    final gate = Completer<ResponseBody>();
    final adapter = _ScriptedAdapter((options, idx) {
      if (idx == 0) return gate.future;
      return Future.value(_jsonReply('第二句译文'));
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      apiKey: 'sk-fake-123456',
    );

    final first = translator.translateFinal(
      text: 'Hello world',
      sourceLang: 'en',
      epoch: 1,
      seq: 1,
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final second = translator.translateFinal(
      text: 'Second sentence',
      sourceLang: 'en',
      epoch: 1,
      seq: 2,
    );
    // Completing the cancelled request gate avoids leaving an unresolved Future
    // inside Dio's adapter.
    gate.complete(_jsonReply('过期译文'));
    expect(await first, isNull);
    expect(await second, '第二句译文');
    expect(adapter.requests.length, 2);

    // Same sentence hits LRU cache without issuing another HTTP request.
    final cached = await translator.translateFinal(
      text: 'Second sentence',
      sourceLang: 'en',
      epoch: 1,
      seq: 3,
    );
    expect(cached, '第二句译文');
    expect(adapter.requests.length, 2);
  });

  test('opens circuit breaker on 401 and backs off on 429 without leaking secrets', () async {
    var now = DateTime(2026, 12, 21, 19, 0);
    var statusToReturn = 401;
    final adapter = _ScriptedAdapter((options, idx) async {
      return _jsonReply('secret-body-sk-should-never-surface', status: statusToReturn);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      apiKey: 'sk-super-secret-9999',
      now: () => now,
    );

    expect(
      await translator.translateFinal(
        text: 'Hello',
        sourceLang: 'en',
        epoch: 1,
        seq: 1,
      ),
      isNull,
    );
    expect(translator.status, TranslatorStatusKind.authError);
    expect(translator.isCircuitOpen, isTrue);
    expect(translator.statusHint, isNot(contains('sk-super-secret')));

    // Subsequent request is blocked by open breaker.
    expect(
      await translator.translateFinal(
        text: 'World',
        sourceLang: 'en',
        epoch: 1,
        seq: 2,
      ),
      isNull,
    );
    expect(adapter.requests.length, 1);

    // Updating key resets breaker; 429 triggers backoff window.
    statusToReturn = 429;
    translator.updateConfig(apiKey: 'sk-new-key-8888');
    expect(translator.isCircuitOpen, isFalse);
    await translator.translateFinal(
      text: 'One',
      sourceLang: 'en',
      epoch: 1,
      seq: 3,
    );
    expect(translator.status, TranslatorStatusKind.rateLimited);
    expect(adapter.requests.length, 2);
    await translator.translateFinal(
      text: 'Two',
      sourceLang: 'en',
      epoch: 1,
      seq: 4,
    );
    expect(adapter.requests.length, 2);
    now = now.add(const Duration(seconds: 4));
    await translator.translateFinal(
      text: 'Three',
      sourceLang: 'en',
      epoch: 1,
      seq: 5,
    );
    expect(adapter.requests.length, 3);
  });

  test('testConnection sanitizes error codes and reports latency on success', () async {
    final adapter = _ScriptedAdapter((options, idx) async {
      if (idx == 0) return _jsonReply('你好');
      return _jsonReply('forbidden sk-leak', status: 403);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      apiKey: 'sk-test-key',
    );
    final ok = await translator.testConnection();
    expect(ok.ok, isTrue);
    expect(ok.message, contains('连接成功'));

    final fail = await translator.testConnection();
    expect(fail.ok, isFalse);
    expect(fail.message, contains('403'));
    expect(fail.message, isNot(contains('sk-leak')));
  });

  test('disables thinking mode on DeepSeek only and explains reasoning truncation', () async {
    final adapter = _ScriptedAdapter((options, idx) async {
      if (idx == 2) {
        return ResponseBody.fromString(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'length',
                'message': {
                  'content': '',
                  'reasoning_content': 'thinking tokens...',
                },
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return _jsonReply('你好');
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      preset: TranslatorProviderPreset.deepseek,
      baseUrl: 'https://api.deepseek.com',
      model: 'deepseek-flash',
      apiKey: 'sk-test-key',
    );
    expect((await translator.testConnection()).ok, isTrue);
    expect((adapter.requests[0].data as Map)['thinking'], {'type': 'disabled'});
    expect((adapter.requests[0].data as Map)['max_tokens'], 32);

    // Non-DeepSeek OpenAI-compatible endpoints must not receive DeepSeek-only fields.
    translator.updateConfig(
      preset: TranslatorProviderPreset.openai,
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
    );
    expect((await translator.testConnection()).ok, isTrue);
    expect((adapter.requests[1].data as Map).containsKey('thinking'), isFalse);

    final truncated = await translator.testConnection();
    expect(truncated.ok, isFalse);
    expect(truncated.message, contains('思考占满输出上限'));
  });

  test('shouldTranslatePartialSubtitle gates tiny fragments and tracks growth/revisions', () {
    // Latin requires >= 6 non-space chars for initial partial trigger.
    expect(
      shouldTranslatePartialSubtitle('Hi', sourceLang: 'en'),
      isFalse,
    );
    expect(
      shouldTranslatePartialSubtitle('Wait a', sourceLang: 'en'),
      isFalse,
    );
    expect(
      shouldTranslatePartialSubtitle('Hello world', sourceLang: 'en'),
      isTrue,
    );
    // Dense CJK/Kana/Hangul triggers once length >= 4.
    expect(
      shouldTranslatePartialSubtitle('おはよ', sourceLang: 'ja'),
      isFalse,
    );
    expect(
      shouldTranslatePartialSubtitle('おはよう', sourceLang: 'ja'),
      isTrue,
    );
    // Mandarin Chinese auto-mode still skips partials.
    expect(
      shouldTranslatePartialSubtitle('今天天气真不错', sourceLang: 'auto'),
      isFalse,
    );
    // Tiny punctuation append does not trigger redundant API call.
    expect(
      shouldTranslatePartialSubtitle(
        'Hello world!',
        sourceLang: 'en',
        previousSentText: 'Hello world',
      ),
      isFalse,
    );
    // Meaningful growth or sliding-window revision triggers update.
    expect(
      shouldTranslatePartialSubtitle(
        'Hello world today',
        sourceLang: 'en',
        previousSentText: 'Hello world',
      ),
      isTrue,
    );
    expect(
      shouldTranslatePartialSubtitle(
        'Hello there friend',
        sourceLang: 'en',
        previousSentText: 'Hello world',
      ),
      isTrue,
    );
    // Word addition with >= 2 non-space chars triggers update.
    expect(
      shouldTranslatePartialSubtitle(
        'Hello world to',
        sourceLang: 'en',
        previousSentText: 'Hello world',
      ),
      isTrue,
    );
    // Punctuation or casing-only churn from sliding window must NOT re-translate.
    expect(
      shouldTranslatePartialSubtitle(
        'hello, world!',
        sourceLang: 'en',
        previousSentText: 'Hello world',
      ),
      isFalse,
    );
  });

  test('normalizes cache keys, injects context/title/partial prefix hint, and honors detected lang', () async {
    expect(
      normalizeSubtitleCacheKey('  Hello,  World!!  '),
      'hello world',
    );
    expect(
      normalizeSubtitleCacheKey("Don't stop."),
      "don't stop",
    );
    // Pure-CJK Cantonese/Japanese translate when model-detected lang is supplied.
    expect(
      shouldSkipSubtitleTranslation('唔该帮手睇下', sourceLang: 'yue'),
      isFalse,
    );
    expect(
      shouldSkipSubtitleTranslation('大丈夫', sourceLang: 'ja'),
      isFalse,
    );
    expect(
      shouldSkipSubtitleTranslation('今天天气真不错', sourceLang: 'zh'),
      isTrue,
    );

    final adapter = _ScriptedAdapter((options, idx) async {
      return _jsonReply('我们上吧');
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      apiKey: 'sk-test-key',
    );

    final first = await translator.translateFinal(
      text: "Let's go!",
      sourceLang: 'en',
      epoch: 1,
      seq: 1,
      context: const SubtitleTranslationContext(
        mediaTitle: 'CS2 Mirage 战术复盘',
        recentPairs: [(source: 'Hold mid', target: '守住中路')],
        previousPartialTarget: '我们',
      ),
    );
    expect(first, '我们上吧');
    final payload = adapter.requests.single.data as Map;
    final messages = (payload['messages'] as List).cast<Map>();
    expect(messages[0]['role'], 'system');
    expect(messages[0]['content'], contains('CS2 Mirage 战术复盘'));
    expect(messages[0]['content'], contains('当前句上一版草译：「我们」'));
    expect(messages[1], {'role': 'user', 'content': 'Hold mid'});
    expect(messages[2], {'role': 'assistant', 'content': '守住中路'});
    expect(messages[3], {'role': 'user', 'content': "Let's go!"});

    // Different casing/punctuation hits the normalized LRU cache (no HTTP call).
    final cached = await translator.translateFinal(
      text: "  let's go.  ",
      sourceLang: 'en',
      epoch: 1,
      seq: 2,
    );
    expect(cached, '我们上吧');
    expect(adapter.requests.length, 1);
  });

  test('built-in glossary injects only matched terms and fixes unambiguous homophones', () async {
    expect(
      normalizeBuiltinAsrHomophones('昨天打一Q局，我们C T检查点位'),
      '昨天打一局，我们CT检查点位',
    );
    // Unrelated ordinary sentence incurs zero extra glossary prompt tokens.
    expect(
      formatBuiltinGlossaryHint(
        text: 'Please open the door for a second.',
        context: const SubtitleTranslationContext(mediaTitle: '日常记录'),
      ),
      isEmpty,
    );
    // Gaming / CS2 / Japanese terms match accurately and cap prompt size.
    final hint = formatBuiltinGlossaryHint(
      text: 'We should call an eco round on Mirage with one AWP',
      context: const SubtitleTranslationContext(mediaTitle: 'スパチャ配信'),
    );
    expect(hint, contains('Mirage=荒漠迷城'));
    expect(hint, contains('eco round=经济局'));
    expect(hint, contains('AWP=AWP'));
    expect(hint, contains('スパチャ=SC'));
    expect(hint, contains('配信=直播'));

    // Expanded tech/hardware/AI and ACG terms match with word-boundary safety.
    final techHint = formatBuiltinGlossaryHint(
      text: 'This ray tracing benchmark uses DLSS and VRAM quantization on Vulkan',
      context: const SubtitleTranslationContext(mediaTitle: 'FFmpeg GPU 测试'),
    );
    expect(techHint, contains('ray tracing=光线追踪'));
    expect(techHint, contains('benchmark=跑分测试'));
    expect(techHint, contains('DLSS=DLSS'));
    expect(techHint, contains('VRAM=显存'));
    expect(techHint, contains('quantization=量化'));
    expect(techHint, contains('Vulkan=Vulkan'));
    expect(techHint, contains('FFmpeg=FFmpeg'));
    expect(techHint, contains('GPU=显卡'));

    final acgHint = formatBuiltinGlossaryHint(
      text: '神作画の切り抜きと声優の雑談アーカイブ，tsundere isekai',
      context: const SubtitleTranslationContext(mediaTitle: 'light novel'),
    );
    expect(acgHint, contains('切り抜き=切片'));
    expect(acgHint, contains('アーカイブ=回放'));
    expect(acgHint, contains('雑談=杂谈'));
    expect(acgHint, contains('神作画=神作画'));
    expect(acgHint, contains('声優=声优'));
    expect(acgHint, contains('tsundere=傲娇'));
    expect(acgHint, contains('isekai=异世界'));
    expect(acgHint, contains('light novel=轻小说'));

    final gachaHint = formatBuiltinGlossaryHint(
      text: 'ガチャ天井リセマラと完凸すり抜け',
    );
    expect(gachaHint, contains('ガチャ=抽卡'));
    expect(gachaHint, contains('天井=保底'));
    expect(gachaHint, contains('リセマラ=刷初始'));
    expect(gachaHint, contains('完凸=满破'));
    expect(gachaHint, contains('すり抜け=歪了'));

    // Souls / action / indie terms match cleanly without polluting unrelated text.
    final gameHint = formatBuiltinGlossaryHint(
      text: 'Nice parry and stagger into riposte during this soulslike speedrun',
    );
    expect(gameHint, contains('parry=弹反'));
    expect(gameHint, contains('stagger=失衡硬直'));
    expect(gameHint, contains('riposte=处决反击'));
    expect(gameHint, contains('soulslike=类魂'));
    expect(gameHint, contains('speedrun=速通'));
    expect(
      formatBuiltinGlossaryHint(
        text: 'We grabbed coffee and walked past the library yesterday.',
      ),
      isEmpty,
    );

    final adapter = _ScriptedAdapter((options, idx) async {
      return _jsonReply('我们打荒漠迷城经济局');
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final translator = OpenAiSubtitleTranslator(
      dio: dio,
      apiKey: 'sk-test-key',
    );
    await translator.translateFinal(
      text: '昨天打一Q局 on Mirage eco round',
      sourceLang: 'en',
      epoch: 1,
      seq: 1,
    );
    final payload = adapter.requests.single.data as Map;
    final messages = (payload['messages'] as List).cast<Map>();
    expect(messages[0]['content'], contains('Mirage=荒漠迷城'));
    expect(messages[0]['content'], contains('eco round=经济局'));
    expect(messages[1]['content'], '昨天打一局 on Mirage eco round');
  });
}
