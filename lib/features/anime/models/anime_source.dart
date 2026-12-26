import '../../../core/content/content_text.dart';

/// Wire protocol used by the PiliPala source list (`dist/sources.json`).
enum AnimeSourceType {
  maccmsJson('maccms_json'),
  htmlCss('html_css');

  const AnimeSourceType(this.wireName);

  final String wireName;

  static AnimeSourceType? tryParse(Object? value) {
    final text = value?.toString().trim().toLowerCase() ?? '';
    for (final type in AnimeSourceType.values) {
      if (type.wireName == text) return type;
    }
    return null;
  }
}

/// A PiliPala-native source. Cloud sources come from `sources.json`; local
/// custom sources are imported by the user and stored separately.
///
/// Unknown JSON fields are deliberately ignored so the server can extend the
/// protocol without breaking older clients.
class AnimeSource {
  const AnimeSource({
    required this.id,
    required this.name,
    required this.type,
    this.headers = const {},
    this.adFilter = false,
    this.verifySsl = true,
    this.latencyMs = 0,
    this.probeError = '',
    this.probeDetail = '',
    this.status = 'ok',
    this.isLocalCustom = false,
    this.apiUrl = '',
    this.baseUrl = '',
    this.search,
    this.detail,
    this.stream = const AnimeSourceStreamConfig(),
  });

  final String id;
  final String name;
  final AnimeSourceType type;
  final Map<String, String> headers;
  final bool adFilter;

  /// Whether TLS certificates must be verified for this source.
  ///
  /// The server only sends `false` after measuring a broken chain (for example
  /// AGE动漫's missing intermediate certificate). Missing fields default to
  /// `true` so older cached lists stay secure.
  final bool verifySsl;
  final int latencyMs;

  /// Short machine-readable failure category from the latest latency probe
  /// (`timeout`, `tls`, `network`, `http_403`, `http_520`, etc.). Empty when
  /// unmeasured or healthy.
  final String probeError;

  /// Human-readable detail for the latest probe failure (shown in tooltips).
  final String probeDetail;
  final String status;
  final bool isLocalCustom;

  /// `maccms_json` only.
  final String apiUrl;

  /// `html_css` only.
  final String baseUrl;
  final AnimeSourceSearchConfig? search;
  final AnimeSourceDetailConfig? detail;
  final AnimeSourceStreamConfig stream;

  bool get isMaccms => type == AnimeSourceType.maccmsJson;

  /// 尚未测速。缓存与旧协议中没有 `latencyMs` 字段时使用。
  static const latencyUnmeasured = 0;

  /// 本机测速失败 / 超时。
  static const latencyTimeout = -1;

  /// 只替换本机测速结果，保留源的其他字段。
  AnimeSource withLatency(
    int latencyMs, {
    String probeError = '',
    String probeDetail = '',
  }) => AnimeSource(
    id: id,
    name: name,
    type: type,
    headers: headers,
    adFilter: adFilter,
    verifySsl: verifySsl,
    latencyMs: latencyMs,
    probeError: latencyMs < 0 ? probeError : '',
    probeDetail: latencyMs < 0 ? probeDetail : '',
    status: status,
    isLocalCustom: isLocalCustom,
    apiUrl: apiUrl,
    baseUrl: baseUrl,
    search: search,
    detail: detail,
    stream: stream,
  );

  static final _idPattern = RegExp(r'^\S{1,80}$');

