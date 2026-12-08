enum HomeChannel {
  recommend,
  hot,
  bangumi,
  douga,
  game,
  tech,
  knowledge,
  music,
  life,
  film,
}

extension HomeChannelInfo on HomeChannel {
  String get label => switch (this) {
    HomeChannel.recommend => '推荐',
    HomeChannel.hot => '热门',
    HomeChannel.bangumi => '番剧',
    HomeChannel.douga => '动画',
    HomeChannel.game => '游戏',
    HomeChannel.tech => '科技数码',
    HomeChannel.knowledge => '知识',
    HomeChannel.music => '音乐',
    HomeChannel.life => '生活',
    HomeChannel.film => '影视',
  };

  int? get rid => switch (this) {
    HomeChannel.douga => 1,
    HomeChannel.game => 4,
    HomeChannel.tech => 188,
    HomeChannel.knowledge => 36,
    HomeChannel.music => 3,
    HomeChannel.life => 160,
    HomeChannel.film => 181,
    _ => null,
  };

  bool get isRegion => rid != null;

  bool get usesBento =>
      this == HomeChannel.recommend || this == HomeChannel.hot || isRegion;
}

enum RegionSort { popular, latest }

extension RegionSortInfo on RegionSort {
  String get label => switch (this) {
    RegionSort.popular => '近期热门',
    RegionSort.latest => '最新投稿',
  };
}

enum BangumiFilter { all, bangumi, guochuang }

extension BangumiFilterInfo on BangumiFilter {
  String get label => switch (this) {
    BangumiFilter.all => '全部',
    BangumiFilter.bangumi => '番剧',
    BangumiFilter.guochuang => '国创',
  };
}

enum BangumiSchedule {
  all,
  monday,
  tuesday,
  wednesday,
  thursday,
  friday,
  saturday,
  sunday,
}

extension BangumiScheduleInfo on BangumiSchedule {
  String get label => switch (this) {
    BangumiSchedule.all => '全部热播',
    BangumiSchedule.monday => '周一',
    BangumiSchedule.tuesday => '周二',
    BangumiSchedule.wednesday => '周三',
    BangumiSchedule.thursday => '周四',
    BangumiSchedule.friday => '周五',
    BangumiSchedule.saturday => '周六',
    BangumiSchedule.sunday => '周日',
  };

  int? get dayOfWeek => switch (this) {
    BangumiSchedule.all => null,
    BangumiSchedule.monday => 1,
    BangumiSchedule.tuesday => 2,
    BangumiSchedule.wednesday => 3,
    BangumiSchedule.thursday => 4,
    BangumiSchedule.friday => 5,
    BangumiSchedule.saturday => 6,
    BangumiSchedule.sunday => 7,
  };
}
