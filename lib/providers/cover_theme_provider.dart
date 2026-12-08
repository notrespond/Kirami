import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';

import '../core/constants/api_constants.dart';

class CoverThemeState {
  const CoverThemeState({this.tint, this.owner});

  final Color? tint;
  final String? owner;
}

final coverThemeProvider =
    NotifierProvider<CoverThemeController, CoverThemeState>(
      CoverThemeController.new,
    );

class CoverThemeController extends Notifier<CoverThemeState> {
  final Map<String, Color> _cache = {};
  String? _owner;
  String? _url;

  @override
  CoverThemeState build() => const CoverThemeState();

  void applyCover({required String owner, required String? url}) {
    final source = url?.trim() ?? '';
    if (source.isEmpty) {
      clear(owner);
      return;
    }
    if (_owner == owner && _url == source) return;
    _owner = owner;
    _url = source;
    final cached = _cache[source];
    if (cached != null) {
      state = CoverThemeState(tint: cached, owner: owner);
      return;
    }
    state = CoverThemeState(owner: owner);
    _extract(source, owner);
  }

  void clear(String owner) {
    if (_owner != owner) return;
    _owner = null;
    _url = null;
    state = const CoverThemeState();
  }

  Future<void> _extract(String url, String owner) async {
    try {
      final palette = await PaletteGenerator.fromImageProvider(
        ResizeImage(
          NetworkImage(url, headers: ApiConstants.imageHeaders),
          width: 48,
          height: 27,
          allowUpscaling: false,
        ),
        size: const Size(48, 27),
        maximumColorCount: 8,
      );
      final color =
          palette.vibrantColor?.color ??
          palette.dominantColor?.color ??
          palette.mutedColor?.color;
      if (color == null || _owner != owner || _url != url) return;
      if (_cache.length > 64) _cache.clear();
      _cache[url] = color;
      state = CoverThemeState(tint: color, owner: owner);
    } catch (_) {
      // A cover that cannot be decoded keeps the selected palette.
    }
  }
}
