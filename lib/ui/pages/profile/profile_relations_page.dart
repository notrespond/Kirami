import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/profile_relation.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/profile_provider.dart';
import '../../widgets/bili_filter_chip.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_segmented_control.dart';
import '../../widgets/bili_text_field.dart';
import '../../widgets/bili_vip_badge.dart';
import '../../widgets/content_state.dart';
import '../../widgets/favorite_folder_dialogs.dart';

const _sakura = Color(0xFFFB7299);

class ProfileRelationsPage extends ConsumerStatefulWidget {
  const ProfileRelationsPage({
    super.key,
    required this.ownerMid,
    this.initialTab = 'following',
    this.initialFollowing = 0,
    this.initialFans = 0,
  });

  final int ownerMid;
  final String initialTab;
  final int initialFollowing;
  final int initialFans;

  @override
  ConsumerState<ProfileRelationsPage> createState() =>
      _ProfileRelationsPageState();
}

class _ProfileRelationsPageState extends ConsumerState<ProfileRelationsPage> {
  final _items = <ProfileRelationUser>[];
  final _seen = <int>{};
  final _scroll = ScrollController();
  final _searchScroll = ScrollController();
  final _search = TextEditingController();

  late String _tab;
  late int _followingTotal;
  late int _fansTotal;
  int _page = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _changed = false;
  bool _limitReached = false;
  bool _busy = false;
  String? _error;
  String _keyword = '';
  String _orderType = '';
  int? _tagId;
  List<ProfileRelationTag> _tags = const [];
  bool _tagsLoading = false;
  CancelToken? _cancel;
  CancelToken? _tagsCancel;

  // Server search state is isolated from the regular paginated list so
  // clearing the query restores the already-loaded list and its scroll offset.
  final _searchItems = <ProfileRelationUser>[];
  final _searchSeen = <int>{};
  String _searchQuery = '';
  int _searchPage = 0;
  int _searchTotal = 0;
  bool _searchHasMore = false;
  bool _isSearching = false;
  bool _searchLoadingMore = false;
  String? _searchError;
  int _searchRequestId = 0;
  CancelToken? _searchCancel;
  Timer? _searchDebounce;
  double _regularScrollOffset = 0;

  static const int _pageSize = 30;
  static const Duration _searchDebounceDuration = Duration(milliseconds: 300);

