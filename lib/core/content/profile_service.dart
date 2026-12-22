import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, debugPrintStack;

import '../../models/bangumi_channel.dart';
import '../../models/dynamic_item.dart';
import '../../models/profile_info.dart';
import '../../models/profile_relation.dart';
import '../../models/video_summary.dart';
import '../constants/api_constants.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';
import 'content_text.dart';

abstract interface class ProfileService {
  Future<ProfileInfo> info(int mid);

  Future<ProfileVideoPage> videos(
    ProfileInfo info, {
    required String order,
    int page = 1,
  });

  Future<ProfileDynamicPage> dynamics(int mid, {String offset = ''});

  Future<List<ProfileFavoriteFolder>> favorites(int mid);

  Future<ProfileFavoritePage> favoriteResources(int mediaId, {int page = 1});

  Future<ProfileBangumiPage> bangumi(
    int mid, {
    int type = 1,
    int followStatus = 0,
    int page = 1,
    int pageSize = 24,
    CancelToken? cancelToken,
  });

  Future<ProfileRelationPage> followings({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    int? tagId,
    CancelToken? cancelToken,
  });

  Future<ProfileRelationPage> followingsSearch({
    required int vmid,
    required String name,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    CancelToken? cancelToken,
  });

  Future<ProfileRelationPage> fans({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    CancelToken? cancelToken,
  });

  Future<List<ProfileRelationTag>> relationTags({CancelToken? cancelToken});

  Future<void> updateRelationTags({
    required int mid,
    required List<int> tagIds,
    CancelToken? cancelToken,
  });

  Future<void> modifyRelation({
    required int mid,
    required int act,
    CancelToken? cancelToken,
  });

  Future<void> followBangumi(int seasonId, {CancelToken? cancelToken});

  Future<void> setBangumiStatus({
    required int seasonId,
    required int status,
    CancelToken? cancelToken,
  });

  Future<void> unfollowBangumi(int seasonId, {CancelToken? cancelToken});

  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int page = 1,
  });
}

class BiliProfileService implements ProfileService {
  BiliProfileService(this.client);

  final BiliDioClient client;

  @override
  Future<ProfileInfo> info(int mid) async {
    if (mid <= 0) throw const FormatException('用户 MID 无效');
    await client.initialize();
    try {
      final data = await client.getData(
        ApiConstants.profileAccInfo,
        parameters: {'mid': mid, 'platform': 'web', 'web_location': '1550101'},
        wbi: true,
        headers: _spaceHeaders(mid),
      );
      final primary = ProfileInfo.fromAccInfo(data, mid: mid);
      try {
        final card = await client.getData(
          ApiConstants.profileCard,
          parameters: {'mid': mid, 'photo': 'true'},
          headers: _spaceHeaders(mid),
        );
        return primary.withCardStats(card);
      } catch (error) {
        debugPrint('[profile] card statistics failed mid=$mid: $error');
        return primary;
      }
    } catch (error, stack) {
      debugPrint('[profile] acc/info failed mid=$mid: $error');
      debugPrintStack(
        label: '[profile] acc/info failure stack',
        stackTrace: stack,
      );
      try {
        final card = await client.getData(
          ApiConstants.profileCard,
          parameters: {'mid': mid, 'photo': 'true'},
          headers: _spaceHeaders(mid),
        );
        debugPrint('[profile] card fallback ok mid=$mid');
        return ProfileInfo.fromCard(card);
      } catch (fallbackError, fallbackStack) {
        debugPrint('[profile] card fallback failed mid=$mid: $fallbackError');
        debugPrintStack(
          label: '[profile] card fallback failure stack',
          stackTrace: fallbackStack,
        );
        throw FormatException('个人资料加载失败：空间接口 $error；名片接口 $fallbackError');
      }
    }
  }

