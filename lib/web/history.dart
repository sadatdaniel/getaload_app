// The browser's history, so that Back does what people expect from a website.
import 'package:flutter/widgets.dart';

/// Only the person's own steps add to the history: an address that came from the browser (typed, or by Back) is
/// confirmed in its place. Otherwise "/" would become "/downloads" as a new step, and Back never get out.
///
/// Something open above the page (a sheet, a menu, a video) gets a step of its own with the same address, so Back closes
/// it instead of leaving. If it is closed in another way, that step is left over: the next move takes its place, and
/// Back skips it.
class BrowserHistory extends PlatformRouteInformationProvider {
  final VoidCallback goBack; // the browser's Back button
  bool _byBrowser = true; // the address the page was opened with
  bool _extra = false; // the newest step is one for something open above the page

  BrowserHistory(this.goBack)
    : super(
        initialRouteInformation: RouteInformation(
          uri: Uri.parse(WidgetsBinding.instance.platformDispatcher.defaultRouteName),
        ),
      );

  void opened() {
    if (_extra) return;
    _extra = true;
    super.routerReportsNewRouteInformation(value, type: RouteInformationReportingType.navigate);
  }

  /// The browser went back (or anywhere) by itself. True when it only left the extra step of something already closed:
  /// then it is sent one further.
  bool moved({required bool samePlace, required bool open}) {
    final leftOver = _extra && samePlace && !open;
    _extra = false;
    if (leftOver) goBack();
    return leftOver;
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    _byBrowser = true;
    return super.didPushRouteInformation(routeInformation);
  }

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    final moves = routeInformation.uri.path != value.uri.path;
    super.routerReportsNewRouteInformation(
      routeInformation,
      type: _byBrowser || moves && _extra ? RouteInformationReportingType.neglect : type,
    );
    _byBrowser = false;
    if (moves) _extra = false;
  }
}

/// Counts what is open above the pages: dialogs, menus, the player.
class OpenAbove extends NavigatorObserver {
  final VoidCallback onOpen;
  OpenAbove(this.onOpen);
  int count = 0;

  void _add(Route? r, int by) => r != null && r.settings is! Page ? count += by : null;
  @override
  void didPush(Route route, Route? previousRoute) {
    _add(route, 1);
    if (route.settings is! Page) onOpen();
  }

  @override
  void didPop(Route route, Route? previousRoute) => _add(route, -1);
  @override
  void didRemove(Route route, Route? previousRoute) => _add(route, -1);
  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    _add(oldRoute, -1);
    _add(newRoute, 1);
  }
}
