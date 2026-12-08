String formatUpdateBytes(int bytes) {
  if (bytes <= 0) return '0.0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb < 0.1) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${mb.toStringAsFixed(1)} MB';
}

String formatUpdateSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 KB/s';
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
}

String formatUpdateEta(int? seconds) {
  if (seconds == null || seconds <= 0) return '--';
  if (seconds < 60) return '剩余 ${seconds}s';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '剩余 $minutes 分 ${rest.toString().padLeft(2, '0')} 秒';
}

String updateSourceLabel(String source) => switch (source) {
  'primary' => '主源',
  'fallback' => '备用源',
  'cache' => '本地已验证缓存',
  _ => '',
};
