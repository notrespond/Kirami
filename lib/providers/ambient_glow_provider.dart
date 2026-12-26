import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';

import '../core/constants/api_constants.dart';

class AmbientGlowState {
  const AmbientGlowState({
    this.tint,
    this.parallax = Offset.zero,
    this.active = false,
  });

  final Color? tint;
  final Offset parallax;
  final bool active;

  AmbientGlowState copyWith({Color? tint, Offset? parallax, bool? active}) =>
      AmbientGlowState(
        tint: tint ?? this.tint,
        parallax: parallax ?? this.parallax,
        active: active ?? this.active,
      );
}

final ambientGlowProvider =
    NotifierProvider<AmbientGlowController, AmbientGlowState>(
      AmbientGlowController.new,
    );

class AmbientGlowController extends Notifier<AmbientGlowState> {
  final Map<String, Color> _cache = {};
  Timer? _extractTimer;
  int _generation = 0;
  bool _hovered = false;

  @override
  AmbientGlowState build() {
    ref.onDispose(() => _extractTimer?.cancel());
    return const AmbientGlowState();
  }

  void hover({String? coverUrl, required Color fallback}) {
    _hovered = true;
    _extractTimer?.cancel();
    final generation = ++_generation;
    final cached = coverUrl == null ? null : _cache[coverUrl];
    state = state.copyWith(tint: cached ?? fallback, active: true);
    if (cached == null && coverUrl != null && coverUrl.isNotEmpty) {
      _extractTimer = Timer(const Duration(milliseconds: 140), () {
        if (!_hovered || generation != _generation) return;
        unawaited(_extract(coverUrl, generation));
      });
    }
  }

  void leave() {
    _hovered = false;
    _extractTimer?.cancel();
    _generation++;
    state = state.copyWith(active: false);
  }

  void setPointer(Offset normalized) {
    state = state.copyWith(
      parallax: Offset(
        normalized.dx.clamp(-1.0, 1.0),
        normalized.dy.clamp(-1.0, 1.0),
      ),
    );
  }

  Future<void> _extract(String coverUrl, int generation) async {
    try {
      final palette = await PaletteGenerator.fromImageProvider(
        ResizeImage(
          NetworkImage(
            _paletteSource(coverUrl),
            headers: ApiConstants.imageHeaders,
          ),
          width: 96,
          height: 96,
          allowUpscaling: false,
        ),
        size: const Size(80, 80),
        maximumColorCount: 8,
      );
      final color =
          palette.vibrantColor?.color ??
          palette.dominantColor?.color ??
          palette.mutedColor?.color;
      if (color == null) return;
      _cache[coverUrl] = color;
      if (!_hovered || generation != _generation) return;
      state = state.copyWith(tint: color);
    } catch (_) {
      // Keep the theme fallback when a cover cannot be decoded.
    }
  }

  @visibleForTesting
  static String paletteSourceUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.host.endsWith('.hdslb.com') || url.contains('@')) {
      return url;
    }
    return '$url@96w.webp';
  }

  String _paletteSource(String url) => paletteSourceUrl(url);
}
