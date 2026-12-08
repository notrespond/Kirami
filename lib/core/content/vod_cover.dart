/// Normalizes a third-party VOD cover URL.
///
/// CMS responses often return protocol-relative, root-relative or bare
/// relative paths. Resolution against the source origin prevents the image
/// loader from receiving an unusable string and showing a gray block.
String resolveVodCoverUrl(String? rawPic, String? sourceBaseUrl) {
  var pic = (rawPic ?? '').trim();
  if (pic.isEmpty) return '';
  pic = pic.replaceAll(r'\/', '/');
  if (pic.startsWith('//')) return 'https:$pic';

  final parsed = Uri.tryParse(pic);
  if (parsed != null && parsed.hasScheme) {
    if (parsed.scheme == 'http' || parsed.scheme == 'https') return pic;
    return pic;
  }

  final base = (sourceBaseUrl ?? '').trim();
  if (base.isEmpty) return pic;
  final baseUri = Uri.tryParse(base);
  if (baseUri == null ||
      !baseUri.hasScheme ||
      (baseUri.scheme != 'http' && baseUri.scheme != 'https')) {
    return pic;
  }
  try {
    return baseUri.resolve(pic).toString();
  } catch (_) {
    return pic;
  }
}

/// Origin (`https://host`) of a source, used for a forgiving image Referer.
String? vodSourceOrigin(String? sourceBaseUrl) {
  final base = (sourceBaseUrl ?? '').trim();
  if (base.isEmpty) return null;
  final uri = Uri.tryParse(base);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  return uri.origin;
}
