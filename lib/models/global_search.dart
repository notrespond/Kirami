/// Search range chosen from the current context or by the user.
enum SearchScope { all, bangumi, ft, vod, live }

extension SearchScopeInfo on SearchScope {
  String get label => switch (this) {
    SearchScope.all => '全部',
    SearchScope.bangumi => '番剧',
    SearchScope.ft => '影视',
    SearchScope.vod => '片源',
    SearchScope.live => '直播',
  };
}

/// Result tabs of the unified search page.
///
/// This is intentionally separate from the legacy `SearchTab` in
/// `search_items.dart`; the old search page keeps compiling untouched.
enum SearchTab { all, video, bangumi, ft, vod, live, up }

extension GlobalSearchTabInfo on SearchTab {
  String get label => switch (this) {
    SearchTab.all => '综合',
    SearchTab.video => '视频',
    SearchTab.bangumi => '番剧',
    SearchTab.ft => '影视',
    SearchTab.vod => '片源直搜',
    SearchTab.live => '直播',
    SearchTab.up => 'UP主',
  };
}

/// Recommended range when the user has not manually locked a scope.
SearchScope defaultSearchScopeFor(String location) {
  if (location.startsWith('/anime') || location.startsWith('/bangumi')) {
    return SearchScope.bangumi;
  }
  if (location.startsWith('/live')) return SearchScope.live;
  return SearchScope.all;
}

/// Result tab that best matches a chosen range.
SearchTab tabForScope(SearchScope scope) => switch (scope) {
  SearchScope.all => SearchTab.all,
  SearchScope.bangumi => SearchTab.bangumi,
  SearchScope.ft => SearchTab.ft,
  SearchScope.vod => SearchTab.vod,
  SearchScope.live => SearchTab.live,
};