  /// Current network egress IP region for the signed-in user. This is the only
  /// reliable Web source for the viewer's own region; other users' spaces do
  /// not consistently expose `ip_location`.
  Future<String?> zoneLocation() async {
    await client.initialize();
    try {
      final data = await client.getData(ApiConstants.zone);
      final province = data['province']?.toString().trim() ?? '';
      if (province.isNotEmpty) return province;
      final country = data['country']?.toString().trim() ?? '';
      if (country.isNotEmpty) return country;
      final city = data['city']?.toString().trim() ?? '';
      return city.isEmpty ? null : city;
    } catch (error) {
      debugPrint('[profile] zone failed: $error');
      return null;
    }
  }

  @override
  Future<ProfileVideoPage> videos(
    ProfileInfo info, {
    required String order,
    int page = 1,
  }) async {
    await client.initialize();
    try {
      final data = await client.getData(
        ApiConstants.profileVideos,
        parameters: {
          'mid': info.mid,
          'pn': page,
          'ps': 20,
          'order': order == 'click' ? 'click' : 'pubdate',
          'platform': 'web',
          'web_location': '1550101',
          'dm_img_list': '[]',
          'dm_img_str': 'V2ViR0wgMS4wIChPcGVuR0wgRVMgMi4wIENocm9taXVtKQ',
          'dm_cover_img_str': 'QU5HTEUgKE5WSURJQSwgTlZJRElBIEdlRm9yY2UgR1RYIDEwNjAgNkdCIERpcmVjdDNEMTEgdnNfNV8wIHBzXzVfMCwgRDNEMTEpR29vZ2xlIEluYy4gKE5WSURJQSkm',
          'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
        },
        wbi: true,
        headers: _spaceHeaders(info.mid),
      );
      final list = data['list'];
      final raw = list is Map ? list['vlist'] : null;
      final items = <VideoSummary>[];
      if (raw is List) {
        for (final entry in raw) {
          if (entry is! Map<String, dynamic>) continue;
          final item = VideoSummary.fromSearch(entry);
          if (item.isPlayable) {
            items.add(item.copyWith(ownerAvatarUrl: info.face));
          }
        }
      }
      final pages = data['page'];
      final total = pages is Map ? asInt(pages['count']) : 0;
      return ProfileVideoPage(
        items: items,
        hasMore: items.length >= 20 && (total == 0 || page * 20 < total),
        fallback: false,
      );
    } catch (error, stack) {
      debugPrint('[profile] arc/search failed mid=${info.mid}: $error');
      debugPrintStack(
        label: '[profile] arc/search failure stack',
        stackTrace: stack,
      );
      return _dynamicVideos(info, order: order, page: page);
    }
  }

  Future<ProfileVideoPage> _dynamicVideos(
    ProfileInfo info, {
    required String order,
    required int page,
  }) async {
    try {
      final dynamics = await this.dynamics(info.mid);
      final items = <VideoSummary>[
        for (final item in dynamics.items)
          if (item.type == 'DYNAMIC_TYPE_AV' && item.isVideo)
            VideoSummary(
              bvid: item.bvid,
              title: item.title,
              coverUrl: item.coverUrl,
              ownerName: info.name,
              ownerMid: info.mid,
              ownerAvatarUrl: info.face,
              durationText: '',
              viewCount: 0,
              danmakuCount: 0,
            ),
      ];
      debugPrint(
        '[profile] dynamics fallback mid=${info.mid} '
        'total=${dynamics.items.length} videos=${items.length} order=$order',
      );
      return ProfileVideoPage(items: items, hasMore: false, fallback: true);
    } catch (error, stack) {
      debugPrint('[profile] dynamics fallback failed mid=${info.mid}: $error');
      debugPrintStack(
        label: '[profile] dynamics fallback failure stack',
        stackTrace: stack,
      );
      throw FormatException('投稿加载失败：空间接口与动态接口均不可用（$error）');
    }
  }

