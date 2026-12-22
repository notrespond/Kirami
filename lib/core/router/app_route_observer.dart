import 'package:flutter/widgets.dart';

/// Tracks page-route visibility for widgets that must pause or restore
/// expensive work (such as the video player) when another page is pushed on
/// top of them.
final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