  bool get _isFollowingTab => _tab == 'following';
  bool get _searchMode => _isFollowingTab && _searchQuery.trim().isNotEmpty;
  int get _total => _isFollowingTab ? _followingTotal : _fansTotal;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 'fans' ? 'fans' : 'following';
    _followingTotal = math.max(0, widget.initialFollowing);
    _fansTotal = math.max(0, widget.initialFans);
    _scroll.addListener(_onScroll);
    _searchScroll.addListener(_onSearchScroll);
    unawaited(_load(reset: true));
    if (_isFollowingTab) unawaited(_loadTags());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _cancel?.cancel();
    _tagsCancel?.cancel();
    _searchCancel?.cancel();
    _scroll.dispose();
    _searchScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients) _regularScrollOffset = _scroll.offset;
    if (_searchMode) return;
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter > 480) return;
    if (_loading || _loadingMore || !_hasMore) return;
    unawaited(_load());
  }

  void _rememberRegularScroll() {
    if (!_searchMode && _scroll.hasClients) {
      _regularScrollOffset = _scroll.offset;
    }
  }

  void _restoreRegularScroll() {
    final target = _regularScrollOffset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _searchMode || !_scroll.hasClients) return;
      final maxScroll = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(target.clamp(0.0, maxScroll));
    });
  }

  void _onSearchScroll() {
    if (!_searchMode || !_searchScroll.hasClients) return;
    if (_searchScroll.position.extentAfter > 480) return;
    _loadMoreSearch();
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      _cancel?.cancel();
      _cancel = CancelToken();
      setState(() {
        _items.clear();
        _seen.clear();
        _page = 0;
        _hasMore = true;
        _loading = true;
        _loadingMore = false;
        _limitReached = false;
        _error = null;
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }
    final cancel = _cancel!;
    try {
      final service = await ref.read(profileServiceProvider.future);
      final page = _isFollowingTab
          ? await service.followings(
              vmid: widget.ownerMid,
              page: _page + 1,
              pageSize: _pageSize,
              orderType: _orderType,
              tagId: _tagId,
              cancelToken: cancel,
            )
          : await service.fans(
              vmid: widget.ownerMid,
              page: _page + 1,
              pageSize: _pageSize,
              cancelToken: cancel,
            );
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _page += 1;
        for (final item in page.items) {
          if (_seen.add(item.mid)) _items.add(item);
        }
        if (_isFollowingTab) {
          if (page.total > 0) _followingTotal = page.total;
        } else if (page.total > 0) {
          _fansTotal = page.total;
        }
        var hasMore = page.hasMore;
        if (_isFollowingTab && _tagId != null) {
          final knownCount = _knownTagCount(_tagId!);
          if (knownCount != null) {
            hasMore = hasMore && _items.length < knownCount;
          }
          // `/x/relation/tag` has no usable total for every account: a short
          // page always marks the end of that group.
          if (page.items.length < _pageSize) hasMore = false;
        }
        if (!_isFollowingTab && hasMore && _page * _pageSize >= 1000) {
          hasMore = false;
          _limitReached = true;
        }
        _hasMore = hasMore;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        // Never leave a "load more" affordance after a failed page: tapping it
        // would only repeat the same failing request.
        _hasMore = false;
        if (_items.isNotEmpty && !_isFollowingTab) {
          _limitReached = true;
        }
        _error = error is FormatException
            ? error.message
            : favoriteErrorMessage(error);
      });
    }
  }

  int? _knownTagCount(int tagId) {
    for (final tag in _tags) {
      if (tag.tagId == tagId) return tag.count;
    }
    return null;
  }

  Future<void> _loadTags() async {
    if (_tagsLoading) return;
    setState(() => _tagsLoading = true);
    final token = _tagsCancel = CancelToken();
    try {
      final service = await ref.read(profileServiceProvider.future);
      final tags = await service.relationTags(cancelToken: token);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _tags = tags;
        _tagsLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      debugPrint('[profile] relation tags failed: $error');
      setState(() {
        _tags = const [];
        _tagsLoading = false;
      });
    }
  }

  void _switchTab(String tab) {
    if (_tab == tab) return;
    _cancelSearchWork();
    _search.clear();
    setState(() {
      _tab = tab;
      _items.clear();
      _seen.clear();
      _hasMore = true;
      _limitReached = false;
      _error = null;
      _tagId = null;
      _orderType = '';
      _resetSearchFields();
    });
    unawaited(_load(reset: true));
    if (_isFollowingTab && _tags.isEmpty && !_tagsLoading) {
      unawaited(_loadTags());
    }
  }

  void _selectTag(int? tagId) {
    if (_tagId == tagId) return;
    final searching = _searchMode;
    setState(() {
      _tagId = tagId;
      _orderType = '';
    });
    if (searching) {
      unawaited(_startSearch(_searchQuery));
    } else {
      unawaited(_load(reset: true));
    }
  }

  void _selectOrder(String orderType) {
    if (_orderType == orderType) return;
    final searching = _searchMode;
    setState(() => _orderType = orderType);
    if (searching) {
      unawaited(_startSearch(_searchQuery));
    } else {
      unawaited(_load(reset: true));
    }
  }

  void _cancelSearchWork() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    _searchRequestId++;
    _searchCancel?.cancel('search_cancelled');
    _searchCancel = null;
  }

  void _resetSearchFields() {
    _keyword = '';
    _searchQuery = '';
    _searchItems.clear();
    _searchSeen.clear();
    _searchPage = 0;
    _searchTotal = 0;
    _searchHasMore = false;
    _isSearching = false;
    _searchLoadingMore = false;
    _searchError = null;
  }

  void _clearSearch({bool clearText = true}) {
    final wasSearchMode = _searchMode;
    _cancelSearchWork();
    if (clearText && _search.text.isNotEmpty) _search.clear();
    if (!mounted) return;
    setState(() {
      _resetSearchFields();
      if (!clearText) _keyword = _search.text;
    });
    if (wasSearchMode) _restoreRegularScroll();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    final query = value.trim();
    if (query.isEmpty) {
      _clearSearch(clearText: value.isEmpty);
      return;
    }
    _rememberRegularScroll();
    _searchRequestId++;
    _searchCancel?.cancel('search_replaced');
    _searchCancel = null;
    setState(() {
      _keyword = value;
      _searchQuery = query;
      _searchItems.clear();
      _searchSeen.clear();
      _searchPage = 0;
      _searchTotal = 0;
      _searchHasMore = false;
      _searchError = null;
      _searchLoadingMore = false;
      _isSearching = true;
    });
    _searchDebounce = Timer(_searchDebounceDuration, () {
      _searchDebounce = null;
      if (!mounted) return;
      if (_searchQuery != query || _search.text.trim() != query) return;
      unawaited(_startSearch(query));
    });
  }

  void _onSearchSubmitted(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    final query = value.trim();
    if (query.isEmpty) {
      _clearSearch();
      return;
    }
    unawaited(_startSearch(query));
  }

  bool _isCurrentSearch(int requestId, CancelToken token, String query) =>
      mounted &&
      !token.isCancelled &&
      requestId == _searchRequestId &&
      _searchQuery == query &&
      _isFollowingTab;

  List<ProfileRelationUser> _localExactMatches(String query) {
    final lower = query.toLowerCase();
    return [
      for (final item in _items)
        if (_tagId == null || _matchesSelectedTag(item, _tagId!))
          if (item.mid.toString() == query ||
              item.sign.trim().toLowerCase() == lower)
            item,
    ];
  }

  bool _matchesSelectedTag(ProfileRelationUser user, int tagId) {
    if (tagId == -10) return user.special;
    if (tagId == 0) {
      final ids = user.tagIds;
      return user.tag.trim().isEmpty ||
          ids.isEmpty ||
          ids.every((id) => id == 0);
    }
    return user.hasTag(tagId);
  }

  Future<void> _startSearch(String query) async {
    if (!mounted || !_isFollowingTab) return;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _clearSearch();
      return;
    }
    _rememberRegularScroll();
    _searchDebounce?.cancel();
    _searchDebounce = null;
    final token = CancelToken();
    final requestId = ++_searchRequestId;
    _searchCancel?.cancel('search_replaced');
    _searchCancel = token;
    setState(() {
      _searchQuery = trimmed;
      _searchItems.clear();
      _searchSeen.clear();
      _searchPage = 0;
      _searchTotal = 0;
      _searchHasMore = false;
      _searchError = null;
      _searchLoadingMore = false;
      _isSearching = true;
    });
    if (_searchScroll.hasClients) _searchScroll.jumpTo(0);
    await _fetchSearchPages(
      requestId: requestId,
      token: token,
      query: trimmed,
      reset: true,
    );
  }

  void _loadMoreSearch() {
    if (!_searchMode ||
        _isSearching ||
        _searchLoadingMore ||
        !_searchHasMore) {
      return;
    }
    final token = _searchCancel ??= CancelToken();
    final query = _searchQuery;
    final requestId = _searchRequestId;
    setState(() => _searchLoadingMore = true);
    unawaited(
      _fetchSearchPages(
        requestId: requestId,
        token: token,
        query: query,
        reset: false,
      ),
    );
  }

  Future<void> _fetchSearchPages({
    required int requestId,
    required CancelToken token,
    required String query,
    required bool reset,
  }) async {
    try {
      final service = await ref.read(profileServiceProvider.future);
      if (!_isCurrentSearch(requestId, token, query)) return;
      var serverPage = reset ? 0 : _searchPage;
      var hasMore = reset ? true : _searchHasMore;
      var latestTotal = reset ? 0 : _searchTotal;
      var rawCount = 0;
      final collected = <ProfileRelationUser>[];
      final collectedIds = <int>{};
      while (true) {
        final nextPage = serverPage + 1;
        final page = await service.followingsSearch(
          vmid: widget.ownerMid,
          name: query,
          page: nextPage,
          pageSize: _pageSize,
          orderType: _orderType,
          cancelToken: token,
        );
        if (!_isCurrentSearch(requestId, token, query)) return;
        rawCount += page.items.length;
        serverPage = nextPage;
        if (page.total > 0) latestTotal = page.total;
        if (_tagId == null) {
          for (final item in page.items) {
            if (collectedIds.add(item.mid)) collected.add(item);
          }
          hasMore = page.hasMore;
          break;
        }
        for (final item in page.items) {
          if (!_matchesSelectedTag(item, _tagId!)) continue;
          if (collectedIds.add(item.mid)) collected.add(item);
        }
        hasMore = page.hasMore;
        if (page.items.isEmpty) hasMore = false;
        if (collected.length >= _pageSize || !hasMore || serverPage >= 200) {
          break;
        }
      }
      if (reset && rawCount == 0) {
        for (final item in _localExactMatches(query)) {
          if (collectedIds.add(item.mid)) collected.add(item);
        }
        hasMore = false;
      }
      if (!_isCurrentSearch(requestId, token, query)) return;
      setState(() {
        if (reset) {
          _searchItems.clear();
          _searchSeen.clear();
          _searchPage = 0;
        }
        for (final item in collected) {
          if (_searchSeen.add(item.mid)) _searchItems.add(item);
        }
        _searchPage = serverPage;
        _searchTotal = latestTotal > 0 ? latestTotal : _searchItems.length;
        _searchHasMore = hasMore;
        _isSearching = false;
        _searchLoadingMore = false;
        _searchError = null;
      });
    } catch (error) {
      if (!_isCurrentSearch(requestId, token, query)) return;
      setState(() {
        _isSearching = false;
        _searchLoadingMore = false;
        _searchHasMore = false;
        _searchError = error is FormatException
            ? error.message
            : favoriteErrorMessage(error);
      });
    }
  }

  bool _pop() {
    if (!mounted) return false;
    if (context.canPop()) {
      context.pop(_changed);
    } else {
      context.go('/profile?mid=${widget.ownerMid}');
    }
    return _changed;
  }

  Future<void> _modifyRelation(ProfileRelationUser user, int act) async {
    if (_busy) return;
    if (act != 1) {
      final isRemoveFan = act == 7;
      final confirmed = await showFavoriteConfirmDialog(
        context,
        title: isRemoveFan ? '移除粉丝' : '取消关注',
        message: isRemoveFan
            ? '确定将「${user.name}」移出粉丝列表吗？移除后对方可以再次关注你。'
            : '确定不再关注「${user.name}」吗？',
        confirmLabel: isRemoveFan ? '移除粉丝' : '取消关注',
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final service = await ref.read(profileServiceProvider.future);
      await service.modifyRelation(mid: user.mid, act: act);
      if (!mounted) return;
      setState(() {
        _changed = true;
        if (act == 1) {
          _replaceInBoth(user.copyWith(attribute: 6));
          _followingTotal += 1;
        } else if (act == 2) {
          if (_isFollowingTab) {
            _removeFromLists(user.mid);
            _followingTotal = math.max(0, _followingTotal - 1);
            if (_searchTotal > 0) {
              _searchTotal = math.max(0, _searchTotal - 1);
            }
          } else {
            _replaceInBoth(user.copyWith(attribute: 0));
            _followingTotal = math.max(0, _followingTotal - 1);
          }
        } else {
          _removeFromLists(user.mid);
          _fansTotal = math.max(0, _fansTotal - 1);
          if (user.isMutual) {
            _followingTotal = math.max(0, _followingTotal - 1);
          }
        }
      });
      PiliToast.show(
        context,
        act == 1
            ? '已关注 ${user.name}'
            : act == 7
            ? '已移除粉丝 ${user.name}'
            : '已取消关注 ${user.name}',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _replaceIn(List<ProfileRelationUser> list, ProfileRelationUser user) {
    for (var index = 0; index < list.length; index++) {
      if (list[index].mid == user.mid) {
        list[index] = user;
        return;
      }
    }
  }

  void _replaceInBoth(ProfileRelationUser user) {
    _replaceIn(_items, user);
    _replaceIn(_searchItems, user);
  }

  void _removeFromLists(int mid) {
    _items.removeWhere((item) => item.mid == mid);
    _searchItems.removeWhere((item) => item.mid == mid);
    _seen.remove(mid);
    _searchSeen.remove(mid);
  }

  void _applyUpdatedUser(ProfileRelationUser updated) {
    if (_tagId != null && !_matchesSelectedTag(updated, _tagId!)) {
      _removeFromLists(updated.mid);
      return;
    }
    _replaceInBoth(updated);
  }

  Future<void> _updateUserTags(
    ProfileRelationUser user, {
    required bool special,
    required Set<int> customTagIds,
  }) async {
    if (_busy) return;
    final sortedCustom = customTagIds.where((id) => id > 0).toList()..sort();
    final targetTagIds = <int>[if (special) -10, ...sortedCustom];
    final payload = targetTagIds.isEmpty ? const <int>[0] : targetTagIds;
    setState(() => _busy = true);
    try {
      final service = await ref.read(profileServiceProvider.future);
      await service.updateRelationTags(mid: user.mid, tagIds: payload);
      if (!mounted) return;
      final updated = user.copyWith(
        special: special,
        tag: <int>[if (special) -10, ...sortedCustom].join(','),
      );
      setState(() {
        _changed = true;
        _applyUpdatedUser(updated);
      });
      PiliToast.show(
        context,
        '已更新 ${user.name} 的分组',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        favoriteErrorMessage(error),
        icon: Icons.error_outline_rounded,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleSpecial(ProfileRelationUser user) {
    final custom = user.tagIds.where((id) => id > 0).toSet();
    unawaited(
      _updateUserTags(user, special: !user.special, customTagIds: custom),
    );
  }

  void _toggleGroup(ProfileRelationUser user, int tagId) {
    if (tagId <= 0) return;
    final custom = user.tagIds.where((id) => id > 0).toSet();
    if (!custom.add(tagId)) custom.remove(tagId);
    unawaited(
      _updateUserTags(user, special: user.special, customTagIds: custom),
    );
  }

  String _groupLabelFor(ProfileRelationUser user) {
    final labels = <String>[];
    if (user.special) labels.add('特别关注');
    for (final id in user.tagIds) {
      if (id <= 0) continue;
      var name = '$id';
      for (final tag in _tags) {
        if (tag.tagId == id) {
          name = tag.name;
          break;
        }
      }
      if (!labels.contains(name)) labels.add(name);
    }
    if (labels.isEmpty) return '默认分组';
    return labels.join(' / ');
  }

  void _openProfile(ProfileRelationUser user) {
    context.push(
      Uri(
        path: '/profile',
        queryParameters: {
          'mid': '${user.mid}',
          if (user.name.isNotEmpty) 'name': user.name,
          if (user.face.isNotEmpty) 'face': user.face,
        },
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (widget.ownerMid <= 0) {
      return const ContentState(
        icon: Icons.people_outline_rounded,
        title: '缺少用户信息',
        description: '请返回个人空间后重新进入关注或粉丝列表。',
      );
    }
    final account = ref.watch(accountProvider).asData?.value;
    final canManage = account?.mid == widget.ownerMid;
    final searchMode = _searchMode;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(1120.0, constraints.maxWidth);
        return Center(
          child: SizedBox(
            key: const Key('profile-relations-page'),
            width: width,
            height: constraints.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                  child: _buildHeader(cs, searchMode),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: child,
                    ),
                    child: KeyedSubtree(
                      key: ValueKey<String>(searchMode ? 'search' : 'regular'),
                      child: CustomScrollView(
                        key: searchMode
                            ? const Key('profile-relations-search-list')
                            : const Key('profile-relations-list'),
                        controller: searchMode ? _searchScroll : _scroll,
                        slivers: searchMode
                            ? _buildSearchSlivers(cs, canManage)
                            : _buildRegularSlivers(cs, canManage),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildRegularSlivers(ColorScheme cs, bool canManage) {
    return [
      if (_loading)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: PiliLoader.page()),
          ),
        )
      else if (_error != null && _items.isEmpty)
        SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.people_outline_rounded,
            title: _isFollowingTab ? '关注列表加载失败' : '粉丝列表加载失败',
            description: _error!,
            action: TextButton.icon(
              onPressed: () => _load(reset: true),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ),
        )
      else if (_items.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Center(child: Text(_isFollowingTab ? '暂无关注' : '暂无粉丝')),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          sliver: DecoratedSliver(
            key: const Key('profile-relations-group'),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            sliver: SliverList.builder(
              itemCount: _items.length,
              itemBuilder: (context, index) {
                final user = _items[index];
                return _RelationRow(
                  user: user,
                  tab: _tab,
                  busy: _busy,
                  canManage: canManage,
                  first: index == 0,
                  showDivider: index != _items.length - 1,
                  showGroup: false,
                  tags: _tags,
                  onOpen: () => _openProfile(user),
                  onFollow: () => _modifyRelation(user, 1),
                  onUnfollow: () => _modifyRelation(user, 2),
                  onRemoveFan: () => _modifyRelation(user, 7),
                  onToggleSpecial: () => _toggleSpecial(user),
                  onToggleTag: (tagId) => _toggleGroup(user, tagId),
                );
              },
            ),
          ),
        ),
      if (_limitReached)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Center(
              child: Text(
                '已达 B 站接口展示上限，仅展示前 ${_items.length} 位粉丝',
                style: TextStyle(
                  fontSize: 10.5,
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      if (!_loading && _error != null && _items.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Center(
              child: Text(
                _error!,
                style: TextStyle(fontSize: 11, color: cs.error),
              ),
            ),
          ),
        )
      else if (!_loading && _error == null && _hasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Center(
              child: TextButton.icon(
                onPressed: _loadingMore ? null : _load,
                icon: _loadingMore
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: PiliLoader.micro(),
                      )
                    : const Icon(Icons.expand_more_rounded, size: 18),
                label: Text(_loadingMore ? '加载中…' : '加载更多'),
              ),
            ),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 40)),
    ];
  }

  List<Widget> _buildSearchSlivers(ColorScheme cs, bool canManage) {
    return [
      if (_isSearching && _searchItems.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: PiliLoader.page()),
          ),
        )
      else if (_searchError != null && _searchItems.isEmpty)
        SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.search_off_rounded,
            title: '搜索失败',
            description: _searchError!,
            action: _RelationButton(
              key: const Key('profile-search-retry'),
              label: '重试',
              highlighted: true,
              onTap: () => unawaited(_startSearch(_searchQuery)),
            ),
          ),
        )
      else if (_searchItems.isEmpty)
        SliverToBoxAdapter(
          child: ContentState(
            icon: Icons.search_off_rounded,
            title: '未找到与「$_searchQuery」相关的关注 UP',
            description: '换个关键词试试，或清空搜索返回已加载的关注列表。',
            action: _RelationButton(
              key: const Key('profile-search-empty-clear'),
              label: '清空搜索',
              highlighted: true,
              onTap: _clearSearch,
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          sliver: DecoratedSliver(
            key: const Key('profile-relations-search-group'),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            sliver: SliverList.builder(
              itemCount: _searchItems.length,
              itemBuilder: (context, index) {
                final user = _searchItems[index];
                return _RelationRow(
                  user: user,
                  tab: _tab,
                  busy: _busy,
                  canManage: canManage,
                  first: index == 0,
                  showDivider: index != _searchItems.length - 1,
                  showGroup: true,
                  groupLabel: _groupLabelFor(user),
                  tags: _tags,
                  onOpen: () => _openProfile(user),
                  onFollow: () => _modifyRelation(user, 1),
                  onUnfollow: () => _modifyRelation(user, 2),
                  onRemoveFan: () => _modifyRelation(user, 7),
                  onToggleSpecial: () => _toggleSpecial(user),
                  onToggleTag: (tagId) => _toggleGroup(user, tagId),
                );
              },
            ),
          ),
        ),
      if (_searchError != null && _searchItems.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Center(
              child: Text(
                _searchError!,
                style: TextStyle(fontSize: 11, color: cs.error),
              ),
            ),
          ),
        )
      else if (!_isSearching && _searchHasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Center(
              child: _RelationButton(
                key: const Key('profile-search-load-more'),
                label: _searchLoadingMore ? '加载中…' : '加载更多',
                highlighted: false,
                onTap: _searchLoadingMore ? null : _loadMoreSearch,
              ),
            ),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 40)),
    ];
  }

  Widget _buildHeader(ColorScheme cs, bool searchMode) {
    final searchCount = _tagId == null && _searchTotal > 0
        ? _searchTotal
        : _searchItems.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '返回',
              onPressed: _pop,
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '关注与粉丝',
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            Text(
              searchMode
                  ? (_isSearching && _searchItems.isEmpty
                        ? '搜索中…'
                        : '找到 $searchCount 位')
                  : '共 $_total 位',
              key: const Key('profile-relations-count'),
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 11,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        BiliSegmentedControl<String>(
          values: const ['following', 'fans'],
          selected: _tab,
          scrollable: false,
          label: (value) => value == 'following' ? '我的关注' : '我的粉丝',
          onSelected: _switchTab,
        ),
        if (_isFollowingTab) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_tagId == null)
                BiliSegmentedControl<String>(
                  values: const ['', 'attention'],
                  selected: _orderType,
                  scrollable: false,
                  label: (value) => value == 'attention' ? '最常访问' : '按关注时间',
                  onSelected: _selectOrder,
                ),
              SizedBox(
                width: 240,
                child: BiliTextField(
                  controller: _search,
                  fieldKey: const Key('profile-relations-search-input'),
                  hintText: '搜索全部关注 UP',
                  height: 32,
                  prefix: Icon(
                    Icons.search_rounded,
                    size: 15,
                    color: cs.onSurfaceVariant,
                  ),
                  suffix: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isSearching || _searchLoadingMore) ...[
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: PiliLoader.micro(),
                        ),
                        if (_keyword.isNotEmpty) const SizedBox(width: 6),
                      ],
                      if (_keyword.isNotEmpty)
                        Tooltip(
                          message: '清空搜索',
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              key: const Key('profile-search-clear'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _clearSearch,
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 14,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  onChanged: _onSearchChanged,
                  onSubmitted: _onSearchSubmitted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                BiliFilterChip(
                  label: '全部',
                  selected: _tagId == null,
                  onTap: () => _selectTag(null),
                ),
                for (final tag in _tags) ...[
                  const SizedBox(width: 6),
                  BiliFilterChip(
                    label: '${tag.name} ${tag.count}',
                    selected: _tagId == tag.tagId,
                    onTap: () => _selectTag(tag.tagId),
                  ),
                ],
                if (_tagsLoading) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: PiliLoader.micro(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _RelationRow extends StatefulWidget {
  const _RelationRow({
    required this.user,
    required this.tab,
    required this.busy,
    required this.canManage,
    required this.first,
    required this.showDivider,
    required this.showGroup,
    required this.onOpen,
    required this.onFollow,
    required this.onUnfollow,
    required this.onRemoveFan,
    this.groupLabel,
    this.tags = const [],
    this.onToggleSpecial,
    this.onToggleTag,
  });

  final ProfileRelationUser user;
  final String tab;
  final bool busy;
  final bool canManage;
  final bool first;
  final bool showDivider;
  final bool showGroup;
  final String? groupLabel;
  final List<ProfileRelationTag> tags;
  final VoidCallback onOpen;
  final VoidCallback onFollow;
  final VoidCallback onUnfollow;
  final VoidCallback onRemoveFan;
  final VoidCallback? onToggleSpecial;
  final ValueChanged<int>? onToggleTag;

  @override
  State<_RelationRow> createState() => _RelationRowState();
}

class _RelationRowState extends State<_RelationRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final user = widget.user;
    final isFans = widget.tab == 'fans';
    final primaryLabel = isFans
        ? (user.isMutual ? '互相关注' : '回关')
        : (user.isMutual
              ? '互相关注'
              : user.isFollowing
              ? '已关注'
              : '关注');
    final primaryAction = isFans
        ? (user.isMutual ? null : widget.onFollow)
        : (user.isFollowing ? widget.onUnfollow : widget.onFollow);
    final highlight = isFans && !user.isMutual;
    final menuItems = <PiliPopoverMenuItem<String>>[
      if (!isFans && user.isFollowing) ...[
        PiliPopoverMenuItem(
          value: 'special',
          key: ValueKey('relation-menu-${user.mid}-special'),
          label: user.special ? '取消特别关注' : '设为特别关注',
          icon: user.special ? Icons.star_rounded : Icons.star_border_rounded,
          selected: user.special,
        ),
        for (final tag in widget.tags)
          if (tag.tagId > 0)
            PiliPopoverMenuItem(
              value: 'tag:${tag.tagId}',
              key: ValueKey('relation-menu-${user.mid}-tag-${tag.tagId}'),
              label: tag.name,
              icon: Icons.folder_outlined,
              selected: user.hasTag(tag.tagId),
            ),
      ],
      if (user.isFollowing && !(isFans && !user.isMutual))
        PiliPopoverMenuItem(
          value: 'unfollow',
          key: ValueKey('relation-menu-${user.mid}-unfollow'),
          label: '取消关注',
          icon: Icons.person_remove_outlined,
        ),
      if (isFans)
        PiliPopoverMenuItem(
          value: 'remove',
          key: ValueKey('relation-menu-${user.mid}-remove'),
          label: '移除粉丝',
          icon: Icons.person_off_outlined,
          dividerAfter: false,
        ),
    ];
    final radius = BorderRadius.vertical(
      top: Radius.circular(widget.first ? 16 : 0),
      bottom: Radius.circular(widget.showDivider ? 0 : 16),
    );
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: _hover
                ? cs.onSurface.withValues(alpha: isDark ? 0.05 : 0.04)
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onOpen,
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: BiliNetworkImage(
                          url: user.face,
                          memCacheWidth: 120,
                          preset: BiliImagePreset.avatar,
                          borderRadius: BorderRadius.circular(22),
                          fallbackText: user.name,
                          fallback: CircleAvatar(
                            backgroundColor: cs.surfaceContainerHigh,
                            child: Text(
                              user.name.isEmpty
                                  ? '?'
                                  : user.name.characters.first,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onOpen,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    user.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: cs.onSurface,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (user.isVerified) ...[
                                  const SizedBox(width: 4),
                                  Tooltip(
                                    message: user.officialDesc.isEmpty
                                        ? '认证用户'
                                        : user.officialDesc,
                                    child: Icon(
                                      Icons.verified_rounded,
                                      size: 13,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                                if (user.isVip) ...[
                                  const SizedBox(width: 4),
                                  const BiliVipBadge(),
                                ],
                                if (user.special) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.star_rounded,
                                    size: 13,
                                    color: _sakura.withValues(alpha: 0.9),
                                  ),
                                ],
                                if (widget.showGroup &&
                                    (widget.groupLabel ?? '').isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 110,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: cs.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        widget.groupLabel!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          height: 1.2,
                                          fontWeight: FontWeight.w500,
                                          color: cs.onSurfaceVariant,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              user.sign.isEmpty ? '这个人很神秘，什么都没有写。' : user.sign,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (widget.canManage && primaryLabel.isNotEmpty)
                      _RelationButton(
                        key: ValueKey('relation-action-${user.mid}'),
                        label: primaryLabel,
                        highlighted: highlight,
                        onTap: widget.busy ? null : primaryAction,
                      ),
                    if (widget.canManage && menuItems.isNotEmpty)
                      PiliPopoverMenu<String>(
                        key: ValueKey('relation-menu-${user.mid}'),
                        tooltip: '更多关系操作',
                        width: 160,
                        items: menuItems,
                        onSelected: (value) {
                          if (value == 'remove') {
                            widget.onRemoveFan();
                          } else if (value == 'special') {
                            widget.onToggleSpecial?.call();
                          } else if (value.startsWith('tag:')) {
                            final tagId = int.tryParse(value.substring(4));
                            if (tagId != null) widget.onToggleTag?.call(tagId);
                          } else {
                            widget.onUnfollow();
                          }
                        },
                        trigger: Container(
                          width: 28,
                          height: 28,
                          margin: const EdgeInsets.only(left: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.showDivider)
                Padding(
                  padding: const EdgeInsets.only(left: 72),
                  child: Container(height: 1, color: dividerColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RelationButton extends StatelessWidget {
  const _RelationButton({
    super.key,
    required this.label,
    required this.highlighted,
    required this.onTap,
  });

  final String label;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: highlighted
                ? cs.primary.withValues(alpha: 0.14)
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: highlighted ? cs.primary : cs.onSurfaceVariant,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