  factory AnimeSource.fromJson(
    Map<String, dynamic> json, {
    bool isLocalCustom = false,
  }) {
    final id = _text(json['id']);
    if (id.isEmpty) throw const FormatException('缺少字段 id');
    if (!_idPattern.hasMatch(id)) {
      throw const FormatException('id 不能包含空白字符且长度不能超过 80');
    }
    final name = _text(json['name']);
    if (name.isEmpty) throw const FormatException('缺少字段 name');
    final type = AnimeSourceType.tryParse(json['type']);
    if (type == null) {
      throw const FormatException('type 只支持 maccms_json / html_css');
    }
    final headers = _stringMap(json['headers'], 'headers');
    final stream = AnimeSourceStreamConfig.fromJson(json['stream']);

    if (type == AnimeSourceType.maccmsJson) {
      final apiUrl = _text(json['apiUrl']);
      if (apiUrl.isEmpty) {
        throw const FormatException('maccms_json 源缺少 apiUrl');
      }
      _requireHttpUrl(apiUrl, 'apiUrl');
      return AnimeSource(
        id: id,
        name: name,
        type: type,
        headers: headers,
        adFilter: _asBool(json['adFilter']),
        verifySsl: _asBoolOrTrue(json['verifySsl']),
        latencyMs: _asInt(json['latencyMs']),
        probeError: _text(json['probeError']),
        probeDetail: _text(json['probeDetail']),
        status: _text(json['status']).isEmpty ? 'ok' : _text(json['status']),
        isLocalCustom: isLocalCustom,
        apiUrl: apiUrl,
        stream: stream,
      );
    }

    final baseUrl = _text(json['baseUrl']);
    if (baseUrl.isEmpty) throw const FormatException('html_css 源缺少 baseUrl');
    _requireHttpUrl(baseUrl, 'baseUrl');
    final searchJson = json['search'];
    final detailJson = json['detail'];
    if (searchJson is! Map) {
      throw const FormatException('html_css 源缺少 search');
    }
    if (detailJson is! Map) {
      throw const FormatException('html_css 源缺少 detail');
    }
    final search = AnimeSourceSearchConfig.fromJson(
      Map<String, dynamic>.from(searchJson),
    );
    final detail = AnimeSourceDetailConfig.fromJson(
      Map<String, dynamic>.from(detailJson),
    );
    final method = search.method;
    final hasKeyword =
        search.url.contains('{keyword}') ||
        search.postBody.values.any((value) => value.contains('{keyword}'));
    if (!hasKeyword) {
      throw FormatException('${search.method} 搜索必须包含 {keyword} 占位符');
    }
    if (method == 'GET' && !search.url.contains('{keyword}')) {
      throw const FormatException('GET 搜索的 search.url 必须包含 {keyword}');
    }
    return AnimeSource(
      id: id,
      name: name,
      type: type,
      headers: headers,
      adFilter: _asBool(json['adFilter']),
      verifySsl: _asBoolOrTrue(json['verifySsl']),
      latencyMs: _asInt(json['latencyMs']),
      probeError: _text(json['probeError']),
      probeDetail: _text(json['probeDetail']),
      status: _text(json['status']).isEmpty ? 'ok' : _text(json['status']),
      isLocalCustom: isLocalCustom,
      baseUrl: baseUrl,
      search: search,
      detail: detail,
      stream: stream,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.wireName,
    if (headers.isNotEmpty) 'headers': headers,
    'adFilter': adFilter,
    'verifySsl': verifySsl,
    'latencyMs': latencyMs,
    if (probeError.isNotEmpty) 'probeError': probeError,
    if (probeDetail.isNotEmpty) 'probeDetail': probeDetail,
    'status': status,
    if (isMaccms) 'apiUrl': apiUrl,
    if (!isMaccms) 'baseUrl': baseUrl,
    if (search != null) 'search': search!.toJson(),
    if (detail != null) 'detail': detail!.toJson(),
    'stream': stream.toJson(),
  };

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static int _asInt(Object? value) => asInt(value);

  static bool _asBool(Object? value) =>
      value == true || value == 1 || value?.toString().toLowerCase() == 'true';

  static bool _asBoolOrTrue(Object? value) =>
      value == null ? true : _asBool(value);

  static Map<String, String> _stringMap(Object? value, String label) {
    if (value == null) return const {};
    if (value is! Map) throw FormatException('$label 必须是对象');
    final keyPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
    final result = <String, String>{};
    for (final entry in value.entries) {
      final key = entry.key.toString().trim();
      if (key.isEmpty) continue;
      if (!keyPattern.hasMatch(key)) {
        throw FormatException('$label.$key 含有非法请求头名称');
      }
      final text = entry.value?.toString() ?? '';
      if (text.contains('\r') || text.contains('\n') || text.contains('\u0000')) {
        throw FormatException('$label.$key 不能包含换行或空字符');
      }
      result[key] = text;
    }
    return result;
  }

  static void _requireHttpUrl(String value, String label) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw FormatException('$label 必须是 http/https 地址');
    }
  }
}

class AnimeSourceSearchConfig {
  const AnimeSourceSearchConfig({
    required this.url,
    required this.method,
    required this.list,
    required this.title,
    required this.detailUrl,
    this.postBody = const {},
    this.cover = '',
  });

  final String url;
  final String method;
  final Map<String, String> postBody;
  final String list;
  final String title;
  final String detailUrl;
  final String cover;

