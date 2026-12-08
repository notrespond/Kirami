import 'package:bilipure/core/content/bili_home_service.dart';
import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/home_channel.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/models/video_summary.dart';

import 'fake_content_service.dart';

class FakeHomeService implements HomeService {
  FakeHomeService({
    List<VideoSummary>? videos,
    List<BangumiPosterItem>? posters,
    List<FollowedBangumi>? followed,
    this.hasMore = false,
  }) : videos = videos ?? [sampleFeedVideo],
       posters = posters ?? [samplePoster],
       followed = followed ?? const [];

  final List<VideoSummary> videos;
  final List<BangumiPosterItem> posters;
  final List<FollowedBangumi> followed;
  final bool hasMore;

  int recommendCalls = 0;
  int popularCalls = 0;
  final List<int> regionPopularCalls = [];
  final List<int> regionPopularPages = [];
  final List<int> regionLatestCalls = [];
  final List<int> regionLatestPages = [];
  final List<String> seasonCalls = [];
  final List<String> timelineCalls = [];
  int followCalls = 0;

  @override
  Future<PagedItems<VideoSummary>> recommend({int freshIndex = 1}) async {
    recommendCalls++;
    return PagedItems(items: videos, page: freshIndex, hasMore: hasMore);
  }

  @override
  Future<PagedItems<VideoSummary>> popular({int page = 1}) async {
    popularCalls++;
    return PagedItems(items: videos, page: page, hasMore: hasMore);
  }

  @override
  Future<PagedItems<VideoSummary>> regionPopular(
    int rid, {
    int page = 1,
  }) async {
    regionPopularCalls.add(rid);
    regionPopularPages.add(page);
    return PagedItems(items: videos, page: page, hasMore: false);
  }

  @override
  Future<PagedItems<VideoSummary>> regionLatest(int rid, {int page = 1}) async {
    regionLatestCalls.add(rid);
    regionLatestPages.add(page);
    return PagedItems(items: videos, page: page, hasMore: hasMore);
  }

  @override
  Future<BangumiShelfData> bangumiSeason(
    BangumiFilter filter, {
    int page = 1,
  }) async {
    seasonCalls.add(filter.name);
    return BangumiShelfData(items: posters, page: page, hasMore: false);
  }

  @override
  Future<List<BangumiTimelineDay>> bangumiTimeline(BangumiFilter filter) async {
    timelineCalls.add(filter.name);
    return const [];
  }

  @override
  Future<PagedItems<FollowedBangumi>> followedBangumi({
    required int mid,
    int page = 1,
  }) async {
    followCalls++;
    return PagedItems(items: followed, page: page, hasMore: false);
  }
}

const samplePoster = BangumiPosterItem(
  seasonId: 123,
  seasonType: 1,
  title: 'Sample poster',
  coverUrl: '',
  episodesText: '全12话',
  url: 'https://www.bilibili.com/bangumi/play/ss123',
  score: 9.6,
  playCount: 120000000,
);
