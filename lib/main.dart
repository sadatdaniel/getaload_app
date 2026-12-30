// Starts the app and picks which one it is: the web client or the Android app. Everything they share is in shared/.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'android/shell.dart';
import 'core/api.dart';
import 'core/incoming.dart';
import 'core/servers.dart';
import 'core/settings.dart';
import 'shared/discover.dart';
import 'shared/pair.dart';
import 'shared/settings_screen.dart';
import 'shared/theme.dart';
import 'shared/ui.dart';
import 'shared/updates.dart';
import 'shared/window.dart';
import 'state/place.dart';
import 'web/shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy(); // /files/Series instead of /#/files/Series
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics(); // screen readers (and browser automation) on web
  // Right click shows our own menus only, not the browser's.
  if (kIsWeb) BrowserContextMenu.disableContextMenu();
  await AppSettings.instance.load();
  final servers = Servers();
  await servers.load();
  await listenForShared();
  runApp(App(servers: servers));
}

class App extends StatefulWidget {
  final Servers servers;
  const App({super.key, required this.servers});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  late final _pages = _Pages(widget.servers);
  late final _router = RouterConfig<List<String>>(
    routerDelegate: _pages,
    routeInformationParser: _Addresses(),
    routeInformationProvider: _pages.history,
    backButtonDispatcher: RootBackButtonDispatcher(),
  );

  @override
  void initState() {
    super.initState();
    watchPresses();
    Api.refused.addListener(_refused);
  }

  @override
  void dispose() {
    Api.refused.removeListener(_refused);
    _pages.dispose();
    super.dispose();
  }

  // Signed out from another device: what the person left here goes too. The token stays until someone signs in, in case
  // it was a mistake (some proxies answer 401 as well): loading the app again tries it once more.
  void _refused() {
    final s = widget.servers.list.where((s) => s.token == Api.refused.value).firstOrNull;
    if (s != null) AppSettings.instance.forgetServer(s.url);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (_, _) => MaterialApp.router(
        title: 'GetALoad',
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        themeMode: {'dark': ThemeMode.dark, 'system': ThemeMode.system}[s.theme] ?? ThemeMode.light,
        // Messages: full width on phones, at most 400 px at the bottom left on anything wider.
        builder: (c, child) {
          final t = Theme.of(c), size = WindowSize.of(c);
          return Theme(
            data: t.copyWith(
              snackBarTheme: t.snackBarTheme.copyWith(
                insetPadding: EdgeInsets.fromLTRB(16, 5, size.compact ? 16 : size.width - 416, 16),
              ),
            ),
            child: child!,
          );
        },
        routerConfig: _router,
      ),
    );
  }
}

class _Addresses extends RouteInformationParser<List<String>> {
  @override
  Future<List<String>> parseRouteInformation(RouteInformation info) => SynchronousFuture(Place.parse(info.uri));
  @override
  RouteInformation restoreRouteInformation(List<String> at) => RouteInformation(uri: Place.address(at));
}

/// The browser's history. Only the person's own steps add to it: an address that came from the browser (typed, or by
/// Back) is confirmed in its place. Otherwise "/" would become "/downloads" as a new step, and Back never get out.
class _History extends PlatformRouteInformationProvider {
  bool byBrowser = true; // the address the page was opened with

  _History()
    : super(
        initialRouteInformation: RouteInformation(
          uri: Uri.parse(WidgetsBinding.instance.platformDispatcher.defaultRouteName),
        ),
      );

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    byBrowser = true;
    return super.didPushRouteInformation(routeInformation);
  }

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    super.routerReportsNewRouteInformation(
      routeInformation,
      type: byBrowser ? RouteInformationReportingType.neglect : type,
    );
    byBrowser = false;
  }
}

/// The pages for the [Place]: the sign-in page, or the app with what opens as a page of its own above it.
class _Pages extends RouterDelegate<List<String>> with ChangeNotifier, PopNavigatorRouterDelegateMixin<List<String>> {
  final Servers servers;
  final place = Place();
  final _open = _OpenAbove();
  final history = _History();
  late String _who = _signedInTo;
  LocalKey? _above;

  _Pages(this.servers) {
    place.addListener(notifyListeners);
    servers.addListener(_changed);
    Api.refused.addListener(_changed);
  }

  @override
  void dispose() {
    servers.removeListener(_changed);
    Api.refused.removeListener(_changed);
    place.dispose();
    super.dispose();
  }

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  String get _signedInTo {
    final s = servers.current;
    return s == null || s.token.isEmpty || s.token == Api.refused.value ? '' : s.url;
  }

  // Signed out, or another server: the place names the folders of who was here.
  void _changed() {
    final now = _signedInTo;
    if (_who.isNotEmpty && now != _who) place.forget();
    _who = now;
    notifyListeners();
  }

  @override
  List<String> get currentConfiguration => place.at;

  @override
  Future<void> setNewRoutePath(List<String> to) async {
    // The browser's Back while a video or a dialog is open closes that. The page stays, and with it its address.
    if (_open.count > 0) {
      history.byBrowser = false; // the browser already left the address: it gets it back as a new step
      await navigatorKey.currentState!.maybePop();
      return notifyListeners();
    }
    place.go(to);
  }

  @override
  Widget build(BuildContext context) {
    final s = servers.current;
    final Widget? above = _signedInTo.isEmpty
        ? null
        : switch (place.at) {
            // Wide windows show the topic beside the list.
            ['settings', final topic, ...] when !WindowSize.of(context).expanded => SettingsPage(
              servers: servers,
              server: s!,
              topic: topic,
            ),
            ['discover', final type, final id, ...] => TitleScreen(server: s!, type: type, id: id),
            _ => null,
          };
    _above = above == null ? null : ValueKey(place.at.join('/'));
    return Navigator(
      key: navigatorKey,
      observers: [_open],
      onDidRemovePage: (page) => page.key == _above ? place.back() : null, // left with Back or its arrow
      pages: [
        if (_signedInTo.isEmpty)
          MaterialPage(
            key: ValueKey('sign in ${s?.url}'),
            child: AddServerScreen(
              servers: servers,
              first: true,
              initialUrl: s?.url,
              refused: s != null && s.token.isNotEmpty,
            ),
          )
        else
          MaterialPage(
            key: ValueKey('home ${s!.url}'),
            child: UpdateGate(
              server: s,
              child: kIsWeb ? WebShell(servers: servers, place: place) : AndroidShell(servers: servers, place: place),
            ),
          ),
        if (above != null) MaterialPage(key: _above, child: above),
      ],
    );
  }
}

/// Counts what is open above the pages: dialogs, menus, the player.
class _OpenAbove extends NavigatorObserver {
  int count = 0;
  void _add(Route? r, int by) => r != null && r.settings is! Page ? count += by : null;
  @override
  void didPush(Route route, Route? previousRoute) => _add(route, 1);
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
