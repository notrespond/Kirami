/// Bilibili BV/AV conversion (2023+ base58 algorithm).
///
/// Source: bilibili-API-collect `docs/misc/bvid_desc.md`. The algorithm is
/// reversible; [resolveBvidAid] refuses a result that does not round-trip, so a
/// malformed or unknown BV id can never delete an unrelated video.
const _alphabet =
    'FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf';
const _xorCode = 23442827791579;
const _maskCode = 2251799813685247; // 2^51 - 1
const _maxAid = 2251799813685248; // 2^51
const _base = 58;

/// Converts a valid 12-character BV id to its numeric AV id, or 0.
int bvidToAid(String bvid) {
  if (bvid.length != 12 || !bvid.startsWith('BV1')) return 0;
  final bytes = bvid.split('');
  final third = bytes[3];
  bytes[3] = bytes[9];
  bytes[9] = third;
  final fourth = bytes[4];
  bytes[4] = bytes[7];
  bytes[7] = fourth;
  var value = 0;
  for (var index = 3; index < bytes.length; index++) {
    final digit = _alphabet.indexOf(bytes[index]);
    if (digit < 0) return 0;
    value = value * _base + digit;
  }
  final aid = (value & _maskCode) ^ _xorCode;
  return aid > 0 ? aid : 0;
}

/// Converts a numeric AV id to its BV id, or ''. Used to verify conversions.
String aidToBvid(int aid) {
  if (aid <= 0 || aid >= _maxAid) return '';
  final bytes = 'BV1000000000'.split('');
  var value = (_maxAid | aid) ^ _xorCode;
  for (var index = bytes.length - 1; index >= 3; index--) {
    bytes[index] = _alphabet[value % _base];
    value ~/= _base;
  }
  final third = bytes[3];
  bytes[3] = bytes[9];
  bytes[9] = third;
  final fourth = bytes[4];
  bytes[4] = bytes[7];
  bytes[7] = fourth;
  return bytes.join();
}

/// Resolves a BV id to an AV id only when the conversion round-trips exactly.
int resolveBvidAid(String bvid) {
  final aid = bvidToAid(bvid);
  if (aid <= 0) return 0;
  return aidToBvid(aid) == bvid ? aid : 0;
}
