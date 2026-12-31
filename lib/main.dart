// Starts the app and picks which one it is: the web client or the Android app. Everything they share is in shared/.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:flutter_web_plugins/url_strategy.dart';

import 'android/notices.dart';
import 'android/shell.dart';
import 'core/api.dart';
import 'core/device.dart' show browserBack;
import 'core/incoming.dart';
import 'core/servers.dart';
import 'core/settings.dart';
import 'shared/discover.dart';
import 'shared/download_details.dart';
import 'shared/focus_ring.dart';
import 'shared/pair.dart';
import 'shared/settings_screen.dart';
import 'shared/theme.dart';
import 'shared/ui.dart';
import 'shared/updates.dart';
import 'shared/window.dart';
import 'state/downloads.dart';
import 'state/files.dart';
import 'state/media.dart';
import 'state/phone.dart';
import 'state/place.dart';
import 'web/history.dart';
import 'web/shell.dart';
import 'web/shortcuts.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy(); // /files/Series instead of /#/files/Series
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics(); // screen readers (and browser automation) on web

  await AppSettings.instance.load();
  final servers = Servers();
  await servers.load();
  await listenForShared();
  runApp(App(servers: servers));
  if (!kIsWeb) Phone.instance.start(servers).ignore(); // whatever is wrong with the phone's storage: the app opens
}

class App extends StatefulWidget {
  final Servers servers;
  final VoidCallback back; // the browser's Back button; tests bring their own
  const App({super.key, required this.servers, this.back = browserBack});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  late final _pages = _Pages(widget.servers, widget.back);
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
    if (s == null) return;
    AppSettings.instance.forgetServer(s.url);
    Phone.instance.forget(s.url);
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
            child: FocusRing(child: child!),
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

/// The pages for the [Place]: the sign-in page, or the app with what opens as a page of its own above it.
class _Pages extends RouterDelegate<List<String>> with ChangeNotifier, PopNavigatorRouterDelegateMixin<List<String>> {
  final Servers servers;
  final place = Place();
  final BrowserHistory history;
  late final _open = OpenAbove(history.opened);
  late String _who = _signedInTo;
  LocalKey? _above;
  Downloads? _downloads; // of who is signed in, like the two below
  Files? _files;
  Media? _media;

  _Pages(this.servers, VoidCallback back) : history = BrowserHistory(back) {
    _follow();
    if (!kIsWeb) Phone.instance.onSaved = (x) => saved(place, x);
    place.addListener(notifyListeners);
    servers.addListener(_changed);
    Api.refused.addListener(_changed);
  }

  @override
  void dispose() {
    servers.removeListener(_changed);
    Api.refused.removeListener(_changed);
    _drop();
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
    _follow();
    notifyListeners();
  }

  void _follow() {
    final s = _signedInTo.isEmpty ? null : servers.current, had = _downloads?.server;
    if (had?.url == s?.url && had?.token == s?.token) return;
    _drop();
    if (s == null) return;
    final d = _downloads = Downloads(s);
    if (!kIsWeb) d.onReady = (x) => ready(place, x);
    d.start();
    _files = Files(d, place)..start();
    _media = Media(d, place)..start();
  }

  void _drop() {
    _files?.dispose();
    _media?.dispose();
    _downloads?.dispose();
    _downloads = null;
    _files = null;
    _media = null;
  }

  @override
  List<String> get currentConfiguration => place.at;

  @override
  Future<void> setNewRoutePath(List<String> to) async {
    final same = listEquals(to, place.at), nav = navigatorKey.currentState;
    if (history.moved(samePlace: same, open: _open.count > 0)) return;
    if (_open.count > 0 && nav != null) {
      // Back while a video or a sheet is open closes that, and the page stays. A jump elsewhere closes everything.
      if (!same) {
        nav.popUntil((r) => r.settings is Page);
      } else {
        await nav.maybePop();
        if (_open.count > 0) history.opened(); // something is still open: the next Back is for that
      }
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
            ['downloads', final id, ...] when !WindowSize.of(context).expanded => DownloadPage(
              downloads: _downloads!,
              place: place,
              id: id,
            ),
            ['discover', final type, final id, ...] => TitleScreen(server: s!, type: type, id: id),
            _ => null,
          };
    _above = above == null ? null : ValueKey(place.at.join('/'));
    final pages = Navigator(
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
              child: kIsWeb
                  ? WebShell(servers: servers, place: place, downloads: _downloads!, files: _files!, media: _media!)
                  : AndroidShell(
                      servers: servers,
                      place: place,
                      downloads: _downloads!,
                      files: _files!,
                      media: _media!,
                    ),
            ),
          ),
        if (above != null) MaterialPage(key: _above, child: above),
      ],
    );
    if (!kIsWeb) return pages;
    // The browser's tab says how far the downloads are.
    return ListenableBuilder(
      listenable: Listenable.merge([_downloads]),
      builder: (context, child) =>
          Title(title: _downloads?.title ?? 'GetALoad', color: Theme.of(context).colorScheme.primary, child: child!),
      child: WebShortcuts(navigator: navigatorKey, place: place, files: _files, child: pages),
    );
  }
}
