/// Kirami 看番源清单（sources.json）的云端地址配置。
///
/// 公开仓库源码默认指向公开只读清单，保证拉取源码即可使用看番功能；官方发行版
/// 可在构建时通过 `--dart-define` 注入自建主源与弹弹play 弹幕代理：
///   `flutter build windows --release --dart-define=ANIME_SOURCES_PRIMARY_URL=...`
///   `flutter build windows --release --dart-define=ANIME_SOURCES_FALLBACK_URL=...`
///   `flutter build windows --release --dart-define=ANIME_DANDANPLAY_PROXY_URL=...`
///
/// 任一地址为空时跳过对应请求；主地址优先，备用地址仅在主地址不可用或未配置时启用。
abstract final class AnimeSourceEndpoints {
  static const primaryUrl = String.fromEnvironment(
    'ANIME_SOURCES_PRIMARY_URL',
    defaultValue: '',
  );

  static const fallbackUrl = String.fromEnvironment(
    'ANIME_SOURCES_FALLBACK_URL',
    defaultValue:
        'https://raw.githubusercontent.com/notrespond/pilipala-sources-public/main/dist/sources.json',
  );

  /// Optional DanDanPlay proxy. The app never holds the DanDanPlay AppSecret;
  /// when empty, the second danmaku provider is skipped silently.
  static const danmakuProxyUrl = String.fromEnvironment(
    'ANIME_DANDANPLAY_PROXY_URL',
    defaultValue: '',
  );

  /// 主地址或备用地址至少有一个是合法的 http/https 地址。
  static bool get isConfigured => isHttp(primaryUrl) || isHttp(fallbackUrl);

  /// 判断是否为带主机名的 http/https 地址。
  static bool isHttp(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}
