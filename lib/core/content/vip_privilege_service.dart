import 'package:dio/dio.dart';

import '../../models/vip_privilege.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';

abstract interface class VipPrivilegeService {
  /// `GET /x/vip/privilege/my` — current coupon/card state for the session.
  Future<VipPrivilegeSnapshot> status({CancelToken? cancelToken});

  /// `POST /x/vip/privilege/receive` for the specified privilege [type].
  Future<void> receive(int type, {CancelToken? cancelToken});

  /// `POST /x/vip/privilege/receive` with `type=1` (B币券).
  Future<void> receiveBcoin({CancelToken? cancelToken});
}

class BiliVipPrivilegeService implements VipPrivilegeService {
  BiliVipPrivilegeService(this.client);

  final BiliDioClient client;

  @override
  Future<VipPrivilegeSnapshot> status({CancelToken? cancelToken}) async {
    final data = await client.getData(
      ApiConstants.vipPrivilegeMy,
      cancelToken: cancelToken,
    );
    return VipPrivilegeSnapshot.fromJson(data);
  }

  @override
  Future<void> receive(int type, {CancelToken? cancelToken}) async {
    final csrf = await client.cookies.read('bili_jct');
    if (csrf == null || csrf.isEmpty) {
      throw StateError('请先登录后再领取');
    }
    await client.postForm(
      ApiConstants.vipPrivilegeReceive,
      parameters: {'type': type, 'csrf': csrf},
      cancelToken: cancelToken,
    );
  }

  @override
  Future<void> receiveBcoin({CancelToken? cancelToken}) =>
      receive(1, cancelToken: cancelToken);
}
