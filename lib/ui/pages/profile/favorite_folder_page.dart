import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/player_route_preview.dart';
import '../../../models/profile_info.dart';
import '../../../models/video_summary.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/profile_provider.dart';
import '../../widgets/bili_video_card.dart';
import '../../widgets/bili_video_sliver_grid.dart';
import '../../widgets/content_state.dart';
import '../../widgets/favorite_folder_dialogs.dart';

class FavoriteFolderPage extends ConsumerStatefulWidget {
  const FavoriteFolderPage({
    super.key,
    required this.mediaId,
    this.title = '',
    this.ownerMid = 0,
    this.initialFolder,
  });

  final int mediaId;
  final String title;
  final int ownerMid;
  final ProfileFavoriteFolder? initialFolder;

  @override
  ConsumerState<FavoriteFolderPage> createState() => _FavoriteFolderPageState();
}

class _FavoriteFolderPageState extends ConsumerState<FavoriteFolderPage> {
  static final _compactButtonStyle = TextButton.styleFrom(
    visualDensity: VisualDensity.compact,
    minimumSize: const Size(0, 28),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
  );

  final _items = <VideoSummary>[];
  final _invalidAids = <int>{};
  final _selectedAids = <int>{};
  final _scroll = ScrollController();

  int _page = 0;
  int _generation = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _manageMode = false;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  late String _title;
  late int _attr;
  late int _ownerMid;
  late bool _attrKnown;
  int _totalCount = 0;

  bool get _isPrivate => _attr & 1 == 1;
  bool get _isDefault => _attr & 2 == 0;

