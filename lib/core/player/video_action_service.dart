import 'dart:convert';

import '../constants/api_constants.dart';
import '../content/content_text.dart';
import '../network/dio_client.dart';

class VideoRelationState {
  const VideoRelationState({
    required this.liked,
    required this.coinCount,
    required this.favorited,
    required this.following,
  });

  final bool liked;
  final int coinCount;
  final bool favorited;
  final bool following;
}

class FavoriteFolder {
  const FavoriteFolder({
    required this.id,
    required this.title,
    required this.count,
    required this.selected,
    this.attr = 2,
    this.intro = '',
  });

  final int id;
  final String title;
  final int count;
  final bool selected;

  /// Bilibili folder attr bitfield: bit0 = private, bit1 = non-default folder.
  final int attr;
  final String intro;

  bool get isPrivate => attr & 1 == 1;
  bool get isDefault => attr & 2 == 0;

  FavoriteFolder copyWith({bool? selected}) => FavoriteFolder(
    id: id,
    title: title,
    count: count,
    selected: selected ?? this.selected,
    attr: attr,
    intro: intro,
  );
}

abstract interface class VideoActionService {
  Future<VideoRelationState> relationState(int aid);

  Future<void> like({required int aid, required bool liked});

  Future<void> triple(int aid);

  Future<void> coin({
    required int aid,
    required int count,
    required bool selectLike,
  });

  Future<List<FavoriteFolder>> folders(int mid, {int rid = 0});

  Future<void> favorite({
    required int aid,
    required List<int> addIds,
    required List<int> delIds,
  });

  Future<FavoriteFolder> createFolder({
    required String title,
    String intro,
    required bool isPrivate,
  });

  Future<FavoriteFolder?> folderInfo(int mediaId);

  Future<void> editFolder({
    required int mediaId,
    required String title,
    String intro,
    required bool isPrivate,
  });

  Future<void> deleteFolder(int mediaId);

  Future<void> removeFromFolder({
    required int mediaId,
    required List<int> aids,
  });

  Future<void> cleanInvalid(int mediaId);

  Future<void> follow({required int mid, required bool follow});

  Future<void> createDynamic(String text);
}

class BiliVideoActionService implements VideoActionService {
  BiliVideoActionService(this.client);

  final BiliDioClient client;

  @override
  Future<VideoRelationState> relationState(int aid) async {
    final data = await client.getData(
      ApiConstants.archiveRelation,
      parameters: {'aid': aid},
    );
    return VideoRelationState(
      liked: _bool(data['like']),
      coinCount: _int(data['coin']),
      favorited: _bool(data['favorite']),
      following: _bool(data['attention']) || _bool(data['follow']),
    );
  }

