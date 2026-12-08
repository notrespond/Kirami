import 'dart:typed_data';

class DanmakuVideoShot {
  const DanmakuVideoShot({
    required this.imageUrls,
    required this.imageBytes,
    required this.indexes,
    required this.columns,
    required this.rows,
    required this.frameWidth,
    required this.frameHeight,
  });

  final List<String> imageUrls;
  final List<Uint8List> imageBytes;
  final List<int> indexes;
  final int columns;
  final int rows;
  final int frameWidth;
  final int frameHeight;

  bool get isEmpty => imageUrls.isEmpty || indexes.isEmpty;

  int? ordinalFor(Duration position) {
    if (indexes.isEmpty) return null;
    final seconds = position.inMilliseconds / 1000;
    var low = 0;
    var high = indexes.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (indexes[middle] < seconds) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return 0;
    if (low >= indexes.length) return indexes.length - 1;
    final before = (indexes[low - 1] - seconds).abs();
    final after = (indexes[low] - seconds).abs();
    return before <= after ? low - 1 : low;
  }

  ShotFrame? frameAt(Duration position) {
    final ordinal = ordinalFor(position);
    if (ordinal == null) return null;
    final perImage = indexes.length ~/ imageUrls.length;
    if (perImage <= 0) return null;
    final imageIndex = (ordinal ~/ perImage).clamp(0, imageUrls.length - 1);
    final within = ordinal % perImage;
    final columns = this.columns <= 0 ? 1 : this.columns;
    final rows = this.rows <= 0 ? 1 : this.rows;
    if (within >= columns * rows) return null;
    return ShotFrame(
      imageBytes: imageBytes[imageIndex],
      column: within % columns,
      row: within ~/ columns,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      spriteWidth: columns * frameWidth,
      spriteHeight: rows * frameHeight,
      time: Duration(seconds: indexes[ordinal]),
    );
  }
}

class ShotFrame {
  const ShotFrame({
    required this.imageBytes,
    required this.column,
    required this.row,
    required this.frameWidth,
    required this.frameHeight,
    required this.spriteWidth,
    required this.spriteHeight,
    required this.time,
  });

  final Uint8List imageBytes;
  final int column;
  final int row;
  final int frameWidth;
  final int frameHeight;
  final int spriteWidth;
  final int spriteHeight;
  final Duration time;
}
