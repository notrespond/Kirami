import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/profile_service.dart';
import '../features/anime/state/anime_providers.dart';
import '../models/bangumi_channel.dart';
import '../models/profile_info.dart';
import 'app_providers.dart';
import 'home_channel_providers.dart';
import 'player_providers.dart';

final profileServiceProvider = FutureProvider<ProfileService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliProfileService(client);
});

final profileInfoProvider = FutureProvider.autoDispose.family<ProfileInfo, int>(
  (ref, mid) async {
    final service = await ref.watch(profileServiceProvider.future);
    return service.info(mid);
  },
);

/// Fallback for the signed-in user's own profile when the space API does not
/// return an `ip_location`.
final zoneLocationProvider = FutureProvider<String?>((ref) async {
  final service = await ref.watch(profileServiceProvider.future);
  if (service is! BiliProfileService) return null;
  return service.zoneLocation();
});

final profileVideosProvider = FutureProvider.autoDispose
    .family<ProfileVideoPage, ({int mid, String order})>((ref, key) async {
      final service = await ref.watch(profileServiceProvider.future);
      final info = await ref.watch(profileInfoProvider(key.mid).future);
      return service.videos(info, order: key.order);
    });

final profileDynamicsProvider = FutureProvider.autoDispose
    .family<ProfileDynamicPage, int>((ref, mid) async {
      final service = await ref.watch(profileServiceProvider.future);
      return service.dynamics(mid);
    });

final profileFavoritesProvider =
    AsyncNotifierProvider.autoDispose.family<
      ProfileFavoritesController,
      List<ProfileFavoriteFolder>,
      int
    >(ProfileFavoritesController.new);

class ProfileFavoritesController
    extends AsyncNotifier<List<ProfileFavoriteFolder>> {
  ProfileFavoritesController(this.mid);

  final int mid;

  @override
  Future<List<ProfileFavoriteFolder>> build() async {
    final service = await ref.watch(profileServiceProvider.future);
    return service.favorites(mid);
  }

  /// Refreshes in place without flipping the page into a loading state.
  Future<void> refresh() async {
    final service = await ref.read(profileServiceProvider.future);
    final folders = await service.favorites(mid);
    if (!ref.mounted) return;
    state = AsyncData(folders);
  }

  Future<ProfileFavoriteFolder> createFolder({
    required String title,
    String intro = '',
    required bool isPrivate,
  }) async {
    final service = await ref.read(videoActionServiceProvider.future);
    final created = await service.createFolder(
      title: title,
      intro: intro,
      isPrivate: isPrivate,
    );
    final folder = ProfileFavoriteFolder(
      id: created.id,
      mid: mid,
      title: created.title.trim().isEmpty ? title.trim() : created.title,
      intro: created.intro.isEmpty ? intro.trim() : created.intro,
      count: created.count,
      coverUrl: '',
      isPrivate: isPrivate,
      attr: created.attr,
    );
    if (ref.mounted) {
      final current = state.asData?.value ?? const <ProfileFavoriteFolder>[];
      state = AsyncData([folder, ...current]);
    }
    return folder;
  }

  Future<void> editFolder(
    ProfileFavoriteFolder folder, {
    required String title,
    required String intro,
    required bool isPrivate,
  }) async {
    final service = await ref.read(videoActionServiceProvider.future);
    await service.editFolder(
      mediaId: folder.id,
      title: title,
      intro: intro,
      isPrivate: isPrivate,
    );
    if (!ref.mounted) return;
    final attr = (folder.attr & ~1) | (isPrivate ? 1 : 0);
    final current = state.asData?.value ?? const <ProfileFavoriteFolder>[];
    state = AsyncData([
      for (final item in current)
        if (item.id == folder.id)
          item.copyWith(
            title: title.trim(),
            intro: intro.trim(),
            isPrivate: isPrivate,
            attr: attr,
          )
        else
          item,
    ]);
  }

  Future<void> deleteFolder(ProfileFavoriteFolder folder) async {
    if (folder.isDefault) throw StateError('默认收藏夹不可删除');
    final service = await ref.read(videoActionServiceProvider.future);
    await service.deleteFolder(folder.id);
    if (!ref.mounted) return;
    final current = state.asData?.value ?? const <ProfileFavoriteFolder>[];
    state = AsyncData([
      for (final item in current)
        if (item.id != folder.id) item,
    ]);
  }
}

/// Persists the selected profile tab so returning from a sub-page never resets
/// to the first tab.
final profileTabProvider =
    NotifierProvider.family<ProfileTabController, int, int>(
      ProfileTabController.new,
    );

class ProfileTabController extends Notifier<int> {
  ProfileTabController(this.mid);

  final int mid;

  @override
  int build() => 0;

  void select(int value) {
    if (value < 0 || value > 3) return;
    state = value;
  }
}

typedef ProfileBangumiQuery = ({int mid, int type, int status});

class ProfileBangumiState {
  const ProfileBangumiState({
    required this.items,
    required this.page,
    required this.hasMore,
    required this.total,
    this.loadingMore = false,
    this.error,
  });

  final List<FollowedBangumi> items;
  final int page;
  final bool hasMore;
  final int total;
  final bool loadingMore;
  final String? error;

  ProfileBangumiState copyWith({
    List<FollowedBangumi>? items,
    int? page,
    bool? hasMore,
    int? total,
    bool? loadingMore,
    String? error,
    bool clearError = false,
  }) => ProfileBangumiState(
    items: items ?? this.items,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    total: total ?? this.total,
    loadingMore: loadingMore ?? this.loadingMore,
    error: clearError ? null : (error ?? this.error),
  );
}

