import 'package:bilipure/providers/ambient_glow_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('paletteSourceUrl appends @96w.webp to hdslb cover URLs', () {
    const raw = 'https://i0.hdslb.com/bfs/archive/sample.jpg';
    expect(
      AmbientGlowController.paletteSourceUrl(raw),
      'https://i0.hdslb.com/bfs/archive/sample.jpg@96w.webp',
    );
  });

  test('paletteSourceUrl preserves URLs that already have @ suffix or other hosts', () {
    const sized = 'https://i1.hdslb.com/bfs/archive/sample.jpg@320w.webp';
    const external = 'https://example.com/cover.jpg';
    expect(AmbientGlowController.paletteSourceUrl(sized), sized);
    expect(AmbientGlowController.paletteSourceUrl(external), external);
  });
}
