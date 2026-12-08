import 'player_session.dart';

abstract final class ActivePlayerRegistry {
  static PlayerSession? session;
  static String? lastBvid;
}
