import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_text_context_menu.dart';
import '../../../features/anime/models/anime_watch_progress.dart';
import '../../../features/anime/pgc_navigation.dart';
import '../../../features/anime/state/anime_providers.dart';
import '../../../models/account.dart';
import '../../../models/bangumi_channel.dart';
import '../../../models/dynamic_item.dart';
import '../../../models/player_route_preview.dart';
import '../../../models/profile_info.dart';
import '../../../models/profile_preferences.dart';
import '../../../models/video_summary.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/profile_preferences_provider.dart';
import '../../../providers/profile_provider.dart';
import '../../../utils/ip_location.dart';
import '../../widgets/bili_level_badge.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_segmented_control.dart';
import '../../widgets/bili_text_field.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../widgets/bili_video_card.dart';
import '../../widgets/bili_video_sliver_grid.dart';
import '../../widgets/content_state.dart';
import '../../widgets/favorite_folder_dialogs.dart';
import '../../widgets/media_card_hover.dart';
import '../../widgets/skeleton/bili_shimmer_skeleton.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';
import 'profile_preferences_sheet.dart';

abstract final class BangumiStatusLabels {
  static String of(int status) => switch (status) {
    1 => '想看',
    2 => '在看',
    3 => '看过',
    _ => '全部',
  };
}

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({
    super.key,
    this.mid,
    this.previewName = '',
    this.previewFace = '',
    this.initialTab,
  });

  final int? mid;
  final String previewName;
  final String previewFace;
  final int? initialTab;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  String _order = 'pubdate';
  bool _favoriteActionBusy = false;
  int _bangumiType = 1;
  int _bangumiStatus = 0;
  final _bangumiSearch = TextEditingController();
  Timer? _bangumiSearchDebounce;
  String _bangumiKeyword = '';
  int? _tabInitializedMid;
  int? _tabOverride;
  int? _activeTab;
  int? _activeMid;
  String? _signOverride;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _bangumiSearchDebounce?.cancel();
    _bangumiSearch.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onBangumiSearchChanged(String value) {
    _bangumiSearchDebounce?.cancel();
    _bangumiSearchDebounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      setState(() => _bangumiKeyword = value.trim());
    });
  }

  void _clearBangumiSearch() {
    _bangumiSearchDebounce?.cancel();
    if (_bangumiSearch.text.isNotEmpty) _bangumiSearch.clear();
    if (_bangumiKeyword.isEmpty) return;
    setState(() => _bangumiKeyword = '');
  }

  void _selectBangumiType(int value) {
    if (value == _bangumiType) return;
    _bangumiSearchDebounce?.cancel();
    _bangumiSearch.clear();
    setState(() {
      _bangumiType = value;
      _bangumiKeyword = '';
    });
  }

  bool _matchesBangumi(FollowedBangumi item, String keyword) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return true;
    bool matches(String haystack) {
      final value = haystack.toLowerCase();
      if (value.contains(query)) return true;
      final compactValue = value.replaceAll(RegExp(r'\s+'), '');
      final compactQuery = query.replaceAll(RegExp(r'\s+'), '');
      return compactQuery.isNotEmpty && compactValue.contains(compactQuery);
    }

    return matches(item.title) || matches(item.subtitle);
  }

  void _onScroll() {
    final mid = _activeMid;
    if (mid == null || _activeTab != 3 || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter > 480) return;
    ref
        .read(
          profileBangumiProvider((
            mid: mid,
            type: _bangumiType,
            status: _bangumiStatus,
          )).notifier,
        )
        .loadMore();
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).asData?.value;
    final mid = widget.mid ?? account?.mid;
    if (mid == null || mid <= 0) {
      return const ContentState(
        icon: Icons.person_outline_rounded,
        title: '登录后查看个人空间',
      );
    }
    final isSelf = account?.mid == mid;
    final storedTab = ref.watch(profileTabProvider(mid));
    if (_tabInitializedMid != mid) {
      _tabInitializedMid = mid;
      _signOverride = null;
      _bangumiType = 1;
      _bangumiStatus = 0;
      _bangumiKeyword = '';
      _bangumiSearchDebounce?.cancel();
      if (_bangumiSearch.text.isNotEmpty) _bangumiSearch.clear();
      final defaultTab = widget.initialTab != null
          ? widget.initialTab!.clamp(0, 3)
          : isSelf
          ? ref.read(profilePreferencesProvider).defaultTab
          : 0;
      _tabOverride = defaultTab.clamp(0, 3);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _tabInitializedMid != mid) return;
        ref.read(profileTabProvider(mid).notifier).select(defaultTab);
        if (mounted && _tabInitializedMid == mid) {
          setState(() => _tabOverride = null);
        }
      });
    }
    final tab = _tabOverride ?? storedTab;
    _activeTab = tab;
    _activeMid = mid;
    final async = ref.watch(profileInfoProvider(mid));
    final info = async.asData?.value;
    final zoneIp =
        info != null && isSelf && normalizeIpLocation(info.ipLocation).isEmpty
        ? normalizeIpLocation(ref.watch(zoneLocationProvider).asData?.value)
        : '';
    final content = info != null
        ? _buildProfile(info, isSelf, account, zoneIp, tab)
        : (async.hasError
              ? ContentState(
                  icon: Icons.person_off_outlined,
                  title: '个人空间加载失败',
                  description: '${async.error}',
                  action: TextButton.icon(
                    onPressed: () => ref.invalidate(profileInfoProvider(mid)),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试'),
                  ),
                )
              : const SizedBox.shrink());
    return DelayedSkeletonSwitcher(
      loading: async.isLoading && !async.hasValue,
      skeleton: SizedBox.expand(
        child: _ProfileSkeleton(
          name: widget.previewName,
          face: widget.previewFace,
        ),
      ),
      child: SizedBox.expand(child: content),
    );
  }

  Widget _buildProfile(
    ProfileInfo info,
    bool isSelf,
    Account? account,
    String zoneIp,
    int tab,
  ) {
    final prefs = ref.watch(profilePreferencesProvider);
    final dynamics = ref
        .watch(profileDynamicsProvider(info.mid))
        .asData
        ?.value
        .items
        .length;
    final favorites = ref
        .watch(profileFavoritesProvider(info.mid))
        .asData
        ?.value
        .length;
    final bangumi = ref
        .watch(profileBangumiCountProvider(info.mid))
        .asData
        ?.value;
    final historyShadow = isSelf
        ? (ref.watch(historyShadowProvider).asData?.value ?? false)
        : false;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(1120.0, constraints.maxWidth);
        return Center(
          child: SizedBox(
            width: width,
            height: constraints.maxHeight,
            child: CustomScrollView(
              key: const Key('profile-page'),
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: _ProfileHeader(
                      info: info,
                      isSelf: isSelf,
                      zoneIp: zoneIp,
                      previewFace: widget.previewFace,
                      sign: _signOverride ?? info.sign,
                      selectedTab: tab,
                      onSelectTab: (value) => ref
                          .read(profileTabProvider(info.mid).notifier)
                          .select(value),
                      videoCount: info.archiveCount,
                      dynamicCount: dynamics,
                      favoriteCount: favorites,
                      bangumiCount: bangumi,
                      coins: isSelf ? account?.coins : null,
                      bcoin: isSelf ? account?.bcoin : null,
                      showUid: prefs.showUid,
                      showIp: prefs.showIp,
                      showStats: prefs.showStats,
                      headerStyle: prefs.headerStyle,
                      historyShadow: historyShadow,
                      onFollowingTap: isSelf
                          ? () => _openRelations(info, 'following')
                          : null,
                      onFansTap: isSelf
                          ? () => _openRelations(info, 'fans')
                          : null,
                      onHistory: () => context.go('/history'),
                      onSettings: () => _openProfilePreferences(info),
                      onMessage: () => _openMessage(info),
                    ),
                  ),
                ),
                ..._tabSlivers(info, tab, isSelf, prefs),
                const SliverToBoxAdapter(child: SizedBox(height: 48)),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _tabSlivers(
    ProfileInfo info,
    int tab,
    bool isSelf,
    ProfilePreferences prefs,
  ) {
    switch (tab) {
      case 0:
        return _videoSlivers(info, prefs);
      case 1:
        return _dynamicSlivers(info);
      case 2:
        return _favoriteSlivers(info, isSelf, prefs);
      default:
        return _bangumiSlivers(info);
    }
  }

  List<Widget> _videoSlivers(ProfileInfo info, ProfilePreferences prefs) {
    final async = ref.watch(
      profileVideosProvider((mid: info.mid, order: _order)),
    );
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              _ProfileSectionTitle(
                title: '投稿视频',
                subtitle: '共 ${formatCount(info.archiveCount)} 个',
              ),
              const Spacer(),
              BiliSegmentedControl<String>(
                values: const ['pubdate', 'click'],
                selected: _order,
                label: (value) => value == 'pubdate' ? '最新发布' : '最多播放',
                onSelected: (value) => setState(() => _order = value),
                scrollable: false,
              ),
            ],
          ),
        ),
      ),
      async.when(
        loading: () => const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: PiliLoader.page(size: 30)),
          ),
        ),
        error: (error, _) => SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.video_library_outlined,
            title: '投稿加载失败',
            description: '$error',
            action: TextButton.icon(
              onPressed: () => ref.invalidate(
                profileVideosProvider((mid: info.mid, order: _order)),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ),
        ),
        data: (page) {
          if (page.items.isEmpty) {
            return const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('暂无投稿视频')),
              ),
            );
          }
          return BiliVideoSliverGrid(
            itemCount: page.items.length,
            compact: prefs.density == ProfileGridDensity.compact,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            crossAxisSpacing: 18,
            mainAxisSpacing: 22,
            itemBuilder: (context, index) {
              final item = page.items[index];
              return BiliVideoCard(
                video: _videoData(item, info),
                showAuthor: false,
                onTap: () => context.push(
                  '/player?bvid=${item.bvid}',
                  extra: PlayerRoutePreview.fromSummary(item),
                ),
              );
            },
          );
        },
      ),
    ];
  }

  List<Widget> _dynamicSlivers(ProfileInfo info) {
    final async = ref.watch(profileDynamicsProvider(info.mid));
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        sliver: const SliverToBoxAdapter(
          child: _ProfileSectionTitle(title: '动态'),
        ),
      ),
      async.when(
        loading: () => const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: PiliLoader.page(size: 30)),
          ),
        ),
        error: (error, _) => SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.dynamic_feed_outlined,
            title: '动态加载失败',
            description: '$error',
            action: TextButton.icon(
              onPressed: () =>
                  ref.invalidate(profileDynamicsProvider(info.mid)),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ),
        ),
        data: (page) {
          if (page.items.isEmpty) {
            return const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('暂无公开动态')),
              ),
            );
          }
          return SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            sliver: SliverList.builder(
              itemCount: page.items.length,
              itemBuilder: (context, index) =>
                  _DynamicCard(item: page.items[index]),
            ),
          );
        },
      ),
    ];
  }

  List<Widget> _favoriteSlivers(
    ProfileInfo info,
    bool isSelf,
    ProfilePreferences prefs,
  ) {
    final async = ref.watch(profileFavoritesProvider(info.mid));
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              const _ProfileSectionTitle(title: '收藏夹'),
              const Spacer(),
              if (isSelf)
                _NewFolderButton(
                  key: const Key('profile-new-favorite-folder'),
                  onTap: _favoriteActionBusy
                      ? null
                      : () => _createFavoriteFolder(info),
                ),
            ],
          ),
        ),
      ),
      async.when(
        loading: () => const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: PiliLoader.page(size: 30)),
          ),
        ),
        error: (error, _) => SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.folder_outlined,
            title: '收藏夹加载失败',
            description: '$error',
            action: TextButton.icon(
              onPressed: () =>
                  ref.invalidate(profileFavoritesProvider(info.mid)),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ),
        ),
        data: (folders) {
          if (folders.isEmpty) {
            return SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: Text(isSelf ? '还没有收藏夹，点击右上角新建' : '暂无公开收藏夹'),
                ),
              ),
            );
          }
          return SliverLayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.crossAxisExtent;
              final compact = prefs.density == ProfileGridDensity.compact;
              final columns = compact
                  ? width >= 1100
                        ? 5
                        : width >= 860
                        ? 4
                        : width >= 620
                        ? 3
                        : 2
                  : width >= 1000
                  ? 4
                  : width >= 720
                  ? 3
                  : 2;
              final spacing = compact ? 12.0 : 16.0;
              final cellWidth =
                  (width - 40 - spacing * (columns - 1)) / columns;
              return SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: spacing,
                    mainAxisExtent: cellWidth * 9 / 16 + 50,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final folder = folders[index];
                    return _FavoriteFolderCard(
                      folder: folder,
                      canManage: isSelf,
                      onTap: () => _openFavoriteFolder(info, folder),
                      onAction: (action) =>
                          _handleFavoriteFolderAction(info, folder, action),
                    );
                  }, childCount: folders.length),
                ),
              );
            },
          );
        },
      ),
    ];
  }

  Future<void> _openFavoriteFolder(
    ProfileInfo info,
    ProfileFavoriteFolder folder,
  ) async {
    final changed = await context.push<bool>(
      Uri(
        path: '/profile/favorites/${folder.id}',
        queryParameters: {'title': folder.title, 'owner': '${info.mid}'},
      ).toString(),
      extra: folder,
    );
    if (changed != true || !mounted) return;
    try {
      await ref.read(profileFavoritesProvider(info.mid).notifier).refresh();
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        '收藏夹同步失败：${favoriteErrorMessage(error)}',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _createFavoriteFolder(ProfileInfo info) async {
    if (_favoriteActionBusy) return;
    _favoriteActionBusy = true;
    try {
      final created = await showFavoriteFolderEditor(
        context,
        creating: true,
        onSubmit: (draft) async {
          await ref
              .read(profileFavoritesProvider(info.mid).notifier)
              .createFolder(
                title: draft.title,
                intro: draft.intro,
                isPrivate: draft.isPrivate,
              );
        },
      );
      if (created && mounted) {
        PiliToast.show(
          context,
          '收藏夹已创建',
          icon: Icons.check_circle_outline_rounded,
        );
      }
    } finally {
      _favoriteActionBusy = false;
    }
  }

  Future<void> _handleFavoriteFolderAction(
    ProfileInfo info,
    ProfileFavoriteFolder folder,
    _FavoriteFolderAction action,
  ) async {
    if (_favoriteActionBusy) return;
    _favoriteActionBusy = true;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      switch (action) {
        case _FavoriteFolderAction.togglePrivacy:
          final detail = await service.folderInfo(folder.id);
          if (detail == null) {
            throw const FormatException('未能读取收藏夹信息');
          }
          final nextPrivate = !detail.isPrivate;
          await ref
              .read(profileFavoritesProvider(info.mid).notifier)
              .editFolder(
                folder,
                title: detail.title.isEmpty ? folder.title : detail.title,
                intro: detail.intro,
                isPrivate: nextPrivate,
              );
          if (!mounted) return;
          PiliToast.show(
            context,
            nextPrivate ? '已设为私密' : '已设为公开',
            icon: Icons.check_circle_outline_rounded,
          );
          break;
        case _FavoriteFolderAction.edit:
          final detail = await service.folderInfo(folder.id);
          if (detail == null) {
            throw const FormatException('未能读取收藏夹信息');
          }
          if (!mounted) return;
          final saved = await showFavoriteFolderEditor(
            context,
            initialTitle: detail.title.isEmpty ? folder.title : detail.title,
            initialIntro: detail.intro,
            initialPrivate: detail.isPrivate,
            onSubmit: (draft) async {
              await ref
                  .read(profileFavoritesProvider(info.mid).notifier)
                  .editFolder(
                    folder,
                    title: draft.title,
                    intro: draft.intro,
                    isPrivate: draft.isPrivate,
                  );
            },
          );
          if (saved && mounted) {
            PiliToast.show(
              context,
              '收藏夹已更新',
              icon: Icons.check_circle_outline_rounded,
            );
          }
          break;
        case _FavoriteFolderAction.delete:
          if (folder.isDefault) return;
          if (!mounted) return;
          final confirmed = await showFavoriteConfirmDialog(
            context,
            title: '删除收藏夹',
            message: '确定删除「${folder.title}」吗？删除后不可恢复，收藏夹内的视频不会从 B 站删除。',
            confirmLabel: '删除',
          );
          if (!confirmed || !mounted) return;
          await ref
              .read(profileFavoritesProvider(info.mid).notifier)
              .deleteFolder(folder);
          if (!mounted) return;
          PiliToast.show(
            context,
            '收藏夹已删除',
            icon: Icons.check_circle_outline_rounded,
          );
          break;
      }
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      _favoriteActionBusy = false;
    }
  }

  List<Widget> _bangumiSlivers(ProfileInfo info) {
    final cs = Theme.of(context).colorScheme;
    final query = (mid: info.mid, type: _bangumiType, status: _bangumiStatus);
    final async = ref.watch(profileBangumiProvider(query));
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        sliver: SliverToBoxAdapter(
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              BiliSegmentedControl<int>(
                values: const [1, 2],
                selected: _bangumiType,
                scrollable: false,
                label: (value) => value == 1 ? '追番' : '追剧',
                onSelected: _selectBangumiType,
              ),
              BiliSegmentedControl<int>(
                values: const [0, 1, 2, 3],
                selected: _bangumiStatus,
                scrollable: false,
                label: (value) => switch (value) {
                  1 => '想看',
                  2 => '在看',
                  3 => '看过',
                  _ => '全部',
                },
                onSelected: (value) => setState(() => _bangumiStatus = value),
              ),
              SizedBox(
                width: 240,
                child: BiliTextField(
                  key: const Key('profile-bangumi-search-field'),
                  fieldKey: const Key('profile-bangumi-search'),
                  controller: _bangumiSearch,
                  hintText: '搜索追番 / 追剧',
                  height: 32,
                  prefix: Icon(
                    Icons.search_rounded,
                    size: 15,
                    color: cs.onSurfaceVariant,
                  ),
                  suffix: _bangumiKeyword.isEmpty
                      ? null
                      : GestureDetector(
                          key: const Key('profile-bangumi-search-clear'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _clearBangumiSearch,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.cancel_rounded,
                              size: 15,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                  onChanged: _onBangumiSearchChanged,
                ),
              ),
            ],
          ),
        ),
      ),
      ...async.when<List<Widget>>(
        loading: () => const [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: PiliLoader.page(size: 30)),
            ),
          ),
        ],
        error: (error, _) => [
          SliverToBoxAdapter(
            child: ContentState(
              icon: Icons.live_tv_outlined,
              title: '追番加载失败',
              description: '$error',
              action: TextButton.icon(
                onPressed: () => ref.invalidate(profileBangumiProvider(query)),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重试'),
              ),
            ),
          ),
        ],
        data: (state) {
          final keyword = _bangumiKeyword;
          final visible = keyword.isEmpty
              ? state.items
              : [
                  for (final item in state.items)
                    if (_matchesBangumi(item, keyword)) item,
                ];
          if (state.items.isEmpty) {
            return [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      _bangumiStatus == 0
                          ? '暂无${_bangumiType == 1 ? '追番' : '追剧'}'
                          : '该状态下暂无${_bangumiType == 1 ? '追番' : '追剧'}',
                    ),
                  ),
                ),
              ),
            ];
          }
          if (visible.isEmpty) {
            final typeLabel = _bangumiType == 1 ? '追番' : '追剧';
            return [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.search_off_rounded,
                          size: 28,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '已加载的 ${state.items.length} 部$typeLabel中没有匹配「$keyword」',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 12.5,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          state.hasMore
                              ? '可以加载更多后继续搜索，或清空搜索查看全部。'
                              : '试试其他关键词，或清空搜索查看全部。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            if (state.hasMore)
                              TextButton.icon(
                                key: const Key('profile-bangumi-search-more'),
                                onPressed: state.loadingMore
                                    ? null
                                    : () => ref
                                          .read(
                                            profileBangumiProvider(query)
                                                .notifier,
                                          )
                                          .loadMore(),
                                icon: state.loadingMore
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: PiliLoader.micro(),
                                      )
                                    : const Icon(
                                        Icons.expand_more_rounded,
                                        size: 18,
                                      ),
                                label: Text(
                                  state.loadingMore ? '加载中…' : '加载更多以扩大搜索范围',
                                ),
                              ),
                            TextButton(
                              key: const Key(
                                'profile-bangumi-search-empty-clear',
                              ),
                              onPressed: _clearBangumiSearch,
                              child: const Text('清空搜索'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ];
          }
          return [
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.crossAxisExtent;
                final columns = width >= 1000
                    ? 5
                    : width >= 760
                    ? 4
                    : width >= 560
                    ? 3
                    : 2;
                const gap = 16.0;
                final cellWidth = (width - 40 - gap * (columns - 1)) / columns;
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: gap,
                      mainAxisSpacing: 18,
                      mainAxisExtent: cellWidth * 4 / 3 + 78,
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final item = visible[index];
                      return _ProfileBangumiCard(
                        item: item,
                        isCinema: _bangumiType == 2,
                        onTap: () => _openBangumi(item),
                        onSetStatus: (status) =>
                            _setBangumiStatus(info.mid, item, status),
                        onUnfollow: () => _unfollowBangumi(info.mid, item),
                      );
                    }, childCount: visible.length),
                  ),
                );
              },
            ),
            if (state.error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: Text(
                      state.error!,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ),
            if (state.total > 0 || keyword.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Center(
                    child: Text(
                      keyword.isEmpty
                          ? '共 ${state.total} 部'
                          : '已加载 ${state.items.length} 部 · 匹配 ${visible.length} 部',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            if (state.hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Center(
                    child: TextButton.icon(
                      onPressed: state.loadingMore
                          ? null
                          : () => ref
                                .read(profileBangumiProvider(query).notifier)
                                .loadMore(),
                      icon: state.loadingMore
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: PiliLoader.micro(),
                            )
                          : const Icon(Icons.expand_more_rounded, size: 18),
                      label: Text(state.loadingMore ? '加载中…' : '加载更多'),
                    ),
                  ),
                ),
              ),
          ];
        },
      ),
    ];
  }

  Future<void> _openBangumi(FollowedBangumi item) async {
    var epId = 0;
    var positionMs = 0;
    final records =
        ref.read(animeProgressProvider).asData?.value ??
        const <AnimeWatchProgress>[];
    for (final record in records) {
      if (record.seasonId != item.seasonId) continue;
      const prefix = 'pgc:ep:';
      if (record.episodeUrl.startsWith(prefix)) {
        epId = int.tryParse(record.episodeUrl.substring(prefix.length)) ?? 0;
      }
      positionMs = record.positionMs;
      break;
    }
    if (epId <= 0) {
      final number = int.tryParse(
        RegExp(r'第\s*(\d+)\s*话').firstMatch(item.rawProgress)?.group(1) ?? '',
      );
      if (number != null && number > 0) {
        try {
          final adapter = await ref.read(piliBiliPgcAdapterProvider.future);
          final season = await adapter.fetchSeason(item.seasonId);
          epId = season.episodeByNumber(number)?.epId ?? 0;
        } catch (_) {
          epId = 0;
        }
      }
    }
    if (positionMs <= 0) {
      final time = RegExp(r'(\d+):(\d{2})').firstMatch(item.rawProgress);
      if (time != null) {
        positionMs =
            (int.parse(time.group(1)!) * 60 + int.parse(time.group(2)!)) * 1000;
      }
    }
    if (!mounted) return;
    openPgcPlayer(
      context,
      seasonId: item.seasonId,
      epId: epId,
      title: item.title,
      coverUrl: item.coverUrl,
      startPositionMs: positionMs,
    );
  }

  Future<void> _setBangumiStatus(
    int mid,
    FollowedBangumi item,
    int status,
  ) async {
    if (item.followStatus == status) {
      PiliToast.show(context, '当前已是「${BangumiStatusLabels.of(status)}」');
      return;
    }
    final query = (mid: mid, type: _bangumiType, status: _bangumiStatus);
    try {
      await ref
          .read(profileBangumiProvider(query).notifier)
          .setStatus(item, status);
      if (!mounted) return;
      PiliToast.show(
        context,
        '已标记为「${BangumiStatusLabels.of(status)}」',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _unfollowBangumi(int mid, FollowedBangumi item) async {
    final typeLabel = _bangumiType == 1 ? '追番' : '追剧';
    final confirmed = await showFavoriteConfirmDialog(
      context,
      title: '取消$typeLabel',
      message: '确定取消「${item.title}」的$typeLabel吗？取消后会从列表移除，可随时重新关注。',
      confirmLabel: '取消$typeLabel',
    );
    if (!confirmed || !mounted) return;
    final query = (mid: mid, type: _bangumiType, status: _bangumiStatus);
    try {
      await ref.read(profileBangumiProvider(query).notifier).unfollow(item);
      if (!mounted) return;
      PiliToast.show(
        context,
        '已取消$typeLabel',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _openRelations(ProfileInfo info, String initialTab) async {
    final changed = await context.push<bool>(
      Uri(
        path: '/profile/relations',
        queryParameters: {
          'mid': '${info.mid}',
          'tab': initialTab,
          'following': '${info.followingCount}',
          'fans': '${info.follower}',
        },
      ).toString(),
    );
    if (changed != true || !mounted) return;
    // The profile header reads following/fans from ProfileInfo; refreshing it
    // in place updates the counts without flipping the account provider into
    // its loading state (which would briefly hide the page).
    ref.invalidate(profileInfoProvider(info.mid));
  }

  Future<void> _openProfilePreferences(ProfileInfo info) async {
    await showProfilePreferencesSheet(
      context,
      info: info,
      initialSign: _signOverride ?? info.sign,
      onSignatureSaved: (sign) {
        if (mounted) setState(() => _signOverride = sign);
      },
    );
  }

  BiliVideoItemData _videoData(VideoSummary item, ProfileInfo info) {
    final face = info.face.isNotEmpty ? info.face : widget.previewFace;
    return BiliVideoItemData(
      id: item.bvid,
      bvid: item.bvid,
      aid: item.aid,
      ownerMid: item.ownerMid,
      title: item.title,
      upName: item.ownerName,
      viewsText: formatCount(item.viewCount),
      danmakuText: formatCount(item.danmakuCount),
      publishedText: formatRelativeTime(item.publishedAt),
      duration: item.durationText,
      badge: item.typeName ?? '',
      category: item.typeName ?? '',
      coverUrl: item.coverUrl,
      avatarUrl: face,
    );
  }

  void _openMessage(ProfileInfo info) {
    context.push(
      '/messages?tab=whisper&talkerId=${info.mid}'
      '&name=${Uri.encodeQueryComponent(info.name)}'
      '&face=${Uri.encodeQueryComponent(info.face)}',
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.info,
    required this.isSelf,
    required this.zoneIp,
    required this.previewFace,
    required this.sign,
    required this.selectedTab,
    required this.onSelectTab,
    required this.videoCount,
    required this.dynamicCount,
    required this.favoriteCount,
    required this.bangumiCount,
    required this.coins,
    required this.bcoin,
    required this.showUid,
    required this.showIp,
    required this.showStats,
    required this.headerStyle,
    required this.historyShadow,
    required this.onHistory,
    required this.onSettings,
    required this.onMessage,
    this.onFollowingTap,
    this.onFansTap,
  });

  final ProfileInfo info;
  final bool isSelf;
  final String zoneIp;
  final String previewFace;
  final String sign;
  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final int videoCount;
  final int? dynamicCount;
  final int? favoriteCount;
  final int? bangumiCount;
  final int? coins;
  final int? bcoin;
  final bool showUid;
  final bool showIp;
  final bool showStats;
  final ProfileHeaderStyle headerStyle;
  final bool historyShadow;
  final VoidCallback onHistory;
  final VoidCallback onSettings;
  final VoidCallback onMessage;
  final VoidCallback? onFollowingTap;
  final VoidCallback? onFansTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final borderColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.12);
    return Container(
      key: const Key('profile-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: borderColor,
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 118,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _banner(cs),
                Positioned(
                  top: 12,
                  right: 16,
                  child: _RolePill(text: isSelf ? '我的个人空间' : 'UP 主个人空间'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final identity = _identity(context);
                final stats = showStats
                    ? _ProfileStats(
                        info: info,
                        isSelf: isSelf,
                        coins: coins,
                        bcoin: bcoin,
                        onFollowingTap: onFollowingTap,
                        onFansTap: onFansTap,
                      )
                    : null;
                final actions = _actions(context);
                if (constraints.maxWidth < 820) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      identity,
                      const SizedBox(height: 16),
                      if (constraints.maxWidth < 560) ...[
                        if (stats != null) ...[
                          Align(alignment: Alignment.centerLeft, child: stats),
                          const SizedBox(height: 12),
                        ],
                        Align(alignment: Alignment.centerLeft, child: actions),
                      ] else
                        Row(
                          children: [
                            ?stats,
                            const Spacer(),
                            const SizedBox(width: 20),
                            actions,
                          ],
                        ),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: identity),
                    const SizedBox(width: 20),
                    if (stats != null) ...[stats, const SizedBox(width: 20)],
                    actions,
                  ],
                );
              },
            ),
          ),
          _ProfileTabBar(
            selected: selectedTab,
            onSelect: onSelectTab,
            counts: [videoCount, dynamicCount, favoriteCount, bangumiCount],
          ),
        ],
      ),
    );
  }

  Widget _banner(ColorScheme cs) {
    if (headerStyle == ProfileHeaderStyle.topPhoto &&
        info.topPhoto.isNotEmpty) {
      return Stack(
        fit: StackFit.expand,
        children: [
          BiliNetworkImage(
            url: info.topPhoto,
            memCacheWidth: 1120,
            preset: BiliImagePreset.original,
            fallback: _gradientBanner(cs),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.10),
                  Colors.black.withValues(alpha: 0.52),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (headerStyle == ProfileHeaderStyle.charcoal) {
      return ColoredBox(color: cs.surfaceContainerHigh);
    }
    return _gradientBanner(cs);
  }

  Widget _gradientBanner(ColorScheme cs) => Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              cs.primaryContainer,
              cs.surfaceContainerHigh,
              cs.tertiaryContainer.withValues(alpha: 0.68),
            ],
          ),
        ),
      ),
      CustomPaint(painter: _ProfileBannerPainter(cs)),
    ],
  );

  Widget _identity(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final infoIp = normalizeIpLocation(info.ipLocation);
    final displayIp = infoIp.isNotEmpty ? infoIp : normalizeIpLocation(zoneIp);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Transform.translate(
          offset: const Offset(0, -34),
          child: _ProfileAvatar(info: info, fallbackFace: previewFace),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      info.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                    if (info.level > 0)
                      BiliLevelBadge(
                        level: info.level,
                        isSeniorMember: info.isSeniorMember,
                      ),
                    if (info.isVip) _VipPill(label: info.vipLabel),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  sign.isEmpty ? '这个人很神秘，什么都没有写。' : sign,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface.withValues(alpha: 0.86),
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    height: 1.45,
                  ),
                ),
                if (showUid || (showIp && displayIp.isNotEmpty)) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (showUid) _UidCapsule(mid: info.mid),
                      if (showIp && displayIp.isNotEmpty)
                        _IpCapsule(location: displayIp),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    alignment: WrapAlignment.end,
    children: isSelf
        ? [
            _ProfileActionButton(
              key: const Key('profile-history'),
              icon: Icons.history_rounded,
              label: '观看历史',
              hint: historyShadow ? '已暂停记录' : null,
              background: Theme.of(context).colorScheme.surfaceContainerHigh,
              foreground: Theme.of(context).colorScheme.onSurface,
              onTap: onHistory,
            ),
            _ProfileActionButton(
              key: const Key('profile-settings'),
              icon: Icons.tune_rounded,
              label: '偏好设置',
              background: Theme.of(context).colorScheme.primaryContainer,
              foreground: Theme.of(context).colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w500,
              onTap: onSettings,
            ),
          ]
        : [
            _ProfileActionButton(
              key: const Key('profile-message'),
              icon: Icons.chat_bubble_outline_rounded,
              label: '发消息',
              background: Theme.of(context).colorScheme.surfaceContainerHigh,
              foreground: Theme.of(context).colorScheme.onSurface,
              onTap: onMessage,
            ),
            _FollowButton(mid: info.mid, following: info.following),
          ],
  );
}

