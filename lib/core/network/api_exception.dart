class BiliApiException implements Exception {
  const BiliApiException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'BiliApiException($code): $message';
}
