/// Normalizes the different Bilibili IP texts into a bare region name.
///
/// Live/profile payloads return values such as `IP属地：辽宁`; older call sites
/// add their own label, so the prefix and surrounding whitespace are removed.
String normalizeIpLocation(Object? value) {
  var text = value?.toString().trim() ?? '';
  if (text.isEmpty) return '';
  for (final prefix in const [
    'IP属地：',
    'IP属地:',
    'IP 属地：',
    'IP 属地:',
  ]) {
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
      break;
    }
  }
  return text;
}
