import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/pages/bangumi/bangumi_webview_page.dart';
import '../../ui/pages/dynamic/dynamic_page.dart';
import '../../ui/pages/history/history_page.dart';
import '../../ui/pages/home/home_page.dart';
import '../../ui/pages/live/live_page.dart';
import '../../ui/pages/live/live_player_page.dart';
import '../../models/global_search.dart';
import '../../models/live_room.dart';
import '../../models/message_models.dart';
import '../../models/player_route_preview.dart';
import '../../models/profile_info.dart';
import '../../ui/pages/messages/messages_page.dart';
import '../../ui/pages/player/player_page.dart';
import '../../ui/pages/profile/favorite_folder_page.dart';
import '../../ui/pages/profile/profile_page.dart';
import '../../ui/pages/profile/profile_relations_page.dart';
import '../../ui/pages/search/search_page.dart';
import '../../ui/pages/settings/settings_page.dart';
import '../../ui/pages/vip/vip_page.dart';
import '../../ui/pages/watch_later/watch_later_page.dart';
import '../../ui/shell/app_shell.dart';
import '../../ui/widgets/content_state.dart';
import '../../features/anime/models/anime_stream_models.dart';
import '../../features/anime/models/anime_subject_detail.dart';
import '../../features/anime/models/bangumi_character_detail.dart';
import '../../features/anime/ui/anime_detail_page.dart';
import '../../features/anime/ui/anime_home_page.dart';
import '../../features/anime/ui/anime_player_page.dart';
import '../../features/anime/ui/character_detail_page.dart';
import '../../core/player/video_link.dart';
import 'app_route_observer.dart';
import 'kirami_page_transitions.dart';
import 'pili_player_route.dart';

SearchScope? _parseSearchScope(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  for (final scope in SearchScope.values) {
    if (scope.name == raw) return scope;
  }
  return null;
}

@visibleForTesting
Page<void> buildAppRoutePage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final platform = Theme.of(context).platform;
  // Opaque page backgrounds prevent the previous primary page from bleeding
  // through during navigation or when a page forgets its own scaffold color.
  final background = Theme.of(context).colorScheme.surfaceContainerLow;
  final pageContent = RepaintBoundary(
    child: ColoredBox(color: background, child: child),
  );
  if (!KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(platform)) {
    return MaterialPage<void>(key: state.pageKey, child: pageContent);
  }
  final noAnim = MediaQuery.disableAnimationsOf(context);
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: pageContent,
    transitionDuration: noAnim
        ? Duration.zero
        : KiramiDesktopFadeTransitionBuilder.enterDuration,
    reverseTransitionDuration: noAnim
        ? Duration.zero
        : KiramiDesktopFadeTransitionBuilder.exitDuration,
    transitionsBuilder:
        KiramiDesktopFadeTransitionBuilder.buildRouteTransitions,
  );
}

Page<void> _page(
  BuildContext context,
  GoRouterState state,
  Widget child,
) => buildAppRoutePage(context, state, child);

