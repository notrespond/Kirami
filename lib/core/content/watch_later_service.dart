import 'package:dio/dio.dart';

import '../../models/watch_later_item.dart';
import '../../utils/bvid.dart';
import '../constants/api_constants.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';

abstract interface class WatchLaterService {
  Future<List<WatchLaterItem>> list();

  Future<void> add(int aid, {String bvid = ''});

  Future<void> remove(int aid, {String bvid = ''});

  Future<void> clear();
}

class BiliWatchLaterService implements WatchLaterService {
  BiliWatchLaterService(this.client);

  final BiliDioClient client;

  @override
  Future<List<WatchLaterItem>> list() async {
    final data = await client.getData(ApiConstants.watchLater);
    final raw = data['list'];
    if (raw is! List) return const [];
    final items = <WatchLaterItem>[];
    for (final entry in raw) {
      if (entry is! Map<String, dynamic>) continue;
      final item = WatchLaterItem.fromJson(entry);
      if (item.isPlayable) items.add(item);
    }
    return items;
  }

  @override
  Future<void> add(int aid, {String bvid = ''}) async {
    final trimmedBvid = bvid.trim();
    final resolvedAid = aid > 0 ? aid : resolveBvidAid(trimmedBvid);
    if (resolvedAid <= 0 && trimmedBvid.isEmpty) {
      throw StateError('视频缺少 aid / bvid，无法加入稍后再看');
    }
    final csrf = await _csrf();
    // The endpoint accepts either aid or bvid, not both; prefer bvid when
    // present and fall back to numeric aid or a refreshed fingerprint on errors.
    final primaryParams = <String, Object?>{
      if (trimmedBvid.isNotEmpty) 'bvid': trimmedBvid else 'aid': resolvedAid,
      'csrf': csrf,
    };
    try {
      await _postAddWithRetry(primaryParams);
    } on BiliApiException catch (error) {
      if (error.code == 90001) {
        throw BiliApiException(90001, '稍后再看列表已满（最多 100 个）');
      }
      if (error.code == -352) {
        try {
          await client.initialize();
        } catch (_) {}
        await _postAddWithRetry(primaryParams);
        return;
      }
      if (trimmedBvid.isNotEmpty &&
          resolvedAid > 0 &&
          (error.code == -400 || error.code == -404 || error.code == 10003)) {
        await _postAddWithRetry({'aid': resolvedAid, 'csrf': csrf});
        return;
      }
      rethrow;
    }
  }

  Future<void> _postAddWithRetry(Map<String, Object?> parameters) async {
    for (var attempt = 0; ; attempt++) {
      try {
        await client.postForm(
          ApiConstants.watchLaterAdd,
          parameters: parameters,
        );
        return;
      } on DioException catch (error) {
        final transient = switch (error.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.connectionError ||
          DioExceptionType.unknown => true,
          _ => false,
        };
        if (!transient || attempt >= 1) rethrow;
      }
    }
  }

  @override
  Future<void> remove(int aid, {String bvid = ''}) async {
    if (aid <= 0 && bvid.isEmpty) {
      throw StateError('视频缺少 aid / bvid，无法移出稍后再看');
    }
    // `/toview/del` only accepts the numeric aid; sending bvid alone is -400.
    final targetAid = aid > 0 ? aid : resolveBvidAid(bvid);
    if (targetAid <= 0) {
      throw StateError('无法解析视频 aid，暂时无法移出稍后再看');
    }
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.watchLaterDel,
      parameters: {'aid': targetAid, 'csrf': csrf},
    );
  }

  @override
  Future<void> clear() async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.watchLaterClear,
      parameters: {'csrf': csrf},
    );
  }

  Future<String> _csrf() async {
    final value = await client.cookies.read('bili_jct');
    if (value == null || value.isEmpty) {
      throw StateError('请先登录后再使用稍后再看');
    }
    return value;
  }
}