  @override
  Future<void> like({required int aid, required bool liked}) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.archiveLike,
      parameters: {'aid': aid, 'like': liked ? 1 : 2, 'csrf': csrf},
    );
  }

  @override
  Future<void> triple(int aid) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.archiveTriple,
      parameters: {'aid': aid, 'csrf': csrf},
    );
  }

  @override
  Future<void> coin({
    required int aid,
    required int count,
    required bool selectLike,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.coinAdd,
      parameters: {
        'aid': aid,
        'multiply': count.clamp(1, 2),
        'select_like': selectLike ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<List<FavoriteFolder>> folders(int mid, {int rid = 0}) async {
    final data = await client.getDataValue(
      ApiConstants.favoriteFoldersAll,
      parameters: {
        'up_mid': mid,
        if (rid > 0) ...{'rid': rid, 'type': 2},
      },
    );
    final list = data is Map ? data['list'] : null;
    if (list is! List) return const [];
    final folders = <FavoriteFolder>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final id = _int(entry['id'] ?? entry['fid']);
      if (id <= 0) continue;
      folders.add(
        FavoriteFolder(
          id: id,
          title: stripHtml(entry['title']?.toString() ?? ''),
          count: _int(entry['media_count']),
          selected: rid > 0 && _int(entry['fav_state']) == 1,
          attr: _int(entry['attr']),
          intro: stripHtml(entry['intro']?.toString() ?? ''),
        ),
      );
    }
    return folders;
  }

  @override
  Future<void> favorite({
    required int aid,
    required List<int> addIds,
    required List<int> delIds,
  }) async {
    if (addIds.isEmpty && delIds.isEmpty) return;
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.favoriteDeal,
      parameters: {
        'rid': aid,
        'type': 2,
        'add_media_ids': addIds.join(','),
        'del_media_ids': delIds.join(','),
        'platform': 'web',
        'csrf': csrf,
      },
    );
  }

  @override
  Future<FavoriteFolder> createFolder({
    required String title,
    String intro = '',
    required bool isPrivate,
  }) async {
    final value = title.trim();
    if (value.isEmpty) throw StateError('收藏夹标题不能为空');
    final csrf = await _csrf();
    final body = await client.postForm(
      ApiConstants.favoriteFolderAdd,
      parameters: {
        'title': value,
        'intro': intro.trim(),
        'privacy': isPrivate ? 1 : 0,
        'csrf': csrf,
      },
    );
    final data = body['data'];
    final json = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    final id = _int(json['id'] ?? json['fid']);
    if (id <= 0) throw const FormatException('收藏夹创建成功，但未返回收藏夹 ID');
    final attr = _int(json['attr']);
    return FavoriteFolder(
      id: id,
      title: stripHtml(json['title']?.toString() ?? value),
      count: _int(json['media_count']),
      selected: true,
      // A freshly created folder cannot be the account's default folder.
      attr: attr == 0 ? (isPrivate ? 3 : 2) : attr,
      intro: stripHtml(json['intro']?.toString() ?? intro.trim()),
    );
  }

  @override
  Future<FavoriteFolder?> folderInfo(int mediaId) async {
    if (mediaId <= 0) return null;
    final data = await client.getDataValue(
      ApiConstants.favoriteFolderInfo,
      parameters: {'media_id': mediaId},
    );
    if (data is! Map) return null;
    final json = Map<String, dynamic>.from(data);
    final id = _int(json['id'] ?? json['fid']);
    if (id <= 0) return null;
    return FavoriteFolder(
      id: id,
      title: stripHtml(json['title']?.toString() ?? ''),
      count: _int(json['media_count']),
      selected: false,
      attr: _int(json['attr']),
      intro: stripHtml(json['intro']?.toString() ?? ''),
    );
  }

  @override
  Future<void> editFolder({
    required int mediaId,
    required String title,
    String intro = '',
    required bool isPrivate,
  }) async {
    final value = title.trim();
    if (mediaId <= 0) throw StateError('收藏夹 ID 无效');
    if (value.isEmpty) throw StateError('收藏夹标题不能为空');
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.favoriteFolderEdit,
      parameters: {
        'media_id': mediaId,
        'title': value,
        'intro': intro.trim(),
        'privacy': isPrivate ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<void> deleteFolder(int mediaId) async {
    if (mediaId <= 0) throw StateError('收藏夹 ID 无效');
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.favoriteFolderDel,
      parameters: {'media_ids': mediaId, 'csrf': csrf},
    );
  }

  @override
  Future<void> removeFromFolder({
    required int mediaId,
    required List<int> aids,
  }) async {
    final resources = aids.where((aid) => aid > 0).toList();
    if (resources.isEmpty) return;
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.favoriteResourceBatchDel,
      parameters: {
        'resources': resources.map((aid) => '$aid:2').join(','),
        'media_id': mediaId,
        'platform': 'web',
        'csrf': csrf,
      },
    );
  }

  @override
  Future<void> cleanInvalid(int mediaId) async {
    if (mediaId <= 0) throw StateError('收藏夹 ID 无效');
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.favoriteResourceClean,
      parameters: {'media_id': mediaId, 'platform': 'web', 'csrf': csrf},
    );
  }

  @override
  Future<void> follow({required int mid, required bool follow}) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.relationModify,
      parameters: {
        'fid': mid,
        'act': follow ? 1 : 2,
        're_src': 11,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<void> createDynamic(String text) async {
    final value = text.trim();
    if (value.isEmpty) throw StateError('动态内容不能为空');
    final csrf = await _csrf();
    final dynReq = {
      'content': {
        'contents': [
          {'raw_text': value, 'type': 1, 'biz_id': ''},
        ],
      },
      'scene': 1,
      'upload_id': '',
      'meta': {
        'app_meta': {'from': 'web'},
      },
    };
    await client.postForm(
      ApiConstants.dynamicCreate,
      parameters: {'dyn_req': jsonEncode(dynReq), 'csrf': csrf},
    );
  }

  Future<String> _csrf() async {
    final value = await client.cookies.read('bili_jct');
    if (value == null || value.isEmpty) {
      throw StateError('请先登录后再操作');
    }
    return value;
  }
}

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};

bool _bool(Object? value) => switch (value) {
  bool v => v,
  num v => v != 0,
  String v => v == 'true' || v == '1',
  _ => false,
};