  @override
  Future<ProfileDynamicPage> dynamics(int mid, {String offset = ''}) async {
    await client.initialize();
    final signed = await client.signer.sign({
      'host_mid': mid,
      'offset': offset,
      'timezone_offset': -480,
      'features': 'itemOpusStyle',
    });
    final response = await client.dio.get<Map<String, dynamic>>(
      ApiConstants.spaceDynamics,
      queryParameters: signed,
      options: Options(
        headers: {
          'Referer': 'https://space.bilibili.com/$mid/dynamic',
          'Origin': 'https://space.bilibili.com',
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
    final body = response.data;
    if (body == null || body['code'] != 0) {
      throw BiliApiException(
        body?['code'] is int ? body!['code'] as int : -1,
        body?['message']?.toString() ?? '动态加载失败',
      );
    }
    final data = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : const <String, dynamic>{};
    final raw = data['items'];
    final items = <DynamicItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final item = DynamicItem.fromJson(Map<String, dynamic>.from(entry));
        if (item.id.isNotEmpty) items.add(item);
      }
    }
    return ProfileDynamicPage(items: items, hasMore: data['has_more'] == true);
  }

  @override
  Future<List<ProfileFavoriteFolder>> favorites(int mid) async {
    await client.initialize();
    final folders = <ProfileFavoriteFolder>[];
    for (var page = 1; page <= 20; page++) {
      Map<String, dynamic> value;
      try {
        value = await client.getData(
          ApiConstants.favoriteFolders,
          parameters: {'up_mid': mid, 'pn': page, 'ps': 20},
          headers: _spaceHeaders(mid),
        );
      } catch (error) {
        if (page == 1) rethrow;
        debugPrint('[profile] favorite page $page stopped: $error');
        break;
      }
      final raw = value['list'];
      if (raw is! List) break;
      for (final entry in raw) {
        if (entry is! Map) continue;
        folders.add(
          ProfileFavoriteFolder.fromJson(Map<String, dynamic>.from(entry)),
        );
      }
      if (value['has_more'] != true || raw.length < 20) break;
    }
    if (folders.isEmpty) return const [];
    return Future.wait(folders.map((folder) => _folderWithCover(folder, mid)));
  }

  Future<ProfileFavoriteFolder> _folderWithCover(
    ProfileFavoriteFolder folder,
    int mid,
  ) async {
    if (folder.coverUrl.isNotEmpty || folder.count <= 0 || folder.id <= 0) {
      return folder;
    }
    try {
      final value = await client.getData(
        ApiConstants.favoriteResources,
        parameters: {'media_id': folder.id, 'pn': 1, 'ps': 5},
        headers: _spaceHeaders(mid),
      );
      final medias = value['medias'];
      if (medias is List) {
        for (final raw in medias) {
          if (raw is! Map) continue;
          final entry = Map<String, dynamic>.from(raw);
          final title = entry['title']?.toString() ?? '';
          // Deleted entries still carry an `attr` bit and an empty placeholder
          // cover; skip them so the folder is not painted as a grey block.
          if (asInt(entry['attr']) != 0 || title == '已失效视频') continue;
          final cover = normalizeMediaUrl(
            (entry['cover'] ?? entry['pic'])?.toString() ?? '',
          );
          if (cover.isNotEmpty) return folder.copyWith(coverUrl: cover);
        }
      }
    } catch (error) {
      debugPrint('[profile] favorite cover failed id=${folder.id}: $error');
    }
    return folder;
  }

  @override
  Future<ProfileFavoritePage> favoriteResources(
    int mediaId, {
    int page = 1,
  }) async {
    if (mediaId <= 0) throw const FormatException('收藏夹 ID 无效');
    await client.initialize();
    final value = await client.getData(
      ApiConstants.favoriteResources,
      parameters: {
        'media_id': mediaId,
        'pn': page,
        'ps': 20,
        'platform': 'web',
      },
    );
    final info = value['info'] is Map
        ? Map<String, dynamic>.from(value['info'] as Map)
        : const <String, dynamic>{};
    final upper = info['upper'];
    final raw = value['medias'];
    final items = <VideoSummary>[];
    final invalidItems = <FavoriteMediaEntry>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final json = Map<String, dynamic>.from(entry);
        final type = asInt(json['type']);
        if (type != 0 && type != 2) continue;
        final upper = json['upper'];
        final counter = json['cnt_info'];
        final bvid = json['bvid']?.toString() ?? '';
        final title = stripHtml(json['title']?.toString() ?? '');
        final attr = asInt(json['attr']);
        final aid = asInt(json['id'] ?? json['aid']);
        if (attr != 0 || title == '已失效视频' || bvid.isEmpty) {
          if (aid > 0) {
            invalidItems.add(
              FavoriteMediaEntry(
                aid: aid,
                attr: attr,
                title: title,
                bvid: bvid,
              ),
            );
          }
          continue;
        }
        items.add(
          VideoSummary(
            bvid: bvid,
            title: title,
            coverUrl: normalizeMediaUrl(json['cover']?.toString() ?? ''),
            ownerName: upper is Map
                ? upper['name']?.toString() ?? ''
                : json['author']?.toString() ?? '',
            durationText: formatSeconds(asInt(json['duration'])),
            viewCount: counter is Map
                ? asInt(counter['play'])
                : asInt(json['play']),
            danmakuCount: counter is Map
                ? asInt(counter['danmaku'])
                : asInt(json['danmaku']),
            aid: aid,
            ownerMid: upper is Map ? asInt(upper['mid']) : 0,
            ownerAvatarUrl: upper is Map
                ? normalizeMediaUrl(upper['face']?.toString() ?? '')
                : '',
            publishedAt: _timestamp(json['pubtime']),
          ),
        );
      }
    }
    return ProfileFavoritePage(
      items: items,
      invalidItems: invalidItems,
      hasMore: value['has_more'] == true,
      totalCount: asInt(info['media_count']),
      title: stripHtml(info['title']?.toString() ?? ''),
      intro: stripHtml(info['intro']?.toString() ?? ''),
      attr: asInt(info['attr']),
      ownerMid: upper is Map ? asInt(upper['mid']) : 0,
      hasInfo: info.isNotEmpty,
    );
  }

  DateTime? _timestamp(Object? value) {
    final seconds = asInt(value);
    return seconds <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  @override
  Future<ProfileBangumiPage> bangumi(
    int mid, {
    int type = 1,
    int followStatus = 0,
    int page = 1,
    int pageSize = 24,
    CancelToken? cancelToken,
  }) async {
    try {
      final data = await client.getData(
        ApiConstants.bangumiFollow,
        parameters: {
          'type': type,
          'vmid': mid,
          'pn': page,
          'ps': pageSize,
          'follow_status': followStatus,
        },
        headers: {
          ..._spaceHeaders(mid),
          'Referer':
              'https://space.bilibili.com/$mid/${type == 2 ? 'cinema' : 'bangumi'}',
        },
        cancelToken: cancelToken,
      );
      final raw = data['list'];
      final items = <FollowedBangumi>[];
      final seen = <int>{};
      if (raw is List) {
        for (final entry in raw) {
          if (entry is! Map) continue;
          final item = FollowedBangumi.fromJson(
            Map<String, dynamic>.from(entry),
          );
          if (item.seasonId > 0 && seen.add(item.seasonId)) items.add(item);
        }
      }
      final total = asInt(data['total']);
      final hasMore = total > 0
          ? page * pageSize < total
          : items.length >= pageSize;
      return ProfileBangumiPage(
        items: items,
        error: null,
        total: total,
        hasMore: hasMore,
        type: type,
        followStatus: followStatus,
      );
    } on BiliApiException catch (error) {
      return ProfileBangumiPage(
        items: const [],
        error: error.message,
        total: 0,
        hasMore: false,
        type: type,
        followStatus: followStatus,
      );
    }
  }

  @override
  Future<ProfileRelationPage> followings({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    int? tagId,
    CancelToken? cancelToken,
  }) async {
    if (tagId == null) {
      final data = await client.getData(
        ApiConstants.relationFollowings,
        parameters: {
          'vmid': vmid,
          'pn': page,
          'ps': pageSize,
          'order': 'desc',
          'order_type': orderType,
        },
        headers: {
          'Referer': 'https://space.bilibili.com/$vmid/fans/follow',
          'Origin': 'https://space.bilibili.com',
        },
        cancelToken: cancelToken,
      );
      return _relationPage(data, page: page, pageSize: pageSize);
    }
    // `/x/relation/tag` returns the member array directly in `data` (it can
    // also be null or empty). `getData` insists on a Map and would surface a
    // misleading "Invalid Bilibili response data" error here.
    final value = await client.getDataValue(
      ApiConstants.relationTag,
      parameters: {'mid': vmid, 'tagid': tagId, 'pn': page, 'ps': pageSize},
      headers: {
        'Referer': 'https://space.bilibili.com/$vmid/fans/follow?tagid=$tagId',
        'Origin': 'https://space.bilibili.com',
      },
      cancelToken: cancelToken,
    );
    return _tagRelationPage(value, page: page, pageSize: pageSize);
  }

  @override
  Future<ProfileRelationPage> followingsSearch({
    required int vmid,
    required String name,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    CancelToken? cancelToken,
  }) async {
    final keyword = name.trim();
    if (keyword.isEmpty) {
      return const ProfileRelationPage(
        items: <ProfileRelationUser>[],
        total: 0,
        hasMore: false,
      );
    }
    final value = await client.getDataValue(
      ApiConstants.relationFollowingsSearch,
      parameters: {
        'vmid': vmid,
        'name': keyword,
        'pn': page,
        'ps': pageSize,
        'order': 'desc',
        'order_type': orderType,
      },
      headers: {
        'Referer': 'https://space.bilibili.com/$vmid/fans/follow',
        'Origin': 'https://space.bilibili.com',
      },
      cancelToken: cancelToken,
    );
    if (value is! Map) {
      return const ProfileRelationPage(
        items: <ProfileRelationUser>[],
        total: 0,
        hasMore: false,
      );
    }
    return _relationPage(
      Map<String, dynamic>.from(value),
      page: page,
      pageSize: pageSize,
    );
  }

  @override
  Future<ProfileRelationPage> fans({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getData(
      ApiConstants.relationFans,
      parameters: {'vmid': vmid, 'pn': page, 'ps': pageSize},
      headers: {
        'Referer': 'https://space.bilibili.com/$vmid/fans/fans',
        'Origin': 'https://space.bilibili.com',
      },
      cancelToken: cancelToken,
    );
    return _relationPage(data, page: page, pageSize: pageSize);
  }

  ProfileRelationPage _relationPage(
    Map<String, dynamic> data, {
    required int page,
    required int pageSize,
  }) {
    final raw = data['list'];
    final items = <ProfileRelationUser>[];
    final seen = <int>{};
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final user = ProfileRelationUser.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (user.mid > 0 && seen.add(user.mid)) items.add(user);
      }
    }
    final total = asInt(data['total']);
    final hasMore = total > 0
        ? page * pageSize < total
        : items.length >= pageSize;
    return ProfileRelationPage(items: items, total: total, hasMore: hasMore);
  }

  /// Parses the tag-filtered follow list. The live endpoint puts the user
  /// array straight into `data`; some mirrors wrap it in `{list, total}`.
  /// A tag group has no reliable total of its own, so a short page ends the
  /// pagination and the UI further caps it with the known group count.
  ProfileRelationPage _tagRelationPage(
    Object? value, {
    required int page,
    required int pageSize,
  }) {
    Map<String, dynamic>? envelope;
    Object? raw;
    if (value == null) {
      raw = const <Object?>[];
    } else if (value is List) {
      raw = value;
    } else if (value is Map) {
      envelope = Map<String, dynamic>.from(value);
      raw = envelope['list'] ?? envelope['items'] ?? const <Object?>[];
    } else {
      throw const FormatException('关注分组数据格式异常');
    }
    final items = <ProfileRelationUser>[];
    final seen = <int>{};
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final user = ProfileRelationUser.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (user.mid > 0 && seen.add(user.mid)) items.add(user);
      }
    } else {
      throw const FormatException('关注分组数据格式异常');
    }
    final total = envelope == null
        ? 0
        : asInt(envelope['total'] ?? envelope['count']);
    final fullPage = items.length >= pageSize;
    final hasMore = fullPage && (total <= 0 || page * pageSize < total);
    return ProfileRelationPage(items: items, total: total, hasMore: hasMore);
  }

  @override
  Future<List<ProfileRelationTag>> relationTags({
    CancelToken? cancelToken,
  }) async {
    final data = await client.getDataValue(
      ApiConstants.relationTags,
      headers: const {
        'Referer': 'https://space.bilibili.com/',
        'Origin': 'https://space.bilibili.com',
      },
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [
      for (final entry in data)
        if (entry is Map)
          ProfileRelationTag.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  @override
  Future<void> updateRelationTags({
    required int mid,
    required List<int> tagIds,
    CancelToken? cancelToken,
  }) async {
    final csrf = await _csrf();
    final normalized = tagIds.where((id) => id != 0).toSet().toList();
    await client.postForm(
      ApiConstants.relationTagAddUsers,
      parameters: {
        'fids': '$mid',
        'tagids': normalized.isEmpty ? '0' : normalized.join(','),
        'csrf': csrf,
      },
      cancelToken: cancelToken,
    );
  }

  @override
  Future<void> modifyRelation({
    required int mid,
    required int act,
    CancelToken? cancelToken,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.relationModify,
      parameters: {'fid': mid, 'act': act, 're_src': 11, 'csrf': csrf},
      cancelToken: cancelToken,
    );
  }

  @override
  Future<void> followBangumi(int seasonId, {CancelToken? cancelToken}) async {
    final csrf = await _csrf();
    try {
      await client.postForm(
        ApiConstants.bangumiFollowAdd,
        parameters: {'season_id': seasonId, 'csrf': csrf},
        cancelToken: cancelToken,
      );
    } on BiliApiException catch (error) {
      // -304 木有改动: already followed on the server.
      if (error.code != -304) rethrow;
    }
  }

  @override
  Future<void> setBangumiStatus({
    required int seasonId,
    required int status,
    CancelToken? cancelToken,
  }) async {
    final csrf = await _csrf();
    try {
      await client.postForm(
        ApiConstants.bangumiFollowStatusUpdate,
        parameters: {'season_id': seasonId, 'status': status, 'csrf': csrf},
        cancelToken: cancelToken,
      );
    } on BiliApiException catch (error) {
      // -304 木有改动: the requested status already matches the server.
      if (error.code != -304) rethrow;
    }
  }

  @override
  Future<void> unfollowBangumi(int seasonId, {CancelToken? cancelToken}) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.bangumiFollowDel,
      parameters: {'season_id': seasonId, 'csrf': csrf},
      cancelToken: cancelToken,
    );
  }

  Future<String> _csrf() async {
    final value = await client.cookies.read('bili_jct');
    if (value == null || value.isEmpty) {
      throw StateError('请先登录后再操作');
    }
    return value;
  }

  @override
  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int page = 1,
  }) async {
    final data = await client.getData(
      ApiConstants.searchType,
      parameters: {
        'search_type': 'bili_user',
        'keyword': keyword,
        'page': page,
      },
      wbi: true,
    );
    final raw = data['result'];
    if (raw is! List) return const [];
    return [
      for (final entry in raw)
        if (entry is Map)
          ProfileUserSearchItem.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  Map<String, String> _spaceHeaders(int mid) => {
    'Referer': 'https://space.bilibili.com/$mid/',
    'Origin': 'https://space.bilibili.com',
  };
}
