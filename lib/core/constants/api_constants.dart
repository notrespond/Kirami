abstract final class ApiConstants {
  static const baseUrl = 'https://api.bilibili.com';
  static const referer = 'https://www.bilibili.com';
  static const userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/142.0.0.0 Safari/537.36';
  static const headers = {'Referer': referer, 'User-Agent': userAgent};
  static const imageHeaders = {
    'Referer': 'https://www.bilibili.com/',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/126.0.0.0 Safari/537.36',
  };
  static const liveImageHeaders = {
    'Referer': 'https://live.bilibili.com/',
    'User-Agent': userAgent,
  };
  static const fingerprint = '/x/frontend/finger/spi';
  static const navigation = '/x/web-interface/nav';
  static const navStat = '/x/web-interface/nav/stat';
  static const recommendedFeed = '/x/web-interface/wbi/index/top/feed/rcmd';
  static const popular = '/x/web-interface/popular';
  static const regionRanking = '/x/web-interface/ranking/region';
  static const regionRankingV2 = '/x/web-interface/ranking/v2';
  static const regionLatest = '/x/web-interface/dynamic/region';
  static const regionNewest = '/x/web-interface/newlist';
  static const bangumiFollow = '/x/space/bangumi/follow/list';
  static const bangumiSeason = '/pgc/season/index/result';
  static const bangumiTimeline = '/pgc/web/timeline';
  static const bangumiSeasonDetail = '/pgc/view/web/season';
  static const pgcPlayUrl = '/pgc/player/web/v2/playurl';
  static const videoView = '/x/web-interface/view';
  static const archiveRelation = '/x/web-interface/archive/relation';
  static const archiveLike = '/x/web-interface/archive/like';
  static const archiveTriple = '/x/web-interface/archive/like/triple';
  static const coinAdd = '/x/web-interface/coin/add';
  static const favoriteFolders = '/x/v3/fav/folder/created/list';
  static const favoriteFoldersAll = '/x/v3/fav/folder/created/list-all';
  static const favoriteFolderInfo = '/x/v3/fav/folder/info';
  static const favoriteFolderAdd = '/x/v3/fav/folder/add';
  static const favoriteFolderEdit = '/x/v3/fav/folder/edit';
  static const favoriteFolderDel = '/x/v3/fav/folder/del';
  static const favoriteResources = '/x/v3/fav/resource/list';
  static const favoriteDeal = '/x/v3/fav/resource/deal';
  static const favoriteResourceBatchDel = '/x/v3/fav/resource/batch-del';
  static const favoriteResourceClean = '/x/v3/fav/resource/clean';
  static const favoriteFavoured = '/x/v2/fav/video/favoured';
  static const relation = '/x/relation';
  static const relationModify = '/x/relation/modify';
  static const relationFollowings = '/x/relation/followings';
  static const relationFollowingsSearch = '/x/relation/followings/search';
  static const relationFans = '/x/relation/fans';
  static const relationTags = '/x/relation/tags';
  static const relationTag = '/x/relation/tag';
  static const relationTagAddUsers = '/x/relation/tags/addUsers';
  static const spacePrivacy = '/x/space/privacy';
  static const spacePrivacyModify = '/x/space/privacy/modify';
  static const historyShadow = '/x/v2/history/shadow';
  static const historyShadowSet = '/x/v2/history/shadow/set';
  static const historyCursor = '/x/web-interface/history/cursor';
  static const historyHeartbeat = '/x/click-interface/web/heartbeat';
  static const signUpdate = '/x/member/web/sign/update';
  static const bangumiFollowAdd = '/pgc/web/follow/add';
  static const bangumiFollowStatusUpdate = '/pgc/web/follow/status/update';
  static const bangumiFollowDel = '/pgc/web/follow/del';
  static const dynamicCreate = '/x/dynamic/feed/create/dyn';
  static const relatedVideos = '/x/web-interface/archive/related';
  static const relationStat = '/x/relation/stat';
  static const profileCard = '/x/web-interface/card';
  static const zone = '/x/web-interface/zone';
  static const profileAccInfo = '/x/space/wbi/acc/info';
  static const profileVideos = '/x/space/wbi/arc/search';
  static const spaceDynamics = '/x/polymer/web-dynamic/v1/feed/space';
  static const watchLater = '/x/v2/history/toview';
  static const watchLaterAdd = '/x/v2/history/toview/add';
  static const watchLaterDel = '/x/v2/history/toview/del';
  static const watchLaterClear = '/x/v2/history/toview/clear';
  static const playUrl = '/x/player/wbi/playurl';
  static const playerV2 = '/x/player/wbi/v2';
  static const steinEdgeInfo = '/x/stein/edgeinfo_v2';
  static const danmaku = 'https://api.bilibili.com/x/v1/dm/list.so';
  static const danmakuSegment = '/x/v2/dm/wbi/web/seg.so';
  static const searchAll = '/x/web-interface/wbi/search/all/v2';
  static const searchType = '/x/web-interface/wbi/search/type';
  static const replyMain = '/x/v2/reply/wbi/main';
  static const replyReply = '/x/v2/reply/reply';
  static const replyAdd = '/x/v2/reply/add';
  static const replyAction = '/x/v2/reply/action';
  static const replyHate = '/x/v2/reply/hate';
  static const replyReport = '/x/v2/reply/report';
  static const emotePanel = '/x/emote/user/panel/web';
  static const qrGenerate =
      'https://passport.bilibili.com/x/passport-login/web/qrcode/generate';
  static const qrPoll =
      'https://passport.bilibili.com/x/passport-login/web/qrcode/poll';
  static const passportWebKey =
      'https://passport.bilibili.com/x/passport-login/web/key';
  static const passportCaptcha =
      'https://passport.bilibili.com/x/passport-login/captcha';
  static const passportWebLogin =
      'https://passport.bilibili.com/x/passport-login/web/login';
  static const passportSmsSend =
      'https://passport.bilibili.com/x/passport-login/web/sms/send';
  static const passportSmsLogin =
      'https://passport.bilibili.com/x/passport-login/web/login/sms';
  static const passportExchangeCookie =
      'https://passport.bilibili.com/x/passport-login/web/exchange_cookie';
  static const safecenterUserInfo =
      'https://passport.bilibili.com/x/safecenter/user/info';
  static const safecenterSmsSend =
      'https://passport.bilibili.com/x/safecenter/common/sms/send';
  static const safecenterTelVerify =
      'https://passport.bilibili.com/x/safecenter/login/tel/verify';
  static const vipCheckout = 'https://account.bilibili.com/account/big';
  static const vipCenter = 'https://account.bilibili.com/big';
  static const vipPrivilegeMy = '/x/vip/privilege/my';
  static const vipPrivilegeReceive = '/x/vip/privilege/receive';
  static const liveBase = 'https://api.live.bilibili.com';
  static const liveRoomList = '/xlive/web-interface/v1/second/getListByArea';
  static const livePlayInfo = '/xlive/web-room/v2/index/getRoomPlayInfo';
  static const liveDanmakuInfo = '/xlive/web-room/v1/index/getDanmuInfo';
  static const liveRoomInfo = '/xlive/web-room/v1/index/getInfoByRoom';
  static const liveRoomBaseInfo = '/xlive/web-room/v1/index/getRoomBaseInfo';
  static const liveEmoticons =
      '/xlive/web-ucenter/v2/emoticon/GetEmoticons';
  static const liveMsgSend = '/msg/send';
  static const followedLive = '/xlive/web-ucenter/v1/xfetter/GetWebList';
  static const dynamicFeed = '/x/polymer/web-dynamic/v1/feed/all';
  static const dynamicUpdate = '/x/polymer/web-dynamic/v1/feed/all/update';
  static const dynamicUnread =
      'https://api.vc.bilibili.com/dynamic_svr/v1/dynamic_svr/dynamic_num';
  static const dynamicLike = '/x/dynamic/feed/dyn/thumb';
  static const msgUnread = '/x/msgfeed/unread';
  static const msgReply = '/x/msgfeed/reply';
  static const msgAt = '/x/msgfeed/at';
  static const msgLike = '/x/msgfeed/like';
  static const msgSysNotify =
      'https://message.bilibili.com/x/sys-msg/query_user_notify';
  static const whisperUnread =
      'https://api.vc.bilibili.com/session_svr/v1/session_svr/single_unread';
  static const whisperSessions =
      'https://api.vc.bilibili.com/session_svr/v1/session_svr/get_sessions';
  static const whisperFetchMsgs =
      'https://api.vc.bilibili.com/svr_sync/v1/svr_sync/fetch_session_msgs';
  static const whisperUpdateAck =
      'https://api.vc.bilibili.com/session_svr/v1/session_svr/update_ack';
  static const whisperRemoveSession =
      'https://api.vc.bilibili.com/session_svr/v1/session_svr/remove_session';
  static const whisperSendMsg =
      'https://api.vc.bilibili.com/web_im/v1/web_im/send_msg';
  static const whisperUserCards =
      'https://api.vc.bilibili.com/account/v1/user/cards';
}
