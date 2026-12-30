import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'core/api.dart';
import 'shared/discover.dart';
import 'shared/files.dart';
import 'shared/jobs.dart';
import 'shared/library.dart';
import 'shared/pair.dart';
import 'shared/phone.dart';
import 'core/servers.dart';
import 'core/settings.dart';
import 'shared/settings_screen.dart';
import 'core/incoming.dart';
import 'shared/ui.dart';
import 'shared/updates.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  final _nav = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    Api.refused.addListener(_refused);
  }

  @override
  void dispose() {
    Api.refused.removeListener(_refused);
    super.dispose();
  }

  // Signed out from another device: what the person left here goes too. The token stays until someone signs in, in case
  // it was a mistake (some proxies answer 401 as well): loading the app again tries it once more.
  void _refused() {
    final s = widget.servers.list.where((s) => s.token == Api.refused.value).firstOrNull;
    if (s == null) return;
    if (s.url == widget.servers.current?.url) _nav.currentState?.popUntil((r) => r.isFirst);
    AppSettings.instance.forgetServer(s.url);
  }

  Widget _home() {
    final servers = widget.servers, s = servers.current;
    if (s == null) return AddServerScreen(servers: servers, first: true);
    final refused = s.token == Api.refused.value;
    if (s.token.isEmpty || refused) {
      return AddServerScreen(key: ValueKey(s.url), servers: servers, first: true, initialUrl: s.url, refused: refused);
    }
    return UpdateGate(
      key: ValueKey(s.url),
      server: s,
      child: Home(servers: servers),
    );
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF4F46E5); // indigo
    final s = AppSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (_, _) => MaterialApp(
        navigatorKey: _nav,
        title: 'GetALoad',
        theme: _theme(seed, Brightness.light),
        darkTheme: _theme(seed, Brightness.dark),
        themeMode: {'dark': ThemeMode.dark, 'system': ThemeMode.system}[s.theme] ?? ThemeMode.light,
        // Messages: full width on phones, at most 400 px at the bottom left on anything wider.
        builder: (c, child) {
          final t = Theme.of(c), w = MediaQuery.sizeOf(c).width;
          return Theme(
            data: t.copyWith(
              snackBarTheme: t.snackBarTheme.copyWith(
                insetPadding: EdgeInsets.fromLTRB(16, 5, w < 600 ? 16 : w - 416, 16),
              ),
            ),
            child: child!,
          );
        },
        home: ListenableBuilder(
          listenable: Listenable.merge([widget.servers, Api.refused]),
          builder: (_, _) => _home(),
        ),
      ),
    );
  }
}

// Tailwind-style tokens: slate grays, indigo accent, white cards with hairline borders, rounded-lg corners.
class Tw {
  static const slate50 = Color(0xFFF8FAFC), slate100 = Color(0xFFF1F5F9), slate200 = Color(0xFFE2E8F0);
  static const slate300 = Color(0xFFCBD5E1), slate400 = Color(0xFF94A3B8), slate500 = Color(0xFF64748B);
  static const slate700 = Color(0xFF334155), slate800 = Color(0xFF1E293B), slate900 = Color(0xFF0F172A);
  static const slate950 = Color(0xFF020617);
  static const indigo100 = Color(0xFFE0E7FF), indigo400 = Color(0xFF818CF8), indigo600 = Color(0xFF4F46E5);
  static const indigo900 = Color(0xFF312E81);
  static const emerald100 = Color(0xFFD1FAE5), emerald600 = Color(0xFF059669), emerald800 = Color(0xFF065F46);
  static const red100 = Color(0xFFFEE2E2), red600 = Color(0xFFDC2626), red800 = Color(0xFF991B1B);
}

