import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/search/search_direct.dart';
import '../../features/anime/pgc_navigation.dart';
import '../../providers/search_providers.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

/// Routes a detected direct-ID target (BV/av/ss/ep/live/uid/short link) to its
/// destination. Shared by the global title bar and the in-page search field so
/// both entry points behave identically.
Future<void> openSearchDirect(
  BuildContext context,
  WidgetRef ref,
  SearchDirectTarget target, {
  int depth = 0,
  ValueChanged<String>? onUnresolved,
}) async {
  if (depth > 2) return;
  try {
    switch (target.kind) {
      case SearchDirectKind.video:
        final value = target.value;
        if (value.startsWith('BV')) {
          if (context.mounted) context.go('/player?bvid=$value');
          return;
        }
        final aid = int.tryParse(value);
        if (aid == null || aid <= 0) return;
        final service = await ref.read(searchServiceProvider.future);
        final bvid = await service.resolveAv(aid);
        if (bvid != null && context.mounted) context.go('/player?bvid=$bvid');
      case SearchDirectKind.bangumi:
        final url = 'https://www.bilibili.com/bangumi/play/${target.value}';
        if (context.mounted) {
          if (!openPgcFromUrl(context, url)) {
            context.go(
              Uri(path: '/bangumi', queryParameters: {'url': url}).toString(),
            );
          }
        }
      case SearchDirectKind.live:
        if (context.mounted) context.push('/live/${target.value}');
      case SearchDirectKind.user:
        if (context.mounted) context.go('/profile?mid=${target.value}');
      case SearchDirectKind.shortLink:
        final service = await ref.read(searchServiceProvider.future);
        final resolved = await service.resolveShortLink(target.value);
        if (resolved == null || !context.mounted) return;
        final nested = SearchDirectTarget.parse(resolved);
        if (nested != null) {
          await openSearchDirect(
            context,
            ref,
            nested,
            depth: depth + 1,
            onUnresolved: onUnresolved,
          );
        } else {
          onUnresolved?.call(resolved);
        }
    }
  } catch (error) {
    if (context.mounted) PiliToast.show(context, '直达失败：$error');
  }
}