final profileBangumiProvider =
    AsyncNotifierProvider.autoDispose.family<
      ProfileBangumiController,
      ProfileBangumiState,
      ProfileBangumiQuery
    >(ProfileBangumiController.new);

class ProfileBangumiController
    extends AsyncNotifier<ProfileBangumiState> {
  ProfileBangumiController(this.query);

  final ProfileBangumiQuery query;
  CancelToken? _cancel;
  int _generation = 0;

  @override
  Future<ProfileBangumiState> build() async {
    final token = _cancel = CancelToken();
    ref.onDispose(token.cancel);
    final generation = ++_generation;
    final service = await ref.watch(profileServiceProvider.future);
    final page = await service.bangumi(
      query.mid,
      type: query.type,
      followStatus: query.status,
      page: 1,
      pageSize: 24,
      cancelToken: token,
    );
    if (!ref.mounted || generation != _generation) {
      throw StateError('追番列表已取消');
    }
    if (page.error != null) throw FormatException(page.error!);
    return ProfileBangumiState(
      items: page.items,
      page: 1,
      hasMore: page.hasMore,
      total: page.total,
    );
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null ||
        current.loadingMore ||
        !current.hasMore ||
        _cancel?.isCancelled == true) {
      return;
    }
    final generation = _generation;
    state = AsyncData(current.copyWith(loadingMore: true, clearError: true));
    try {
      final service = await ref.read(profileServiceProvider.future);
      final page = await service.bangumi(
        query.mid,
        type: query.type,
        followStatus: query.status,
        page: current.page + 1,
        pageSize: 24,
        cancelToken: _cancel,
      );
      if (!ref.mounted || generation != _generation) return;
      if (page.error != null) throw FormatException(page.error!);
      final seen = current.items.map((item) => item.seasonId).toSet();
      final nextItems = [
        ...current.items,
        ...page.items.where((item) => seen.add(item.seasonId)),
      ];
      state = AsyncData(
        current.copyWith(
          items: nextItems,
          page: current.page + 1,
          hasMore: page.hasMore,
          total: page.total > 0 ? page.total : current.total,
          loadingMore: false,
          clearError: true,
        ),
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        current.copyWith(
          loadingMore: false,
          error: error is FormatException ? error.message : '$error',
        ),
      );
    }
  }

  Future<void> refresh() async {
    final token = _cancel;
    if (token == null || token.isCancelled) return;
    final generation = ++_generation;
    final service = await ref.read(profileServiceProvider.future);
    final page = await service.bangumi(
      query.mid,
      type: query.type,
      followStatus: query.status,
      page: 1,
      pageSize: 24,
      cancelToken: token,
    );
    if (!ref.mounted || generation != _generation) return;
    if (page.error != null) throw FormatException(page.error!);
    state = AsyncData(
      ProfileBangumiState(
        items: page.items,
        page: 1,
        hasMore: page.hasMore,
        total: page.total,
      ),
    );
  }

  Future<void> setStatus(FollowedBangumi item, int status) async {
    final service = await ref.read(profileServiceProvider.future);
    await service.setBangumiStatus(seasonId: item.seasonId, status: status);
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    final matchesFilter = query.status == 0 || query.status == status;
    final nextItems = matchesFilter
        ? [
            for (final existing in current.items)
              if (existing.seasonId == item.seasonId)
                existing.copyWith(followStatus: status)
              else
                existing,
          ]
        : [
            for (final existing in current.items)
              if (existing.seasonId != item.seasonId) existing,
          ];
    state = AsyncData(
      current.copyWith(
        items: nextItems,
        total: matchesFilter
            ? current.total
            : (current.total > 0 ? current.total - 1 : 0),
        clearError: true,
      ),
    );
    if (!matchesFilter) {
      ref.invalidate(profileBangumiCountProvider(query.mid));
    }
  }

  Future<void> unfollow(FollowedBangumi item) async {
    final service = await ref.read(profileServiceProvider.future);
    await service.unfollowBangumi(item.seasonId);
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(
        items: [
          for (final existing in current.items)
            if (existing.seasonId != item.seasonId) existing,
        ],
        total: current.total > 0 ? current.total - 1 : 0,
        clearError: true,
      ),
    );
    ref.invalidate(profileBangumiCountProvider(query.mid));
    ref.invalidate(bangumiFollowProvider);
    ref
        .read(animeProgressProvider.notifier)
        .remove('catalog:pgc:${item.seasonId}');
  }
}

/// Total of 追番 + 追剧 for the profile header count.
final profileBangumiCountProvider = FutureProvider.autoDispose.family<int, int>(
  (ref, mid) async {
    final token = CancelToken();
    ref.onDispose(token.cancel);
    final service = await ref.watch(profileServiceProvider.future);
    var total = 0;
    for (final type in const [1, 2]) {
      final page = await service.bangumi(
        mid,
        type: type,
        followStatus: 0,
        page: 1,
        pageSize: 1,
        cancelToken: token,
      );
      if (page.error != null) throw FormatException(page.error!);
      total += page.total;
    }
    return total;
  },
);

final profileUserSearchProvider = FutureProvider.autoDispose
    .family<List<ProfileUserSearchItem>, String>((ref, keyword) async {
      if (keyword.trim().isEmpty) return const [];
      final service = await ref.watch(profileServiceProvider.future);
      return service.searchUsers(keyword.trim());
    });
