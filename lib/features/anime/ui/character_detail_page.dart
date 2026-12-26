import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/bangumi_image_helper.dart';
import '../../../core/storage/image_cache.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../ui/widgets/bangumi_cover_image.dart';
import '../../../ui/widgets/bili_network_image.dart';
import '../../../ui/widgets/skeleton/bili_matte_skeleton.dart';
import '../models/anime_subject_detail.dart';
import '../models/bangumi_character_detail.dart';
import '../state/anime_providers.dart';

/// Character detail page opened from `AnimeDetailPage`'s character cards.
///
/// Immediately renders the passed [AnimeCharacter] summary on frame 1 so the
/// user never waits on a blank screen, then hydrates rich Bangumi attributes,
/// CV cards, and related subjects asynchronously.
class CharacterDetailPage extends ConsumerStatefulWidget {
  const CharacterDetailPage({super.key, required this.request});

  final CharacterDetailRequest request;

  @override
  ConsumerState<CharacterDetailPage> createState() =>
      _CharacterDetailPageState();
}

class _CharacterDetailPageState extends ConsumerState<CharacterDetailPage> {
  final _scroll = ScrollController();
  bool _summaryExpanded = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  BangumiCharacterDetail _seedDetail(String imageBaseUrl) {
    final c = widget.request.character;
    final rawAvatar = c.avatarUrl?.trim() ?? '';
    final rewritten = rawAvatar.isEmpty
        ? null
        : BangumiImageHelper.formatAssetUrl(
            rawAvatar,
            imageBaseUrl: imageBaseUrl,
          );
    final cv = c.cvName?.trim() ?? '';
    return BangumiCharacterDetail(
      id: c.id ?? 0,
      name: c.name,
      role: c.role,
      portraitUrl: rewritten,
      avatarUrl: rewritten,
      actors: [
        if (cv.isNotEmpty)
          for (final part in cv.split(RegExp(r'[/、,，]+')))
            if (part.trim().isNotEmpty)
              BangumiCharacterPerson(id: 0, name: part.trim()),
      ],
      enriched: false,
    );
  }