BoxDecoration _metaCapsuleDecoration(
  BuildContext context, {
  bool hover = false,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final base = isDark ? Colors.white : Colors.black;
  final alpha = isDark ? (hover ? 0.09 : 0.06) : (hover ? 0.08 : 0.05);
  return BoxDecoration(
    color: base.withValues(alpha: alpha),
    borderRadius: BorderRadius.circular(5),
    border: Border.all(
      color: isDark
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.black.withValues(alpha: 0.08),
      width: 1,
      strokeAlign: BorderSide.strokeAlignInside,
    ),
  );
}

class _UidCapsule extends StatefulWidget {
  const _UidCapsule({required this.mid});

  final int mid;

  @override
  State<_UidCapsule> createState() => _UidCapsuleState();
}

class _UidCapsuleState extends State<_UidCapsule> {
  bool _hover = false;

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: '${widget.mid}'));
    } catch (_) {
      if (!context.mounted) return;
      PiliToast.show(context, '复制失败，请重试');
      return;
    }
    if (!context.mounted) return;
    PiliToast.show(context, '已复制 UID: ${widget.mid}');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        child: InkWell(
          key: const Key('profile-uid-capsule'),
          borderRadius: BorderRadius.circular(5),
          onTap: () => unawaited(_copy(context)),
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashColor: Colors.transparent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 21,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: _metaCapsuleDecoration(context, hover: _hover),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  'UID',
                  style: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    height: 1,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${widget.mid}',
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    height: 1,
                    fontFamily: 'Consolas',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedOpacity(
                  opacity: _hover ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Icon(
                    Icons.copy_rounded,
                    size: 11,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IpCapsule extends StatelessWidget {
  const _IpCapsule({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trimmed = location.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();
    final color = cs.onSurfaceVariant;
    return Container(
      key: const Key('profile-ip-capsule'),
      height: 21,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: _metaCapsuleDecoration(context),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.location_on_outlined, size: 11.5, color: color),
          const SizedBox(width: 3),
          Text(
            'IP 属地：$trimmed',
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w500,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({required this.info, required this.fallbackFace});

  final ProfileInfo info;
  final String fallbackFace;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final face = info.face.isNotEmpty ? info.face : fallbackFace;
    return SizedBox(
      width: 76,
      height: 76,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                shape: BoxShape.circle,
              ),
              child: BiliNetworkImage(
                url: face,
                width: 68,
                height: 68,
                memCacheWidth: 160,
                preset: BiliImagePreset.avatar,
                borderRadius: BorderRadius.circular(34),
                fallbackText: info.name,
              ),
            ),
          ),
          if (info.isVip)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.surfaceContainer, width: 2),
                ),
                child: Text(
                  'V',
                  style: TextStyle(
                    color: cs.onPrimary,
                    fontSize: 9,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  const _RolePill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.64),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          text,
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _VipPill extends StatelessWidget {
  const _VipPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          style: TextStyle(
            color: cs.primary,
            fontSize: 9,
            height: 1,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ProfileStats extends StatelessWidget {
  const _ProfileStats({
    required this.info,
    required this.isSelf,
    this.coins,
    this.bcoin,
    this.onFollowingTap,
    this.onFansTap,
  });

  final ProfileInfo info;
  final bool isSelf;
  final int? coins;
  final int? bcoin;
  final VoidCallback? onFollowingTap;
  final VoidCallback? onFansTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.07);
    Widget divider() => Container(width: 1, height: 24, color: dividerColor);
    return Container(
      key: const Key('profile-stats'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSelf) ...[
            _StatColumn(
              key: const Key('profile-stat-coins'),
              label: '硬币',
              value: coins,
            ),
            divider(),
            _StatColumn(
              key: const Key('profile-stat-bcoin'),
              label: 'B币',
              value: bcoin,
            ),
            divider(),
          ],
          _StatColumn(
            key: const Key('profile-stat-following'),
            label: '关注',
            value: info.followingCount,
            hoverable: onFollowingTap != null,
            onTap: onFollowingTap,
          ),
          divider(),
          _StatColumn(
            key: const Key('profile-stat-followers'),
            label: '粉丝',
            value: info.follower,
            hoverable: onFansTap != null,
            onTap: onFansTap,
          ),
        ],
      ),
    );
  }
}

class _StatColumn extends StatefulWidget {
  const _StatColumn({
    super.key,
    required this.label,
    required this.value,
    this.hoverable = false,
    this.onTap,
  });

  final String label;
  final int? value;
  final bool hoverable;
  final VoidCallback? onTap;

  @override
  State<_StatColumn> createState() => _StatColumnState();
}

class _StatColumnState extends State<_StatColumn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hovered = widget.hoverable && _hover;
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : widget.hoverable
          ? SystemMouseCursors.basic
          : MouseCursor.defer,
      onEnter: widget.hoverable ? (_) => setState(() => _hover = true) : null,
      onExit: widget.hoverable ? (_) => setState(() => _hover = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minWidth: 64),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: hovered
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.value == null ? '—' : formatCount(widget.value!),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                style: TextStyle(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileActionButton extends StatefulWidget {
  const _ProfileActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.fontWeight = FontWeight.w500,
    this.hint,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;
  final FontWeight fontWeight;
  final String? hint;

  @override
  State<_ProfileActionButton> createState() => _ProfileActionButtonState();
}

class _ProfileActionButtonState extends State<_ProfileActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final background = _hover
        ? Color.lerp(widget.background, widget.foreground, 0.08)!
        : widget.background;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: widget.foreground),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  color: widget.foreground,
                  fontSize: 12,
                  fontWeight: widget.fontWeight,
                ),
              ),
              if (widget.hint != null) ...[
                const SizedBox(width: 5),
                Text(
                  widget.hint!,
                  style: TextStyle(
                    color: widget.foreground.withValues(alpha: 0.62),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FollowButton extends ConsumerStatefulWidget {
  const _FollowButton({required this.mid, required this.following});

  final int mid;
  final bool following;

  @override
  ConsumerState<_FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends ConsumerState<_FollowButton> {
  late bool _following = widget.following;
  bool _busy = false;

  @override
  void didUpdateWidget(covariant _FollowButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mid != widget.mid) {
      _following = widget.following;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) {
      _toast('请先登录后再关注');
      return;
    }
    if (account.mid == widget.mid) return;
    setState(() => _busy = true);
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.follow(mid: widget.mid, follow: !_following);
      if (!mounted) return;
      setState(() => _following = !_following);
    } catch (error) {
      if (!mounted) return;
      _toast('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String message) {
    PiliToast.show(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _ProfileActionButton(
      key: const Key('profile-follow'),
      icon: _following ? Icons.check_rounded : Icons.person_add_alt_1_rounded,
      label: _following ? '已关注' : '+ 关注',
      background: _following ? cs.secondaryContainer : cs.primary,
      foreground: _following ? cs.onSecondaryContainer : cs.onPrimary,
      fontWeight: FontWeight.w500,
      onTap: _busy ? () {} : _toggle,
    );
  }
}

class _ProfileTabBar extends StatelessWidget {
  const _ProfileTabBar({
    required this.selected,
    required this.onSelect,
    required this.counts,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final List<int?> counts;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const labels = ['投稿视频', '动态', '收藏夹', '追番'];
    const icons = [
      Icons.video_library_outlined,
      Icons.article_outlined,
      Icons.folder_outlined,
      Icons.live_tv_outlined,
    ];
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: cs.surfaceContainerLow),
      foregroundDecoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.08),
            width: 1,
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              _ProfileTabItem(
                key: Key('profile-tab-$i'),
                label: labels[i],
                icon: icons[i],
                count: i < counts.length ? counts[i] : null,
                selected: selected == i,
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileTabItem extends StatefulWidget {
  const _ProfileTabItem({
    super.key,
    required this.label,
    required this.icon,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ProfileTabItem> createState() => _ProfileTabItemState();
}

class _ProfileTabItemState extends State<_ProfileTabItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.selected ? cs.primary : cs.onSurfaceVariant;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover && !widget.selected
                ? cs.surfaceContainerHigh.withValues(alpha: 0.5)
                : Colors.transparent,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: color),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                builder: (context, animatedColor, _) {
                  final active = animatedColor ?? color;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 16, color: active),
                      const SizedBox(width: 6),
                      Text(
                        widget.label,
                        style: TextStyle(
                          color: active,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (widget.count != null) ...[
                        const SizedBox(width: 5),
                        Text(
                          formatCount(widget.count!),
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 10,
                            fontFamily: 'Consolas',
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
              Positioned(
                bottom: 0,
                child: AnimatedContainer(
                  key: Key('profile-tab-indicator-${widget.label}'),
                  duration: const Duration(milliseconds: 200),
                  curve: const Cubic(0.2, 0, 0, 1),
                  width: widget.selected ? 24 : 0,
                  height: 2,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _FavoriteFolderAction { togglePrivacy, edit, delete }

class _NewFolderButton extends StatefulWidget {
  const _NewFolderButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  State<_NewFolderButton> createState() => _NewFolderButtonState();
}

class _NewFolderButtonState extends State<_NewFolderButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: _hover && enabled
                ? cs.surfaceContainerHigh
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.add_rounded,
                size: 15,
                color: enabled ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                '新建收藏夹',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: enabled ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileSectionTitle extends StatelessWidget {
  const _ProfileSectionTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            color: cs.onSurface,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(width: 8),
          Text(
            subtitle!,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10.5),
          ),
        ],
      ],
    );
  }
}

class _FavoriteFolderCard extends StatefulWidget {
  const _FavoriteFolderCard({
    required this.folder,
    required this.onTap,
    this.canManage = false,
    this.onAction,
  });

  final ProfileFavoriteFolder folder;
  final VoidCallback onTap;
  final bool canManage;
  final ValueChanged<_FavoriteFolderAction>? onAction;

  @override
  State<_FavoriteFolderCard> createState() => _FavoriteFolderCardState();
}

class _FavoriteFolderCardState extends State<_FavoriteFolderCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final borderColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.12);
    final folder = widget.folder;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: MediaCardSurface(
        surfaceKey: Key('favorite-folder-hover-frame-${widget.folder.id}'),
        transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: borderColor,
            width: 1.5,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (folder.count == 0)
                      _emptyCover(cs)
                    else
                      BiliNetworkImage(
                        url: folder.coverUrl,
                        memCacheWidth: 320,
                        fallback: _coverFallback(cs),
                      ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _FolderPrivacyPill(isPrivate: folder.isPrivate),
                          if (widget.canManage) ...[
                            const SizedBox(width: 6),
                            PiliPopoverMenu<_FavoriteFolderAction>(
                              key: Key('favorite-folder-menu-${folder.id}'),
                              tooltip: '管理收藏夹',
                              width: 176,
                              items: [
                                PiliPopoverMenuItem(
                                  value: _FavoriteFolderAction.togglePrivacy,
                                  key: Key(
                                    'favorite-folder-privacy-${folder.id}',
                                  ),
                                  label: folder.isPrivate ? '设为公开' : '设为私密',
                                  icon: folder.isPrivate
                                      ? Icons.lock_open_rounded
                                      : Icons.lock_outline_rounded,
                                ),
                                PiliPopoverMenuItem(
                                  value: _FavoriteFolderAction.edit,
                                  key: Key('favorite-folder-edit-${folder.id}'),
                                  label: '编辑收藏夹',
                                  icon: Icons.edit_outlined,
                                ),
                                if (!folder.isDefault)
                                  PiliPopoverMenuItem(
                                    value: _FavoriteFolderAction.delete,
                                    key: Key(
                                      'favorite-folder-delete-${folder.id}',
                                    ),
                                    label: '删除收藏夹',
                                    icon: Icons.delete_outline_rounded,
                                  ),
                              ],
                              onSelected: (value) =>
                                  widget.onAction?.call(value),
                              trigger: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                width: 24,
                                height: 20,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(
                                    alpha: _hover ? 0.68 : 0.52,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(
                                  Icons.more_horiz_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (folder.count > 0)
                      Positioned(
                        left: 8,
                        bottom: 8,
                        child: Container(
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.58),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${folder.count} 个内容',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              height: 1,
                              fontFamily: 'Consolas',
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          folder.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _hover ? cs.primary : cs.onSurface,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyCover(ColorScheme cs) => ColoredBox(
    color: cs.surfaceContainerHigh,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.folder_open_rounded,
            size: 28,
            color: cs.onSurfaceVariant.withValues(alpha: 0.72),
          ),
          const SizedBox(height: 6),
          Text(
            '空收藏夹',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10.5),
          ),
        ],
      ),
    ),
  );

  Widget _coverFallback(ColorScheme cs) => ColoredBox(
    color: cs.surfaceContainerHigh,
    child: Center(
      child: Icon(
        Icons.image_outlined,
        size: 26,
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
      ),
    ),
  );
}

class _FolderPrivacyPill extends StatelessWidget {
  const _FolderPrivacyPill({required this.isPrivate});

  final bool isPrivate;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        isPrivate ? '私密' : '公开',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _ProfileBangumiCard extends StatefulWidget {
  const _ProfileBangumiCard({
    required this.item,
    required this.isCinema,
    required this.onTap,
    required this.onSetStatus,
    required this.onUnfollow,
  });

  final FollowedBangumi item;
  final bool isCinema;
  final VoidCallback onTap;
  final ValueChanged<int> onSetStatus;
  final VoidCallback onUnfollow;

  @override
  State<_ProfileBangumiCard> createState() => _ProfileBangumiCardState();
}

class _ProfileBangumiCardState extends State<_ProfileBangumiCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final borderColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: MediaCardSurface(
        surfaceKey: Key('profile-bangumi-hover-frame-${widget.item.seasonId}'),
        transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: borderColor,
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BiliNetworkImage(
                      url: item.coverUrl,
                      memCacheWidth: 360,
                      preset: BiliImagePreset.bangumiPoster,
                      fallback: ColoredBox(
                        color: cs.surfaceContainerHigh,
                        child: Icon(
                          Icons.live_tv_outlined,
                          size: 26,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                    if (item.statusLabel.isNotEmpty)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: _BangumiStatusPill(label: item.statusLabel),
                      ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 160),
                        opacity: _hover ? 1 : 0.72,
                        child: PiliPopoverMenu<String>(
                          key: Key('profile-bangumi-menu-${item.seasonId}'),
                          tooltip: '追番管理',
                          width: 168,
                          items: [
                            for (final entry in const [
                              (1, '想看', Icons.visibility_outlined),
                              (2, '在看', Icons.play_circle_outline_rounded),
                              (3, '看过', Icons.check_circle_outline_rounded),
                            ])
                              PiliPopoverMenuItem(
                                value: 'status:${entry.$1}',
                                label: entry.$2,
                                icon: entry.$3,
                                selected: item.followStatus == entry.$1,
                              ),
                            PiliPopoverMenuItem(
                              value: 'cancel',
                              label: widget.isCinema ? '取消追剧' : '取消追番',
                              icon: Icons.delete_outline_rounded,
                              dividerAfter: false,
                            ),
                          ],
                          onSelected: (value) {
                            if (value == 'cancel') {
                              widget.onUnfollow();
                              return;
                            }
                            final status = int.tryParse(value.split(':').last);
                            if (status != null) widget.onSetStatus(status);
                          },
                          trigger: Container(
                            width: 24,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.58),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(
                              Icons.more_horiz_rounded,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _hover ? cs.primary : cs.onSurface,
                        fontSize: 11.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.updateText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 10,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.play_arrow_rounded,
                          size: 11,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: Text(
                            item.watchText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 10,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BangumiStatusPill extends StatelessWidget {
  const _BangumiStatusPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _DynamicCard extends StatelessWidget {
  const _DynamicCard({required this.item});

  final DynamicItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 26,
                  height: 26,
                  child: BiliNetworkImage(
                    url: item.author.face,
                    memCacheWidth: 80,
                    preset: BiliImagePreset.avatar,
                    fallbackText: item.author.name,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.author.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  item.timeText,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10),
                ),
              ],
            ),
            if (item.text.isNotEmpty) ...[
              const SizedBox(height: 7),
              SelectionArea(
                contextMenuBuilder: buildPiliSelectableContextMenu,
                child: Text(
                  item.text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (item.hasMedia) ...[
              const SizedBox(height: 8),
              GestureDetector(
                onTap: item.isVideo
                    ? () => context.push('/player?bvid=${item.bvid}')
                    : item.isLive
                    ? () => context.push('/live/${item.roomId}')
                    : null,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      if (item.coverUrl.isNotEmpty)
                        SizedBox(
                          width: 112,
                          height: 63,
                          child: BiliNetworkImage(
                            url: item.coverUrl,
                            memCacheWidth: 360,
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title.isEmpty
                                    ? item.originalText
                                    : item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurface,
                                  fontSize: 11.5,
                                  height: 1.35,
                                ),
                              ),
                              if (item.stats.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  item.stats,
                                  style: TextStyle(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 9.5,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton({required this.name, required this.face});

  final String name;
  final String face;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: BiliShimmerScope(
          child: SingleChildScrollView(
            key: const Key('profile-loading-skeleton'),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipOval(
                      child: face.isEmpty
                          ? const BiliSkeletonBone(
                              width: 78,
                              height: 78,
                              borderRadius: 999,
                            )
                          : BiliNetworkImage(
                              url: face,
                              width: 78,
                              height: 78,
                              memCacheWidth: 160,
                              preset: BiliImagePreset.avatar,
                              fallbackText: name,
                            ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (name.isEmpty)
                            const BiliSkeletonBone(width: 160, height: 22)
                          else
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurface,
                                fontSize: 20,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          const SizedBox(height: 10),
                          const BiliSkeletonBone(width: 260, height: 12),
                          const SizedBox(height: 8),
                          const BiliSkeletonBone(width: 190, height: 12),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < 4; i++)
                      const BiliSkeletonBone(
                        width: 72,
                        height: 32,
                        borderRadius: 8,
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 960
                        ? 4
                        : constraints.maxWidth >= 640
                        ? 3
                        : 2;
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: columns * 2,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 18,
                        mainAxisSpacing: 18,
                        childAspectRatio: 1.45,
                      ),
                      itemBuilder: (context, index) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Expanded(
                            child: BiliSkeletonBone(
                              height: double.infinity,
                              borderRadius: 10,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const BiliSkeletonBone(height: 12),
                          const SizedBox(height: 6),
                          FractionallySizedBox(
                            widthFactor: 0.55,
                            child: const BiliSkeletonBone(height: 10),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileBannerPainter extends CustomPainter {
  const _ProfileBannerPainter(this.cs);

  final ColorScheme cs;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = cs.onPrimary.withValues(alpha: 0.055)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = -size.height; i < size.width; i += 28) {
      canvas.drawLine(
        Offset(i.toDouble(), 0),
        Offset(i + size.height, size.height),
        paint,
      );
    }
    canvas.drawCircle(
      Offset(size.width - 70, 24),
      62,
      Paint()..color = cs.onPrimary.withValues(alpha: 0.045),
    );
  }

  @override
  bool shouldRepaint(covariant _ProfileBannerPainter old) => old.cs != cs;
}