ThemeData _theme(Color seed, Brightness b) {
  final light = b == Brightness.light;
  final cs = ColorScheme.fromSeed(seedColor: seed, brightness: b).copyWith(
    primary: light ? Tw.indigo600 : Tw.indigo400,
    onPrimary: light ? Colors.white : Tw.slate950,
    primaryContainer: light ? Tw.indigo100 : Tw.indigo900,
    onPrimaryContainer: light ? Tw.indigo900 : Tw.indigo100,
    secondaryContainer: light ? Tw.slate100 : Tw.slate800,
    onSecondaryContainer: light ? Tw.slate900 : Tw.slate100,
    tertiary: Tw.emerald600,
    tertiaryContainer: light ? Tw.emerald100 : Tw.emerald800,
    onTertiaryContainer: light ? Tw.emerald800 : Tw.emerald100,
    error: Tw.red600,
    errorContainer: light ? Tw.red100 : Tw.red800,
    onErrorContainer: light ? Tw.red800 : Tw.red100,
    surface: light ? Colors.white : Tw.slate900,
    onSurface: light ? Tw.slate900 : Tw.slate100,
    onSurfaceVariant: light ? Tw.slate500 : Tw.slate400,
    surfaceContainerLowest: light ? Tw.slate50 : Tw.slate950,
    surfaceContainerLow: light ? Colors.white : Tw.slate900,
    surfaceContainer: light ? Colors.white : Tw.slate900,
    surfaceContainerHigh: light ? Tw.slate100 : Tw.slate800,
    surfaceContainerHighest: light ? Tw.slate200 : Tw.slate700,
    outline: light ? Tw.slate300 : Tw.slate700,
    outlineVariant: light ? Tw.slate200 : Tw.slate800,
  );
  const r8 = BorderRadius.all(Radius.circular(8)), r12 = BorderRadius.all(Radius.circular(12));
  final base = ThemeData(colorScheme: cs);
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: r8,
    borderSide: BorderSide(color: c, width: w),
  );
  return base.copyWith(
    scaffoldBackgroundColor: cs.surfaceContainerLowest,
    dividerColor: cs.outlineVariant,
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: cs.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: r12,
        side: BorderSide(color: cs.outlineVariant),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: r8,
        side: BorderSide(color: cs.outline),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: r8)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: const RoundedRectangleBorder(borderRadius: r8),
        side: BorderSide(color: cs.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: r8)),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(shape: RoundedRectangleBorder(borderRadius: r12)),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(borderRadius: r12),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: cs.surface, surfaceTintColor: Colors.transparent),
    listTileTheme: const ListTileThemeData(shape: RoundedRectangleBorder(borderRadius: r8)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: cs.surface,
      indicatorColor: cs.primaryContainer,
      indicatorShape: const RoundedRectangleBorder(borderRadius: r8),
      labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: field(cs.outline),
      enabledBorder: field(cs.outline),
      focusedBorder: field(cs.primary, 2),
      hintStyle: TextStyle(color: cs.onSurfaceVariant),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r8)),
        side: WidgetStatePropertyAll(BorderSide(color: cs.outline)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.primaryContainer : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.onPrimaryContainer : cs.onSurface,
        ),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: r8),
    ),
  );
}

class Home extends StatefulWidget {
  final Servers servers;
  const Home({super.key, required this.servers});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Servers get servers => widget.servers;
  String _addonsChecked = ''; // server whose add-on switch was last fetched

  // Fetches whether add-ons are on for this server (once per server; Settings updates it when toggled).
  void _checkAddons(Server s) {
    if (_addonsChecked == s.url + s.token) return; // again after signing in with a new token
    _addonsChecked = s.url + s.token;
    addonsEnabled.value = false;
    final api = Api(s);
    api
        .call('GET', '/v1/addons')
        // A block body: the web checks that onError returns the callback's type (here void, not bool).
        .then((a) {
          addonsEnabled.value = a['enabled'] == true;
        }, onError: (_) {})
        .whenComplete(api.close);
  }

  void _onAddons() => mounted ? setState(() {}) : null;
  // The Downloads page takes it; show that page.
  void _onShared() {
    if (shared.value == null || !mounted) return;
    Navigator.popUntil(context, (r) => r.isFirst);
    setState(() => _tab = 0);
  }

  int _tab = 0;
  VoidCallback? _up; // Files: one folder up; null at the top

  // Back, decided here for all pages: a folder up in Files, then to Downloads, then out of the app. The pages stay alive
  // while hidden, so one that listened for Back itself would react to it unseen.
  void _back(bool didPop, Object? _) {
    if (didPop) return;
    final up = _tab == 1 ? _up : null;
    up == null ? setState(() => _tab = 0) : up();
  }

  @override
  void initState() {
    super.initState();
    addonsEnabled.addListener(_onAddons);
    shared.addListener(_onShared);
  }

  @override
  void dispose() {
    addonsEnabled.removeListener(_onAddons);
    shared.removeListener(_onShared);
    super.dispose();
  }

