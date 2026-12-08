import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../utils/first_frame_profiler.dart';
import '../constants/api_constants.dart';
import 'api_exception.dart';
import 'cookie_service.dart';
import 'wbi_signer.dart';

class BiliDioClient {
  BiliDioClient({required this.cookies, HttpClientAdapter? adapter}) {
    dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 15),
        headers: ApiConstants.headers,
        responseType: ResponseType.json,
      ),
    );
    if (adapter != null) dio.httpClientAdapter = adapter;
    dio.interceptors.add(CookieManager(cookies.jar));
    signer = WbiSigner(loadKeys: _loadWbiKeys);
  }

  final CookieService cookies;
  late final Dio dio;
  late final WbiSigner signer;
  Future<void>? _initializing;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    if (_initializing != null) return _initializing!;
    final pending = _initialize();
    _initializing = pending;
    try {
      await pending;
      _initialized = true;
    } finally {
      _initializing = null;
    }
  }

  Future<void> _initialize() async {
    final buvid3 = await cookies.read('buvid3');
    final buvid4 = await cookies.read('buvid4');
    if (buvid3 == null || buvid4 == null) {
      final data = await getData(ApiConstants.fingerprint);
      final fresh3 = data['b_3'];
      final fresh4 = data['b_4'];
      if (buvid3 == null) {
        if (fresh3 is! String || fresh3.isEmpty) {
          throw const FormatException('Fingerprint response has no buvid3');
        }
        await cookies.saveBuvid3(fresh3);
      }
      if (buvid4 == null) {
        if (fresh4 is String && fresh4.isNotEmpty) {
          await cookies.saveBuvid4(fresh4);
        } else {
          debugPrint(
            '[network] fingerprint response has no buvid4; '
            'space requests may hit -352',
          );
        }
      }
    }
    await signer.getKeys();
  }

  Future<WbiKeys> _loadWbiKeys() async {
    return WbiKeys.fromNavigation(await navigation());
  }

  Future<Map<String, dynamic>> navigation({CancelToken? cancelToken}) async {
    final response = await dio.get<Map<String, dynamic>>(
      ApiConstants.navigation,
      cancelToken: cancelToken,
    );
    final body = _body(response.data);
    final code = body['code'];
    // Anonymous nav responses still contain valid WBI keys.
    if (code != 0 && code != -101) throw _apiError(body);
    return _data(body);
  }

  Future<Map<String, dynamic>> getData(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final body = await getEnvelope(
      path,
      parameters: parameters,
      wbi: wbi,
      headers: headers,
      cancelToken: cancelToken,
    );
    return _data(body);
  }

  Future<Object?> getDataValue(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    final body = await getEnvelope(
      path,
      parameters: parameters,
      wbi: wbi,
      headers: headers,
      cancelToken: cancelToken,
    );
    return body['data'];
  }

  Future<Map<String, dynamic>> getEnvelope(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    Map<String, Object?> query = parameters;
    var requestPath = path;
    if (wbi) {
      if (Uri.parse(path).hasQuery) {
        throw ArgumentError('Pass all WBI parameters through parameters');
      }
      await initialize();
      final signed = await signer.sign(parameters);
      // Dio's default query encoder uses '+' for spaces. Keep the exact
      // RFC3986 query used by the signature on the wire as well.
      requestPath = '$path?${WbiSigner.canonicalQuery(signed)}';
      query = const {};
    }
    final profileWatch = FirstFrameProfiler.instance.enabled
        ? (Stopwatch()..start())
        : null;
    final response = await dio.get<Map<String, dynamic>>(
      requestPath,
      queryParameters: query,
      options: headers == null ? null : Options(headers: headers),
      cancelToken: cancelToken,
    );
    if (profileWatch != null) {
      profileWatch.stop();
      FirstFrameProfiler.instance.recordHttp(
        path,
        bytes: int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        ),
        totalMs: profileWatch.elapsedMilliseconds,
      );
    }
    final body = _body(response.data);
    if (body['code'] != 0) throw _apiError(body);
    return body;
  }

  Future<Map<String, dynamic>> postForm(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    var requestPath = path;
    if (wbi) {
      await initialize();
      final signed = await signer.sign(parameters);
      requestPath = '$path?${WbiSigner.canonicalQuery(signed)}';
    }
    final response = await dio.post<Map<String, dynamic>>(
      requestPath,
      data: parameters,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: headers,
      ),
      cancelToken: cancelToken,
    );
    final body = _body(response.data);
    if (body['code'] != 0) throw _apiError(body);
    return body;
  }

  Future<Map<String, String>> streamHeaders(Uri uri) async => {
    ...ApiConstants.headers,
    ...await cookies.headersFor(uri),
  };

  static Map<String, dynamic> _body(Map<String, dynamic>? body) {
    if (body == null || body['code'] is! int) {
      throw const FormatException('Invalid Bilibili response envelope');
    }
    return body;
  }

  static Map<String, dynamic> _data(Map<String, dynamic> body) {
    final data = body['data'];
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid Bilibili response data');
    }
    return data;
  }

  static BiliApiException _apiError(Map<String, dynamic> body) =>
      BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '请求失败',
      );

  void close() => dio.close(force: true);
}