  @override
  void initState() {
    super.initState();
    _title = widget.title;
    _attr = widget.initialFolder?.attr ?? 2;
    _attrKnown = widget.initialFolder != null;
    _ownerMid = widget.initialFolder?.mid ?? 0;
    if (_ownerMid <= 0) _ownerMid = widget.ownerMid;
    _totalCount = widget.initialFolder?.count ?? 0;
    _scroll.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter > 480) return;
    if (_loading || _loadingMore || !_hasMore) return;
    unawaited(_load());
  }

  Future<void> _load({bool reset = false}) async {
    if (reset) {
      _generation++;
      setState(() {
        _items.clear();
        _invalidAids.clear();
        _selectedAids.clear();
        _page = 0;
        _hasMore = true;
        _loading = true;
        _loadingMore = false;
        _error = null;
      });
    } else {
      if (_loading || _loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }
    final generation = _generation;
    try {
      final service = await ref.read(profileServiceProvider.future);
      final page = await service.favoriteResources(
        widget.mediaId,
        page: _page + 1,
      );
      if (!mounted || generation != _generation) return;
      final seen = _items.map((item) => item.bvid).toSet();
      setState(() {
        _page += 1;
        _items.addAll(page.items.where((item) => seen.add(item.bvid)));
        for (final entry in page.invalidItems) {
          if (entry.aid > 0) _invalidAids.add(entry.aid);
        }
        if (page.hasInfo) {
          if (page.title.isNotEmpty) _title = page.title;
          _attr = page.attr;
          _attrKnown = true;
          _totalCount = page.totalCount;
          if (page.ownerMid > 0) _ownerMid = page.ownerMid;
        }
        _hasMore = page.hasMore;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = favoriteErrorMessage(error);
      });
    }
  }

  String get _statText {
    if (_loading && _items.isEmpty) return '';
    if (_totalCount <= 0) {
      return _items.isEmpty ? '' : '已加载 ${_items.length} 个内容';
    }
    if (_hasMore) {
      return '已加载 ${_items.length} / 共 $_totalCount 个内容';
    }
    final invalid = math.max(0, _totalCount - _items.length);
    if (invalid > 0) return '共 $_totalCount 个内容，含 $invalid 个已失效';
    return '共 $_totalCount 个内容';
  }

  bool get _canClean =>
      !_loading &&
      !_hasMore &&
      (_totalCount > _items.length || _invalidAids.isNotEmpty);

  void _pop() {
    if (context.canPop()) {
      context.pop(_changed);
    } else {
      context.go('/');
    }
  }

  void _enterManageMode() {
    setState(() {
      _manageMode = true;
      _selectedAids.clear();
    });
  }

  void _exitManageMode() {
    setState(() {
      _manageMode = false;
      _selectedAids.clear();
    });
  }

  void _toggleSelection(VideoSummary item) {
    if (item.aid <= 0) {
      _toast('该视频缺少 aid，无法选择');
      return;
    }
    setState(() {
      if (!_selectedAids.add(item.aid)) _selectedAids.remove(item.aid);
    });
  }

  void _toggleSelectAll() {
    final selectable = _items.where((item) => item.aid > 0);
    setState(() {
      if (_selectedAids.length == selectable.length) {
        _selectedAids.clear();
      } else {
        _selectedAids
          ..clear()
          ..addAll(selectable.map((item) => item.aid));
      }
    });
  }

  Future<void> _removeSelected() async {
    final videos = _items
        .where((item) => _selectedAids.contains(item.aid))
        .toList();
    if (videos.isEmpty) return;
    await _removeVideos(videos);
  }

  Future<void> _removeVideos(List<VideoSummary> videos) async {
    final aids = videos
        .map((item) => item.aid)
        .where((aid) => aid > 0)
        .toSet()
        .toList();
    if (aids.isEmpty || _busy) return;
    final confirmed = await showFavoriteConfirmDialog(
      context,
      title: '移出收藏夹',
      message: '确定从「$_title」移出 ${aids.length} 个视频吗？视频本身不会被删除。',
      confirmLabel: '移出',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.removeFromFolder(mediaId: widget.mediaId, aids: aids);
      if (!mounted) return;
      setState(() {
        _items.removeWhere((item) => aids.contains(item.aid));
        _totalCount = math.max(0, _totalCount - aids.length);
        _selectedAids.removeAll(aids);
        _manageMode = false;
        _changed = true;
        // Page offsets shift after a removal. Re-reading the current page on
        // the next load fills the boundary without refetching every page.
        if (_hasMore) _page = math.max(0, _page - 1);
      });
      PiliToast.show(
        context,
        '已移出 ${aids.length} 个视频',
        icon: Icons.check_circle_outline_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      _toast(favoriteErrorMessage(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cleanInvalid() async {
    if (_busy) return;
    final confirmed = await showFavoriteConfirmDialog(
      context,
      title: '清理失效内容',
      message: '将清理「$_title」中所有已失效或不可见的内容，此操作不可撤销。',
      confirmLabel: '清理',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.cleanInvalid(widget.mediaId);
      if (!mounted) return;
      _changed = true;
      PiliToast.show(
        context,
        '已清理失效内容',
        icon: Icons.check_circle_outline_rounded,
      );
      await _load(reset: true);
    } catch (error) {
      if (!mounted) return;
      _toast(favoriteErrorMessage(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleFolderAction(String value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      switch (value) {
        case 'privacy':
          final detail = await service.folderInfo(widget.mediaId);
          if (detail == null) {
            throw const FormatException('未能读取收藏夹信息');
          }
          final nextPrivate = !detail.isPrivate;
          await service.editFolder(
            mediaId: widget.mediaId,
            title: detail.title.isEmpty ? _title : detail.title,
            intro: detail.intro,
            isPrivate: nextPrivate,
          );
          if (!mounted) return;
          setState(() {
            if (detail.title.isNotEmpty) _title = detail.title;
            _attr = (_attr & ~1) | (nextPrivate ? 1 : 0);
            _changed = true;
          });
          _toast(nextPrivate ? '已设为私密' : '已设为公开');
          break;
        case 'edit':
          final detail = await service.folderInfo(widget.mediaId);
          if (detail == null) {
            throw const FormatException('未能读取收藏夹信息');
          }
          if (!mounted) return;
          FavoriteFolderDraft? submitted;
          final saved = await showFavoriteFolderEditor(
            context,
            initialTitle: detail.title.isEmpty ? _title : detail.title,
            initialIntro: detail.intro,
            initialPrivate: detail.isPrivate,
            onSubmit: (draft) async {
              submitted = draft;
              await service.editFolder(
                mediaId: widget.mediaId,
                title: draft.title,
                intro: draft.intro,
                isPrivate: draft.isPrivate,
              );
            },
          );
          if (!saved || submitted == null || !mounted) return;
          final draft = submitted!;
          setState(() {
            _title = draft.title;
            _attr = (_attr & ~1) | (draft.isPrivate ? 1 : 0);
            _changed = true;
          });
          _toast('收藏夹已更新');
          break;
        case 'delete':
          if (_isDefault) return;
          if (!mounted) return;
          final confirmed = await showFavoriteConfirmDialog(
            context,
            title: '删除收藏夹',
            message: '确定删除「$_title」吗？删除后不可恢复，收藏夹内的视频不会从 B 站删除。',
            confirmLabel: '删除',
          );
          if (!confirmed || !mounted) return;
          await service.deleteFolder(widget.mediaId);
          if (!mounted) return;
          _changed = true;
          PiliToast.show(
            context,
            '收藏夹已删除',
            icon: Icons.check_circle_outline_rounded,
          );
          _pop();
          break;
      }
    } catch (error) {
      if (!mounted) return;
      _toast(favoriteErrorMessage(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showItemMenu(VideoSummary item, Offset position) async {
    final action = await showPiliContextMenu<String>(
      context: context,
      globalPosition: position,
      items: const [
        PiliPopoverMenuItem(
          value: 'remove',
          label: '移出收藏夹',
          icon: Icons.playlist_remove_rounded,
        ),
      ],
    );
    if (action == 'remove' && mounted) {
      await _removeVideos([item]);
    }
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    PiliToast.show(
      context,
      message,
      icon: error ? Icons.error_outline_rounded : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final account = ref.watch(accountProvider).asData?.value;
    final canManage =
        account != null &&
        _attrKnown &&
        _ownerMid > 0 &&
        account.mid == _ownerMid;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(1120.0, constraints.maxWidth);
        return Center(
          child: SizedBox(
            width: width,
            height: constraints.maxHeight,
            child: CustomScrollView(
              key: const Key('favorite-folder-page'),
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  sliver: SliverToBoxAdapter(
                    child: _buildHeader(cs, canManage),
                  ),
                ),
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
                      icon: Icons.folder_off_outlined,
                      title: '收藏夹加载失败',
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
                      padding: const EdgeInsets.all(48),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(
                              canManage && _canClean
                                  ? Icons.cleaning_services_outlined
                                  : Icons.folder_open_rounded,
                              size: 34,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              canManage && _canClean
                                  ? '收藏夹内只有失效内容'
                                  : '空收藏夹',
                            ),
                            if (canManage && _canClean) ...[
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _busy ? null : _cleanInvalid,
                                icon: const Icon(
                                  Icons.cleaning_services_outlined,
                                  size: 16,
                                ),
                                label: const Text('清理失效内容'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  BiliVideoSliverGrid(
                    itemCount: _items.length,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    crossAxisSpacing: 18,
                    mainAxisSpacing: 22,
                    itemBuilder: (context, index) => _buildVideoCard(
                      _items[index],
                      cs,
                      canManage,
                    ),
                  ),
                if (!_loading && _error != null && _items.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          _error!,
                          style: TextStyle(fontSize: 11, color: cs.error),
                        ),
                      ),
                    ),
                  )
                else if (!_loading && _hasMore)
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
                const SliverToBoxAdapter(child: SizedBox(height: 48)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(ColorScheme cs, bool canManage) {
    final stat = _statText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconButton(
          tooltip: '返回',
          onPressed: _pop,
          icon: const Icon(Icons.arrow_back_rounded, size: 20),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _title.isEmpty ? '收藏夹' : _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              if (stat.isNotEmpty)
                Text(
                  stat,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(child: _buildActions(cs, canManage)),
      ],
    );
  }

  Widget _buildActions(ColorScheme cs, bool canManage) {
    if (_manageMode) {
      final selectable = _items.where((item) => item.aid > 0).length;
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '已选 ${_selectedAids.length}',
            style: TextStyle(
              fontSize: 11,
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          TextButton(
            key: const Key('favorite-select-all'),
            onPressed: _busy || selectable == 0 ? null : _toggleSelectAll,
            style: _compactButtonStyle,
            child: Text(
              _selectedAids.length == selectable && selectable > 0
                  ? '取消全选'
                  : '全选',
            ),
          ),
          FilledButton.icon(
            key: const Key('favorite-remove-selected'),
            onPressed: _busy || _selectedAids.isEmpty ? null : _removeSelected,
            icon: const Icon(Icons.playlist_remove_rounded, size: 16),
            label: const Text('移出收藏夹'),
          ),
          TextButton(
            key: const Key('favorite-batch-cancel'),
            onPressed: _busy ? null : _exitManageMode,
            style: _compactButtonStyle,
            child: const Text('取消'),
          ),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (canManage && _canClean)
          TextButton.icon(
            key: const Key('favorite-clean-invalid'),
            onPressed: _busy ? null : _cleanInvalid,
            style: _compactButtonStyle,
            icon: const Icon(Icons.cleaning_services_outlined, size: 15),
            label: const Text('清理失效'),
          ),
        if (canManage && _items.isNotEmpty)
          TextButton.icon(
            key: const Key('favorite-batch-manage'),
            onPressed: _busy ? null : _enterManageMode,
            style: _compactButtonStyle,
            icon: const Icon(Icons.checklist_rounded, size: 15),
            label: const Text('批量管理'),
          ),
        if (canManage)
          PiliPopoverMenu<String>(
            key: const Key('favorite-folder-detail-menu'),
            tooltip: '收藏夹管理',
            width: 176,
            items: [
              PiliPopoverMenuItem(
                value: 'privacy',
                key: const Key('favorite-folder-detail-privacy'),
                label: _isPrivate ? '设为公开' : '设为私密',
                icon: _isPrivate
                    ? Icons.lock_open_rounded
                    : Icons.lock_outline_rounded,
              ),
              PiliPopoverMenuItem(
                value: 'edit',
                key: const Key('favorite-folder-detail-edit'),
                label: '编辑收藏夹',
                icon: Icons.edit_outlined,
              ),
              if (!_isDefault)
                PiliPopoverMenuItem(
                  value: 'delete',
                  key: const Key('favorite-folder-detail-delete'),
                  label: '删除收藏夹',
                  icon: Icons.delete_outline_rounded,
                ),
            ],
            onSelected: _handleFolderAction,
            trigger: Container(
              width: 30,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Icon(
                Icons.more_horiz_rounded,
                size: 17,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildVideoCard(
    VideoSummary item,
    ColorScheme cs,
    bool canManage,
  ) {
    final selected = _selectedAids.contains(item.aid);
    final card = BiliVideoCard(
      key: Key('favorite-video-${item.bvid}'),
      video: BiliVideoItemData(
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
        badge: '',
        category: '',
        coverUrl: item.coverUrl,
        avatarUrl: item.ownerAvatarUrl,
      ),
      onTap: _manageMode
          ? () => _toggleSelection(item)
          : () => context.go(
              '/player?bvid=${item.bvid}',
              extra: PlayerRoutePreview.fromSummary(item),
            ),
    );
    if (!_manageMode) {
      if (!canManage) return card;
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (details) =>
            _showItemMenu(item, details.globalPosition),
        child: card,
      );
    }
    return Stack(
      children: [
        IgnorePointer(child: card),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleSelection(item),
          ),
        ),
        Positioned(
          left: 8,
          top: 8,
          child: IgnorePointer(
            child: _SelectionMark(selected: selected),
          ),
        ),
        if (selected)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.primary, width: 1.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? cs.primary : Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: selected
              ? cs.primary
              : Colors.white.withValues(alpha: 0.28),
        ),
      ),
      child: selected
          ? Icon(Icons.check_rounded, size: 14, color: cs.onPrimary)
          : null,
    );
  }
}