CustomTransitionPage<void> _playerPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final platform = Theme.of(context).platform;
  final noAnim = MediaQuery.disableAnimationsOf(context);
  final background = Theme.of(context).colorScheme.surfaceContainerLow;
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: RepaintBoundary(
      child: ColoredBox(color: background, child: child),
    ),
    transitionDuration: noAnim
        ? Duration.zero
        : PiliPlayerTransition.enterDurationFor(platform),
    reverseTransitionDuration: noAnim
        ? Duration.zero
        : PiliPlayerTransition.exitDurationFor(platform),
    transitionsBuilder: PiliPlayerTransition.build,
  );
}

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    observers: [appRouteObserver],
    routes: [
      ShellRoute(
        builder: (context, state, child) {
          final currentPlayerBvid = state.uri.path == '/player'
              ? extractBvid(state.uri.queryParameters['bvid'] ?? '')
              : null;
          final settingsTab = state.uri.path == '/settings'
              ? (state.uri.queryParameters['tab'] ?? '')
              : '';
          return AppShell(
            location: state.uri.path,
            currentPlayerBvid: currentPlayerBvid,
            settingsTab: settingsTab,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                _page(context, state, const HomePage()),
          ),
          GoRoute(
            path: '/dynamic',
            pageBuilder: (context, state) =>
                _page(context, state, const DynamicPage()),
          ),
          GoRoute(
            path: '/bangumi',
            pageBuilder: (context, state) => _page(
              context,
              state,
              BangumiWebViewPage(url: state.uri.queryParameters['url'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/webview',
            pageBuilder: (context, state) => _page(
              context,
              state,
              BiliWebViewPage(
                url: state.uri.queryParameters['url'] ?? '',
                title: state.uri.queryParameters['title'],
              ),
            ),
          ),
          GoRoute(
            path: '/live',
            pageBuilder: (context, state) =>
                _page(context, state, const LivePage()),
          ),
          GoRoute(
            path: '/live/:roomId',
            pageBuilder: (context, state) => _playerPage(
              context,
              state,
              LivePlayerPage(
                roomId: int.tryParse(state.pathParameters['roomId'] ?? '') ?? 0,
                room: state.extra is LiveRoom ? state.extra! as LiveRoom : null,
              ),
            ),
          ),
          GoRoute(
            path: '/anime',
            pageBuilder: (context, state) =>
                _page(context, state, const AnimeHomePage()),
          ),
          GoRoute(
            path: '/anime/detail',
            pageBuilder: (context, state) {
              final extra = state.extra;
              if (extra is AnimeDetailRequest) {
                return _page(context, state, AnimeDetailPage(request: extra));
              }
              return _page(
                context,
                state,
                const Scaffold(body: Center(child: Text('缺少番剧详情参数'))),
              );
            },
          ),
          GoRoute(
            path: '/anime/character',
            pageBuilder: (context, state) {
              final extra = state.extra;
              if (extra is CharacterDetailRequest) {
                return _page(
                  context,
                  state,
                  CharacterDetailPage(request: extra),
                );
              }
              return _page(
                context,
                state,
                const Scaffold(body: Center(child: Text('缺少角色详情参数'))),
              );
            },
          ),
          GoRoute(
            path: '/anime/player',
            pageBuilder: (context, state) {
              final extra = state.extra;
              if (extra is AnimePlaybackRequest) {
                return _playerPage(
                  context,
                  state,
                  AnimePlayerPage(request: extra),
                );
              }
              return _page(
                context,
                state,
                const Scaffold(body: Center(child: Text('缺少播放参数，请重新选择番源'))),
              );
            },
          ),
          GoRoute(
            path: '/history',
            pageBuilder: (context, state) =>
                _page(context, state, const HistoryPage()),
          ),
          GoRoute(
            path: '/watch-later',
            pageBuilder: (context, state) =>
                _page(context, state, const WatchLaterPage()),
          ),
          GoRoute(
            path: '/messages',
            pageBuilder: (context, state) {
              final rawTab = state.uri.queryParameters['tab'];
              final initialCategory = MessageCategory.values
                  .cast<MessageCategory?>()
                  .firstWhere(
                    (c) => c?.name == rawTab,
                    orElse: () => MessageCategory.reply,
                  )!;
              final talkerId = int.tryParse(
                state.uri.queryParameters['talkerId'] ?? '',
              );
              final talkerName = state.uri.queryParameters['name'] ?? '';
              final talkerAvatar = state.uri.queryParameters['face'] ?? '';
              return _page(
                context,
                state,
                MessagesPage(
                  initialCategory: initialCategory,
                  initialTalkerId: talkerId,
                  initialTalkerName: talkerName,
                  initialTalkerAvatar: talkerAvatar,
                ),
              );
            },
          ),
          GoRoute(
            path: '/player',
            pageBuilder: (context, state) => _playerPage(
              context,
              state,
              PlayerPage(
                bvid: state.uri.queryParameters['bvid'],
                cid: int.tryParse(state.uri.queryParameters['cid'] ?? ''),
                preview: state.extra is PlayerRoutePreview
                    ? state.extra! as PlayerRoutePreview
                    : null,
                initialPosition: Duration(
                  seconds:
                      int.tryParse(state.uri.queryParameters['t'] ?? '') ?? 0,
                ),
                watchLaterQueue:
                    state.uri.queryParameters['playlist'] == 'watchlater',
              ),
            ),
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) => _page(
              context,
              state,
              ProfilePage(
                mid: int.tryParse(state.uri.queryParameters['mid'] ?? ''),
                previewName: state.uri.queryParameters['name'] ?? '',
                previewFace: state.uri.queryParameters['face'] ?? '',
                initialTab: int.tryParse(state.uri.queryParameters['tab'] ?? ''),
              ),
            ),
            routes: [
              GoRoute(
                path: 'favorites/:mediaId',
                pageBuilder: (context, state) {
                  final extra = state.extra;
                  return _page(
                    context,
                    state,
                    FavoriteFolderPage(
                      mediaId:
                          int.tryParse(state.pathParameters['mediaId'] ?? '') ??
                          0,
                      title: state.uri.queryParameters['title'] ?? '',
                      ownerMid:
                          int.tryParse(
                            state.uri.queryParameters['owner'] ?? '',
                          ) ??
                          0,
                      initialFolder: extra is ProfileFavoriteFolder
                          ? extra
                          : null,
                    ),
                  );
                },
              ),
              GoRoute(
                path: 'relations',
                pageBuilder: (context, state) => _page(
                  context,
                  state,
                  ProfileRelationsPage(
                    ownerMid:
                        int.tryParse(state.uri.queryParameters['mid'] ?? '') ??
                        0,
                    initialTab: state.uri.queryParameters['tab'] == 'fans'
                        ? 'fans'
                        : 'following',
                    initialFollowing:
                        int.tryParse(
                          state.uri.queryParameters['following'] ?? '',
                        ) ??
                        0,
                    initialFans:
                        int.tryParse(state.uri.queryParameters['fans'] ?? '') ??
                        0,
                  ),
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/vip',
            pageBuilder: (context, state) =>
                _page(context, state, const VipPage()),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => _page(
              context,
              state,
              SettingsPage(initialTab: state.uri.queryParameters['tab'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/search',
            pageBuilder: (context, state) => _page(
              context,
              state,
              SearchPage(
                keyword: state.uri.queryParameters['q'] ?? '',
                scope: _parseSearchScope(state.uri.queryParameters['scope']),
              ),
            ),
          ),
          GoRoute(
            path: '/space/:mid',
            redirect: (context, state) {
              final mid = int.tryParse(state.pathParameters['mid'] ?? '') ?? 0;
              if (mid <= 0) return '/';
              final extra = state.extra;
              final extraMap = extra is Map ? extra : null;
              final rawName =
                  state.uri.queryParameters['name'] ??
                  extraMap?['name']?.toString() ??
                  '';
              final rawFace =
                  state.uri.queryParameters['face'] ??
                  extraMap?['avatar']?.toString() ??
                  extraMap?['face']?.toString() ??
                  '';
              return Uri(
                path: '/profile',
                queryParameters: {
                  'mid': '$mid',
                  if (rawName.isNotEmpty) 'name': rawName,
                  if (rawFace.isNotEmpty) 'face': rawFace,
                },
              ).toString();
            },
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) {
      debugPrint(
        '[router] unmatched route uri=${state.uri} error=${state.error}',
      );
      return Scaffold(
        body: ContentState(
          icon: Icons.explore_off_rounded,
          title: '页面不存在',
          description: state.uri.toString().isEmpty
              ? '无法打开目标页面，请返回首页重试。'
              : '无法打开页面路径：${state.uri}',
          action: TextButton.icon(
            onPressed: () => context.go('/'),
            icon: const Icon(Icons.home_rounded, size: 18),
            label: const Text('返回首页'),
          ),
        ),
      );
    },
  );
  ref.onDispose(router.dispose);
  return router;
});
