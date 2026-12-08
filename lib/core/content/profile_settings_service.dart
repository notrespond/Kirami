import 'package:dio/dio.dart';

import '../../models/profile_privacy.dart';
import '../constants/api_constants.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';

abstract interface class ProfileSettingsService {
  Future<ProfilePrivacySettings> privacy({CancelToken? cancelToken});

  Future<void> updatePrivacy({
    required ProfilePrivacyField field,
    required bool value,
    CancelToken? cancelToken,
  });

  Future<bool> historyShadow({CancelToken? cancelToken});

  Future<void> setHistoryShadow(bool value, {CancelToken? cancelToken});

  Future<void> updateSignature(String sign, {CancelToken? cancelToken});
}

class BiliProfileSettingsService implements ProfileSettingsService {
  BiliProfileSettingsService(this.client);

  final BiliDioClient client;

  static const _headers = {
    'Referer': 'https://space.bilibili.com/',
    'Origin': 'https://space.bilibili.com',
  };

  @override
  Future<ProfilePrivacySettings> privacy({CancelToken? cancelToken}) async {
    final data = await client.getData(
      ApiConstants.spacePrivacy,
      headers: _headers,
      cancelToken: cancelToken,
    );
    return ProfilePrivacySettings.fromJson(data);
  }

  @override
  Future<void> updatePrivacy({
    required ProfilePrivacyField field,
    required bool value,
    CancelToken? cancelToken,
  }) async {
    final csrf = await _csrf();
    try {
      await client.postForm(
        ApiConstants.spacePrivacyModify,
        parameters: {
          'field': field.field,
          'value': value ? 1 : 0,
          'csrf': csrf,
        },
        cancelToken: cancelToken,
      );
    } on BiliApiException catch (error) {
      // -304 木有改动: the switch already matches the server value.
      if (error.code != -304) rethrow;
    }
  }

  @override
  Future<bool> historyShadow({CancelToken? cancelToken}) async {
    final value = await client.getDataValue(
      ApiConstants.historyShadow,
      headers: _headers,
      cancelToken: cancelToken,
    );
    return value == true || value == 1 || value == 'true';
  }

  @override
  Future<void> setHistoryShadow(
    bool value, {
    CancelToken? cancelToken,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.historyShadowSet,
      parameters: {'switch': value ? 'true' : 'false', 'csrf': csrf},
      cancelToken: cancelToken,
    );
  }

  @override
  Future<void> updateSignature(
    String sign, {
    CancelToken? cancelToken,
  }) async {
    final value = sign.trim();
    if (value.runes.length > 70) {
      throw StateError('个性签名最多 70 字');
    }
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.signUpdate,
      parameters: {'user_sign': value, 'csrf': csrf},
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
}
