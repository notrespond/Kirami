import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/content/bili_emote_parser.dart';
import '../../../../core/webview/in_app_link_policy.dart';
import '../../../../features/anime/pgc_navigation.dart';
import '../../bangumi/bangumi_webview_page.dart';

enum MessageLinkTargetKind { route, external }

class MessageLinkResolution {
  const MessageLinkResolution.route(this.location)
    : kind = MessageLinkTargetKind.route,
      externalUri = null;

  const MessageLinkResolution.external(this.externalUri)
    : kind = MessageLinkTargetKind.external,
      location = null;

  final MessageLinkTargetKind kind;
  final String? location;
  final Uri? externalUri;
}

final _videoPathPattern = RegExp(r'/video/(BV[0-9A-Za-z]{10})', caseSensitive: false);
final _liveHostPathPattern = RegExp(r'^/(\d+)');
final _spacePathPattern = RegExp(r'^/(\d+)');

/// Resolves a URL embedded inside system notices or official whisper cards
/// to either an in-app route (native player/live/profile or built-in WebView2)
/// or an external-browser fallback for non-Bilibili third-party domains.
MessageLinkResolution? resolveMessageLink(String rawUrl, {String? title}) {
  final parsed = Uri.tryParse(rawUrl.trim());
  if (parsed == null) return null;
  final scheme = parsed.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;

  final normalized = normalizeBuiltInWebUri(parsed);
  final host = normalized.host.toLowerCase();

  if (host == 'bilibili.com' ||
      host == 'www.bilibili.com' ||
      host == 'm.bilibili.com') {
    final bvMatch = _videoPathPattern.firstMatch(normalized.path);
    if (bvMatch != null) {
      final bvid = bvMatch.group(1)!;
      final t = int.tryParse(normalized.queryParameters['t'] ?? '');
      return MessageLinkResolution.route(
        Uri(
          path: '/player',
          queryParameters: {
            'bvid': bvid,
            if (t != null && t > 0) 't': '$t',
          },
        ).toString(),
      );
    }
  }

  if (host == 'live.bilibili.com') {
    final liveMatch = _liveHostPathPattern.firstMatch(normalized.path);
    if (liveMatch != null) {
      return MessageLinkResolution.route('/live/${liveMatch.group(1)}');
    }
  }

  if (host == 'space.bilibili.com') {
    final spaceMatch = _spacePathPattern.firstMatch(normalized.path);
    if (spaceMatch != null) {
      return MessageLinkResolution.route(
        Uri(
          path: '/profile',
          queryParameters: {'mid': spaceMatch.group(1)!},
        ).toString(),
      );
    }
  }

  if (host == 'search.bilibili.com') {
    // Search pages always go through the native search engine, even without
    // a keyword, instead of the built-in webview.
    final keyword = (normalized.queryParameters['keyword'] ??
            normalized.queryParameters['q'] ??
            '')
        .trim();
    return MessageLinkResolution.route(
      keyword.isEmpty
          ? '/search'
          : Uri(path: '/search', queryParameters: {'q': keyword}).toString(),
    );
  }

  if (isSupportedBuiltInWebUri(normalized)) {
    final cleanTitle = title?.trim();
    return MessageLinkResolution.route(
      Uri(
        path: '/webview',
        queryParameters: {
          'url': normalized.toString(),
          if (cleanTitle != null && cleanTitle.isNotEmpty) 'title': cleanTitle,
        },
      ).toString(),
    );
  }

  return MessageLinkResolution.external(normalized);
}

Future<void> openMessageLink(
  BuildContext context,
  String rawUrl, {
  String? title,
}) async {
  // Prefer the native anime player for Bilibili PGC ss/ep links, and the
  // native search page for Bilibili search links (never the built-in webview).
  final rawUri = Uri.tryParse(rawUrl.trim());
  final rawHost = rawUri?.host.toLowerCase() ?? '';
  final isBiliHost = rawHost == 'bilibili.com' ||
      rawHost.endsWith('.bilibili.com') ||
      rawHost == 'b23.tv' ||
      rawHost.endsWith('.b23.tv');
  final router = GoRouter.maybeOf(context);
  if (isBiliHost && router != null) {
    final pgc = parsePgcTarget(rawUrl);
    if (pgc != null && pgc.isValid) {
      openPgcFromUrl(context, rawUrl, title: title ?? '');
      return;
    }
    if (rawHost == 'search.bilibili.com') {
      final searchKeyword = BiliEmoteParser.biliSearchKeywordFromUrl(rawUrl);
      router.push(
        searchKeyword == null
            ? '/search'
            : Uri(
                path: '/search',
                queryParameters: {'q': searchKeyword},
              ).toString(),
      );
      return;
    }
  }
  final resolution = resolveMessageLink(rawUrl, title: title);
  if (resolution == null) return;
  if (resolution.kind == MessageLinkTargetKind.external) {
    final uri = resolution.externalUri;
    if (uri != null) await launchExternalBrowserUri(uri);
    return;
  }

  final location = resolution.location!;
  if (router != null) {
    router.push(location);
    return;
  }

  final routeUri = Uri.parse(location);
  if (routeUri.path == '/search') {
    // Without a router, still land on the native searchable route first; if
    // there is no app shell to consume it, fall back to the external browser
    // instead of the built-in webview.
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed != null) await launchExternalBrowserUri(parsed);
    return;
  }
  if (routeUri.path == '/webview') {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: BiliWebViewPage(
            url: routeUri.queryParameters['url'] ?? rawUrl,
            title: routeUri.queryParameters['title'] ?? title,
          ),
        ),
      ),
    );
  } else {
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed != null) await launchExternalBrowserUri(parsed);
  }
}
