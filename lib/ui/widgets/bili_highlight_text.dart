import 'package:flutter/material.dart';

/// Bilibili search returns titles/unames with `<em class="keyword">` markers
/// and HTML entities. Decode the entities first, then turn only the `<em>`
/// ranges into highlighted spans; never render raw markup.
class BiliHighlightText extends StatelessWidget {
  const BiliHighlightText(
    this.text, {
    super.key,
    this.style,
    this.highlightStyle,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.textAlign,
    this.softWrap = true,
  });

  final String text;
  final TextStyle? style;
  final TextStyle? highlightStyle;
  final int? maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;
  final bool softWrap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highlight =
        highlightStyle ??
        TextStyle(color: colors.primary, fontWeight: FontWeight.w500);
    return Text.rich(
      TextSpan(children: buildSearchSpans(text, highlight)),
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      softWrap: softWrap,
    );
  }
}

List<TextSpan> buildSearchSpans(String raw, TextStyle highlightStyle) {
  final spans = <TextSpan>[];
  final pattern = RegExp(
    r'<em\b[^>]*>(.*?)</em\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  var start = 0;
  for (final match in pattern.allMatches(raw)) {
    if (match.start > start) {
      final plain = _clean(raw.substring(start, match.start));
      if (plain.isNotEmpty) spans.add(TextSpan(text: plain));
    }
    final marked = _clean(match.group(1) ?? '');
    if (marked.isNotEmpty) {
      spans.add(TextSpan(text: marked, style: highlightStyle));
    }
    start = match.end;
  }
  if (start < raw.length) {
    final plain = _clean(raw.substring(start));
    if (plain.isNotEmpty) spans.add(TextSpan(text: plain));
  }
  if (spans.isEmpty) spans.add(TextSpan(text: _clean(raw)));
  return spans;
}

String _clean(String value) {
  final withoutTags = value.replaceAll(RegExp(r'<[^>]*>'), '');
  return decodeHtmlEntities(withoutTags);
}

String decodeHtmlEntities(String value) {
  var text = value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');
  text = text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
    final code = int.tryParse(match.group(1)!, radix: 16);
    return code == null ? match.group(0)! : String.fromCharCode(code);
  });
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
    final code = int.tryParse(match.group(1)!);
    return code == null ? match.group(0)! : String.fromCharCode(code);
  });
  return text;
}
