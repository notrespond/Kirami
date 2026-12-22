import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/bangumi_channel.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/home_channel_providers.dart';
import '../../../providers/profile_provider.dart';
import '../models/anime_item.dart';
import '../models/anime_watch_progress.dart';
import 'anime_providers.dart';

final Set<String> _followInFlight = <String>{};

String followKeyForAnimeItem(AnimeItem item) => 'catalog:${item.key}';

bool isAnimeFollowed(
  List<AnimeWatchProgress> records,
  AnimeItem item, {
  Iterable<FollowedBangumi> accountFollowed = const [],
}) {
  final key = followKeyForAnimeItem(item);
  if (records.any((record) => record.key == key && record.followed)) {
    return true;
  }
  return item.isPgc &&
      accountFollowed.any((entry) => entry.seasonId == item.seasonId);
}

AnimeWatchProgress _buildFollowRecord(AnimeItem item) => AnimeWatchProgress(
  key: followKeyForAnimeItem(item),
  kind: 'catalog',
  title: item.title,
  coverUrl: item.coverUrl,
  seasonId: item.seasonId,
  ruleId: item.ruleId ?? '',
  ruleName: item.ruleName ?? '',
  detailUrl: item.detailUrl ?? '',
  followed: true,
  updatedAt: DateTime.now(),
);

Future<void> _applyPgcFollow(
  ProviderContainer container, {
  required int mid,
  required AnimeItem item,
  required bool follow,
  AnimeWatchProgress? previousRecord,
}) async {
  final service = await container.read(profileServiceProvider.future);
  final progress = container.read(animeProgressProvider.notifier);
  if (follow) {
    await service.followBangumi(item.seasonId);
    progress.recordProgress(previousRecord ?? _buildFollowRecord(item));
  } else {
    await service.unfollowBangumi(item.seasonId);
    progress.remove(followKeyForAnimeItem(item));
  }
  container.invalidate(bangumiFollowProvider);
  container.invalidate(profileBangumiProvider);
  container.invalidate(profileBangumiCountProvider(mid));
}

String _formatFollowError(Object error) {
  if (error is BiliApiException && error.message.isNotEmpty) {
    return error.message;
  }
  if (error is StateError && error.message.isNotEmpty) {
    return error.message;
  }
  return '$error';
}

Future<void> toggleAnimeFollow(
  BuildContext context,
  WidgetRef ref,
  AnimeItem item, {
  Iterable<FollowedBangumi> accountFollowed = const [],
}) async {
  final key = followKeyForAnimeItem(item);
  final container = ProviderScope.containerOf(context, listen: false);
  final account = container.read(accountProvider).asData?.value;
  final records =
      container.read(animeProgressProvider).asData?.value ??
      const <AnimeWatchProgress>[];
  final effectiveAccountFollowed = account != null && accountFollowed.isEmpty
      ? (container.read(bangumiFollowProvider).asData?.value.items ??
            const <FollowedBangumi>[])
      : accountFollowed;
  final existing = records
      .where((record) => record.key == key && record.followed)
      .firstOrNull;
  final currentlyFollowed = isAnimeFollowed(
    records,
    item,
    accountFollowed: effectiveAccountFollowed,
  );

  if (item.isPgc && account != null) {
    if (!_followInFlight.add(key)) return;
    final mid = account.mid;
    try {
      await _applyPgcFollow(
        container,
        mid: mid,
        item: item,
        follow: !currentlyFollowed,
        previousRecord: existing,
      );
      if (!context.mounted) return;
      final nextFollowed = !currentlyFollowed;
      PiliToast.show(
        context,
        nextFollowed ? '已追番「${item.title}」' : '已取消追番',
        kind: PiliToastKind.success,
        action: PiliToastAction(
          label: '撤销',
          onPressed: () {
            if (!_followInFlight.add(key)) return;
            unawaited(() async {
              try {
                await _applyPgcFollow(
                  container,
                  mid: mid,
                  item: item,
                  follow: currentlyFollowed,
                  previousRecord: existing,
                );
              } catch (error) {
                if (context.mounted) {
                  PiliToast.show(
                    context,
                    '撤销失败：${_formatFollowError(error)}',
                    icon: Icons.error_outline_rounded,
                  );
                }
              } finally {
                _followInFlight.remove(key);
              }
            }());
          },
        ),
      );
    } catch (error) {
      if (context.mounted) {
        final msg = _formatFollowError(error);
        PiliToast.show(
          context,
          currentlyFollowed ? '取消追番失败：$msg' : '追番失败：$msg',
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      _followInFlight.remove(key);
    }
    return;
  }

  final controller = container.read(animeProgressProvider.notifier);
  if (currentlyFollowed && existing != null) {
    controller.remove(key);
    if (!context.mounted) return;
    PiliToast.show(
      context,
      '已取消追番',
      kind: PiliToastKind.success,
      action: PiliToastAction(
        label: '撤销',
        onPressed: () => controller.recordProgress(existing),
      ),
    );
    return;
  }

  controller.recordProgress(_buildFollowRecord(item));
  if (!context.mounted) return;
  PiliToast.show(
    context,
    item.isPgc && account == null
        ? '已加入本地追番（登录 B 站后可同步至账号）'
        : '已追番「${item.title}」',
    kind: PiliToastKind.success,
    action: PiliToastAction(
      label: '撤销',
      onPressed: () => controller.remove(key),
    ),
  );
}
