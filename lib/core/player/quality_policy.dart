/// Shared quality-tier policy for the point-on-demand and live players.
///
/// The first playback of an account requests the highest tier the account can
/// normally access; the API returns the highest quality actually available for
/// that video/room. User choices are remembered separately by the settings
/// model and only fall back to the tier once when the remembered qn is not
/// honored.
abstract final class PlayerQualityPolicy {
  static int videoTierQn({required bool vip}) => vip ? 127 : 80;

  static int liveTierQn({required bool vip}) => vip ? 30000 : 10000;

  static int videoInitialQn({required int? remembered, required bool vip}) =>
      remembered ?? videoTierQn(vip: vip);

  static int liveInitialQn({required int? remembered, required bool vip}) =>
      remembered ?? liveTierQn(vip: vip);

  /// True when the remembered qn was not honored and a single retry at the
  /// account tier could still produce the highest available quality.
  static bool needsTierFallback({
    required int? rememberedQn,
    required int requestedQn,
    required int actualQn,
    required int tierQn,
  }) {
    if (rememberedQn == null) return false;
    if (rememberedQn == actualQn) return false;
    if (tierQn == requestedQn) return false;
    return true;
  }
}