  Future<void> _showPortraitLightbox(String url, String title) async {
    if (url.trim().isEmpty) return;
    await showDialog<void>(
      context: context,
      barrierColor: const Color(0xD9000000),
      builder: (ctx) => _CharacterPortraitDialog(url: url, title: title),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final imageBaseUrl = ref.watch(
      appSettingsProvider.select((s) => s.animeBangumiImageBaseUrl),
    );
    final async = ref.watch(animeCharacterDetailProvider(widget.request));
    final seed = _seedDetail(imageBaseUrl);
    final detail = async.asData?.value ?? seed;
    final loading = async.isLoading && !async.hasValue;
    final portraitUrl = (detail.portraitUrl ?? detail.avatarUrl ?? '').trim();

    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 24, 10),
              child: Row(
                children: [
                  _M3eBackChip(
                    key: const Key('character-detail-back'),
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          detail.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        if (widget.request.subjectTitle?.isNotEmpty == true)
                          Text(
                            widget.request.subjectTitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (async.hasError)
                    TextButton.icon(
                      onPressed: () => ref.invalidate(
                        animeCharacterDetailProvider(widget.request),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('重试档案'),
                    ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 36),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 740;
                          final portrait = _PortraitCard(
                            url: portraitUrl,
                            name: detail.displayName,
                            maxWidth: wide ? 280 : constraints.maxWidth,
                            onTap: portraitUrl.isNotEmpty
                                ? () => _showPortraitLightbox(
                                    portraitUrl,
                                    detail.displayName,
                                  )
                                : null,
                          );
                          final info = _buildInfoPanel(
                            cs,
                            detail: detail,
                            loading: loading,
                            loadError: async.hasError ? '${async.error}' : null,
                          );
                          if (wide) {
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(width: 280, child: portrait),
                                const SizedBox(width: 24),
                                Expanded(child: info),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Center(
                                child: SizedBox(width: 240, child: portrait),
                              ),
                              const SizedBox(height: 18),
                              info,
                            ],
                          );
                        },
                      ),
                      if (detail.actors.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        _sectionTitle(cs, '配音演员 (CV)'),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final actor in detail.actors)
                              _PersonChipCard(person: actor),
                          ],
                        ),
                      ],
                      if (detail.appearances.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        _sectionTitle(
                          cs,
                          '关联出演作品',
                          trailing: '${detail.appearances.length} 部',
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 12,
                          runSpacing: 14,
                          children: [
                            for (final appearance in detail.appearances)
                              _SubjectAppearanceCard(
                                appearance: appearance,
                                onTap: appearance.playable
                                    ? () => context.push(
                                        '/anime/detail',
                                        extra: AnimeDetailRequest(
                                          item: appearance.item,
                                        ),
                                      )
                                    : null,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoPanel(
    ColorScheme cs, {
    required BangumiCharacterDetail detail,
    required bool loading,
    String? loadError,
  }) {
    final hasOriginal =
        detail.localizedName != null &&
        detail.localizedName!.isNotEmpty &&
        detail.localizedName != detail.name;
    final summary = detail.summary.trim();
    final longSummary = summary.length > 180 || summary.split('\n').length > 4;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                detail.displayName,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: cs.onSurface,
                ),
              ),
              if (detail.role?.isNotEmpty == true)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    detail.role!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                ),
            ],
          ),
          if (hasOriginal) ...[
            const SizedBox(height: 4),
            Text(
              detail.name,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ],
          if (detail.aliases.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '别名：${detail.aliases.join(' / ')}',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
          if (detail.attributes.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final attr in detail.attributes)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: cs.onSurface,
                        ),
                        children: [
                          TextSpan(
                            text: '${attr.label}  ',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          TextSpan(
                            text: attr.value,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (loading) ...[
            const SizedBox(height: 16),
            const BiliSkeletonScope(
              child: BiliMatteSkeletonLines(lines: 3, lineHeight: 11, spacing: 8),
            ),
          ],
          if (loadError != null && !detail.enriched) ...[
            const SizedBox(height: 12),
            Text(
              '详细档案加载失败（$loadError），当前显示基础信息。',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ],
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              summary,
              maxLines: !longSummary || _summaryExpanded ? null : 5,
              overflow: !longSummary || _summaryExpanded
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 1.65,
                color: cs.onSurface,
              ),
            ),
            if (longSummary) ...[
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () =>
                    setState(() => _summaryExpanded = !_summaryExpanded),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Text(
                    _summaryExpanded ? '收起简介' : '展开全部简介',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: cs.primary,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(ColorScheme cs, String title, {String? trailing}) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(
            trailing,
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _PortraitCard extends StatefulWidget {
  const _PortraitCard({
    required this.url,
    required this.name,
    required this.maxWidth,
    this.onTap,
  });

  final String url;
  final String name;
  final double maxWidth;
  final VoidCallback? onTap;

  @override
  State<_PortraitCard> createState() => _PortraitCardState();
}

class _PortraitCardState extends State<_PortraitCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = _hover && widget.onTap != null ? 14.0 : 18.0;
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(radius),
          ),
          clipBehavior: Clip.antiAlias,
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: Stack(
              fit: StackFit.expand,
              children: [
                BiliNetworkImage(
                  url: widget.url,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  preset: BiliImagePreset.original,
                  cacheManager: biliImageCacheManager,
                  decodeWidth: 640,
                  fallbackText: widget.name,
                ),
                if (widget.onTap != null)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: AnimatedOpacity(
                      opacity: _hover ? 1 : 0.72,
                      duration: const Duration(milliseconds: 150),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.zoom_out_map_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                            SizedBox(width: 4),
                            Text(
                              '查看大图',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _CharacterPortraitDialog extends StatelessWidget {
  const _CharacterPortraitDialog({required this.url, required this.title});

  final String url;
  final String title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          backgroundColor: cs.surfaceContainerLow,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.all(28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780, maxHeight: 780),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭大图',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: InteractiveViewer(
                        minScale: 0.8,
                        maxScale: 3.5,
                        child: BiliNetworkImage(
                          url: url,
                          fit: BoxFit.contain,
                          preset: BiliImagePreset.original,
                          cacheManager: biliImageCacheManager,
                          decodeWidth: 1080,
                          fallbackText: title,
                        ),
                      ),
                    ),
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

class _PersonChipCard extends StatelessWidget {
  const _PersonChipCard({required this.person});

  final BangumiCharacterPerson person;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 168, maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 34,
            height: 34,
            child: BiliNetworkImage(
              url: person.avatarUrl ?? '',
              fit: BoxFit.cover,
              memCacheWidth: 96,
              borderRadius: BorderRadius.circular(17),
              cacheManager: biliImageCacheManager,
              fallbackText: person.name,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
                if (person.subjectTitle?.isNotEmpty == true)
                  Text(
                    person.subjectTitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SubjectAppearanceCard extends StatefulWidget {
  const _SubjectAppearanceCard({required this.appearance, this.onTap});

  final BangumiCharacterSubject appearance;
  final VoidCallback? onTap;

  @override
  State<_SubjectAppearanceCard> createState() => _SubjectAppearanceCardState();
}

class _SubjectAppearanceCardState extends State<_SubjectAppearanceCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final playable = widget.appearance.playable && widget.onTap != null;
    final radius = _hover && playable ? 12.0 : 10.0;
    return MouseRegion(
      cursor: playable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: 132,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: 132,
                height: 176,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(radius),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: _hover && playable ? 1.03 : 1.0,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: BangumiCoverImage(
                        url: widget.appearance.item.coverUrl,
                        width: 400,
                        fit: BoxFit.cover,
                      ),
                    ),
                    if (widget.appearance.staffRole.isNotEmpty)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x9E000000),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            widget.appearance.staffRole,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.appearance.item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: playable ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _M3eBackChip extends StatefulWidget {
  const _M3eBackChip({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_M3eBackChip> createState() => _M3eBackChipState();
}

class _M3eBackChipState extends State<_M3eBackChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover ? cs.surfaceContainerHighest : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(_hover ? 12 : 17),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_back_rounded, size: 16, color: cs.onSurface),
              const SizedBox(width: 6),
              Text(
                '返回',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