  // Server switcher: a dropdown menu under the server button.
  void _switcher(Offset at) {
    showContextMenu(context, at, title: 'Servers', [
      for (final s in servers.list)
        MenuAction(s.name, checked: s.url == servers.current!.url, onTap: () => servers.select(s)),
      const MenuAction.divider(),
      MenuAction(
        'Add server…',
        icon: Icons.add,
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AddServerScreen(servers: servers))),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = servers.current!;
    // Wide (tablet, desktop, web): a website-style header with links. Narrow (phones): a bottom bar.
    final wide = MediaQuery.sizeOf(context).width >= 840;
    _checkAddons(s);
    final discover = addonsEnabled.value; // the Discover tab exists only while add-ons are on
    final dests = [
      (Icons.download_outlined, Icons.download, 'Downloads'),
      (Icons.folder_outlined, Icons.folder, 'Files'),
      (Icons.video_library_outlined, Icons.video_library, 'Media'),
      if (discover) (Icons.explore_outlined, Icons.explore, 'Discover'),
      (Icons.settings_outlined, Icons.settings, 'Settings'),
    ];
    if (_tab >= dests.length) _tab = dests.length - 1;
    final cs = Theme.of(context).colorScheme;
    final serverButton = Builder(
      builder: (b) => TextButton.icon(
        onPressed: () => _switcher(anchorOf(b)),
        icon: const Icon(Icons.dns_outlined, size: 18),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(s.name, overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
        style: TextButton.styleFrom(foregroundColor: cs.onSurface),
      ),
    );
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: _back,
      child: Scaffold(
        appBar: wide
            ? AppBar(
                automaticallyImplyLeading: false,
                toolbarHeight: 64,
                titleSpacing: 24,
                title: Row(
                  children: [
                    Icon(Icons.downloading, color: cs.primary),
                    const SizedBox(width: 8),
                    const Text('GetALoad'),
                    const SizedBox(width: 32),
                    for (final (i, (_, _, label)) in dests.indexed)
                      _NavLink(label, i == _tab, () => setState(() => _tab = i)),
                  ],
                ),
                actions: [serverButton, const SizedBox(width: 16)],
              )
            : AppBar(title: serverButton, titleSpacing: 8),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200), // readable width on big screens, like a website
            child: IndexedStack(
              index: _tab,
              children: [
                DownloadsView(key: ValueKey('jobs${s.url}${s.token.hashCode}'), server: s),
                FilesView(key: ValueKey('files${s.url}${s.token.hashCode}'), server: s, onUp: (up) => _up = up),
                MediaView(key: ValueKey('media${s.url}${s.token.hashCode}'), servers: servers, server: s),
                if (discover) DiscoverView(key: ValueKey('disc${s.url}${s.token.hashCode}'), server: s),
                SettingsView(
                  key: ValueKey('set${s.url}${s.token.hashCode}${s.adminKey.hashCode}'),
                  servers: servers,
                  server: s,
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: wide
            ? null
            // Five labels share the width: with a large system font "Downloads" would wrap and lift its tab.
            : MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: NavigationBar(
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  destinations: [
                    for (final (icon, sel, label) in dests)
                      NavigationDestination(icon: Icon(icon), selectedIcon: Icon(sel), label: label),
                  ],
                ),
              ),
      ),
    );
  }
}

/// The download queue on the server, and (on Android) what was saved to this phone.
class DownloadsView extends StatefulWidget {
  final Server server;
  const DownloadsView({super.key, required this.server});
  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  bool _phone = false;

  @override
  Widget build(BuildContext context) {
    final queue = JobsView(server: widget.server);
    if (!Api.canDownload) return queue;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('On the server'), icon: Icon(Icons.dns_outlined)),
              ButtonSegment(value: true, label: Text('On this phone'), icon: Icon(Icons.phone_android)),
            ],
            selected: {_phone},
            onSelectionChanged: (v) => setState(() => _phone = v.first),
          ),
        ),
        Expanded(
          child: IndexedStack(index: _phone ? 1 : 0, children: [queue, const PhoneView()]),
        ),
      ],
    );
  }
}

/// A header link like on a website: text, with an underline when it is the current page.
class _NavLink extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _NavLink(this.label, this.active, this.onTap);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: active ? cs.primary : Colors.transparent, width: 2)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