  factory AnimeSourceSearchConfig.fromJson(Map<String, dynamic> json) {
    final url = _required(json, 'url');
    final method = _optional(json, 'method').isEmpty
        ? 'GET'
        : _optional(json, 'method').toUpperCase();
    if (method != 'GET' && method != 'POST') {
      throw const FormatException('search.method 只支持 GET / POST');
    }
    return AnimeSourceSearchConfig(
      url: url,
      method: method,
      postBody: _stringMap(json['postBody'], 'search.postBody'),
      list: _required(json, 'list'),
      title: _required(json, 'title'),
      detailUrl: _required(json, 'detailUrl'),
      cover: _optional(json, 'cover'),
    );
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'method': method,
    if (postBody.isNotEmpty) 'postBody': postBody,
    'list': list,
    'title': title,
    'detailUrl': detailUrl,
    if (cover.isNotEmpty) 'cover': cover,
  };

  static String _required(Map<String, dynamic> json, String key) {
    final value = _optional(json, key);
    if (value.isEmpty) throw FormatException('search 缺少 $key');
    return value;
  }

  static String _optional(Map<String, dynamic> json, String key) =>
      json[key]?.toString().trim() ?? '';

  static Map<String, String> _stringMap(Object? value, String label) {
    if (value == null) return const {};
    if (value is! Map) throw FormatException('$label 必须是对象');
    return {
      for (final entry in value.entries)
        entry.key.toString(): entry.value?.toString() ?? '',
    };
  }
}

class AnimeSourceDetailConfig {
  const AnimeSourceDetailConfig({
    required this.episodeLists,
    required this.episodeItem,
    this.roadTabs = '',
    this.episodeTitle = '@text',
    this.episodeUrl = '@href',
  });

  final String roadTabs;
  final String episodeLists;
  final String episodeItem;
  final String episodeTitle;
  final String episodeUrl;

  factory AnimeSourceDetailConfig.fromJson(Map<String, dynamic> json) {
    final lists = _required(json, 'episodeLists');
    final item = _required(json, 'episodeItem');
    return AnimeSourceDetailConfig(
      roadTabs: _optional(json, 'roadTabs'),
      episodeLists: lists,
      episodeItem: item,
      episodeTitle: _optional(json, 'episodeTitle').isEmpty
          ? '@text'
          : _optional(json, 'episodeTitle'),
      episodeUrl: _optional(json, 'episodeUrl').isEmpty
          ? '@href'
          : _optional(json, 'episodeUrl'),
    );
  }

  Map<String, dynamic> toJson() => {
    if (roadTabs.isNotEmpty) 'roadTabs': roadTabs,
    'episodeLists': episodeLists,
    'episodeItem': episodeItem,
    'episodeTitle': episodeTitle,
    'episodeUrl': episodeUrl,
  };

  static String _required(Map<String, dynamic> json, String key) {
    final value = _optional(json, key);
    if (value.isEmpty) throw FormatException('detail 缺少 $key');
    return value;
  }

  static String _optional(Map<String, dynamic> json, String key) =>
      json[key]?.toString().trim() ?? '';
}

class AnimeSourceStreamConfig {
  const AnimeSourceStreamConfig({this.strategy = 'auto_http'});

  final String strategy;

  factory AnimeSourceStreamConfig.fromJson(Object? value) {
    if (value is Map) {
      final strategy = value['strategy']?.toString().trim() ?? '';
      if (strategy.isNotEmpty) {
        return AnimeSourceStreamConfig(strategy: strategy);
      }
    }
    return const AnimeSourceStreamConfig();
  }

  Map<String, dynamic> toJson() => {'strategy': strategy};
}

/// Formats a source's latency or probe failure into a concise badge label.
String formatAnimeLatencyLabel(int latencyMs, {String probeError = ''}) {
  if (latencyMs > 0) return '${latencyMs}ms';
  if (latencyMs == 0) return '未测速';
  final code = probeError.trim().toLowerCase();
  if (code.isEmpty || code == 'timeout') return '超时';
  if (code == 'tls') return 'TLS 失败';
  if (code == 'network') return '连接失败';
  if (code == 'http_403') return '403 拦截';
  if (code == 'http_456') return '456 拦截';
  if (code.startsWith('http_')) {
    final status = code.substring(5);
    if (status.isNotEmpty) return 'HTTP $status';
  }
  return '测速失败';
}
