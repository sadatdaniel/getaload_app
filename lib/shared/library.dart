// Media: everything playable on the server in one list (newest first), with "Continue watching" on top.
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/api.dart';
import '../core/problem.dart';
import 'file_actions.dart';
import 'media.dart';
import 'launch.dart';
import 'select.dart';
import '../core/servers.dart';
import '../core/settings.dart';
import '../state/place.dart';
import 'subtitles.dart';
import 'ui.dart';
import 'watch.dart';

class MediaView extends StatefulWidget {
  final Servers servers;
  final Server server;
  final Place place;
  const MediaView({super.key, required this.servers, required this.server, required this.place});
  @override
  State<MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<MediaView> with Says {
  static final _cache = <String, List<FileEntry>>{}; // per server: shown at once, refreshed in the background
  late final Api _api = Api(widget.server);
  List<FileEntry>? _items;
  String _error = '', _query = '';
  final _s = AppSettings.instance;
  final _sel = Selection();

  @override
  void initState() {
    super.initState();
    _items = _cache[_key] ?? AppSettings.instance.savedList(_key)?.map((e) => FileEntry.fromJson(e)).toList();
    _load();
    _s.addListener(_changed);
    Api.filesChanged.addListener(_load); // new downloads appear without a refresh
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    Api.filesChanged.removeListener(_load);
    _sel.dispose();
    _api.close();
    super.dispose();
  }

  String get _key => '${widget.server.url}|${widget.server.user}|media'; // per server and user

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _load() async {
    WatchSync.pull(_api); // Continue watching from other devices (updates through the settings listener)
    try {
      final l = ((await _api.call('GET', '/v1/media?limit=5000')) as List? ?? [])
          .map((e) => FileEntry.fromJson(e))
          .toList();
      if (!mounted) return; // also after signing out: nothing may be saved any more
      _cache[_key] = l;
      AppSettings.instance.saveList(_key, [for (final e in l.take(1000)) e.toJson()]); // shown at once next time
      setState(() {
        _items = l;
        _error = '';
      });
    } catch (e) {
      if (mounted) setState(() => _error = explain(e).text);
    }
  }

  String _parent(String p) => p.lastIndexOf('/') <= 0 ? '/' : p.substring(0, p.lastIndexOf('/'));

  Future<void> _play(FileEntry e) async {
    try {
      // The folder listing finds subtitle files next to the video and the rest of the folder for previous/next.
      final siblings = e.archive == null ? await _api.list(_parent(e.path)) : <FileEntry>[];
      siblings.sort((a, b) => byName(a.name, b.name));
      final media = siblings.where((f) => f.isVideo || f.isAudio).toList();
      final i = media.indexWhere((f) => f.path == e.path);
      final p = await serverPlayable(_api, e, siblings);
      if (!mounted) return;
      await play(
        context,
        p,
        list: i < 0
            ? null
            : Playlist(length: media.length, index: i, open: (n) => serverPlayable(_api, media[n], siblings)),
      );
    } catch (x) {
      tell(x);
    }
  }

  // Signed links expire, so a server item is rebuilt from its source before playing again.
  Future<void> _resume(Map<String, dynamic> r) async {
    final p = Playable.fromJson(r['item'], widget.servers.list);
    final src = p.source;
    if (src['server'] == null) return play(context, p);
    final srv = widget.servers.list.where((s) => s.url == src['server']).firstOrNull;
    if (srv == null) return tell('That server was removed from this phone.');
    final archive = (src['archive'] ?? '').isEmpty ? null : src['archive'];
    final e = FileEntry(name: p.title, path: src['path']!, archive: archive);
    if (srv.url == widget.server.url) return _play(e);
    final api = Api(srv);
    try {
      final siblings = archive == null ? await api.list(_parent(e.path)) : <FileEntry>[];
      final fresh = await serverPlayable(api, e, siblings);
      if (mounted) await play(context, fresh);
    } catch (x) {
      tell(x);
    } finally {
      api.close();
    }
  }

  void _menu(FileEntry e, Offset at) => showContextMenu(context, at, title: e.name, [
    MenuAction('Play', icon: Icons.play_arrow, shortcut: 'Enter', onTap: () => _play(e)),
    if (e.isVideo)
      MenuAction(
        'Find subtitles…',
        icon: Icons.closed_caption_outlined,
        onTap: () => findSubtitles(context, _api, e.path),
      ),
    MenuAction('Copy stream link', icon: Icons.link, onTap: () => copyStreamLink(context, _api, e)),
    MenuAction(
      Api.canDownload ? 'Download to this phone' : 'Download',
      icon: Icons.download,
      onTap: () => downloadFile(context, _api, e),
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    final recent = _s.recent;
    final items = (_items ?? []).where((e) => _query.isEmpty || e.path.toLowerCase().contains(_query)).toList();
    _sel.show([for (final e in items) e.path]);
    final page = SelectArea(
      selection: _sel,
      columns: () => 1,
      onOpen: (path) => _play(items.firstWhere((e) => e.path == path)),
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (recent.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text('Continue watching', style: Theme.of(context).textTheme.titleMedium),
              ),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: recent.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final r = recent[i];
                    final dur = (r['dur'] as int?) ?? 0, pos = (r['pos'] as int?) ?? 0;
                    return SizedBox(
                      width: 200,
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        margin: EdgeInsets.zero,
                        child: InkWell(
                          onTap: () => _resume(r),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.play_circle_outline),
                                const Spacer(),
                                Text(r['item']['title'] ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 6),
                                LinearProgressIndicator(value: dur > 0 ? pos / dur : 0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            if (_items?.isNotEmpty ?? false) // nothing to search otherwise
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search media',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(28))),
                  ),
                  onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                ),
              ),
            if (_items == null && _error.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(_error)),
            if (_items != null && items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(48),
                child: Column(
                  children: [
                    Text(
                      _items!.isEmpty ? 'Videos and music you download appear here.' : 'Nothing found.',
                      textAlign: TextAlign.center,
                    ),
                    if (_items!.isEmpty) AddFirst(place: widget.place),
                  ],
                ),
              ),
            for (final e in items)
              SelectTile(
                key: ValueKey(e.path),
                selection: _sel,
                id: e.path,
                onOpen: () => _play(e),
                onMenu: (at) => _menu(e, at),
                child: ListTile(
                  leading: Icon(e.isAudio ? Icons.music_note_outlined : Icons.movie_outlined),
                  title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${_parent(e.path)} · ${fmtBytes(e.size)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_s.position('server:${widget.server.url}::${e.path}') != null)
                        const Icon(Icons.timelapse, size: 18),
                      Builder(
                        builder: (b) => IconButton(
                          icon: const Icon(Icons.more_vert),
                          tooltip: 'Actions',
                          onPressed: () => _menu(e, anchorOf(b)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (recent.isEmpty) return page;
    final last = recent.first;
    return Stack(
      children: [
        page,
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            heroTag: null, // Downloads has one as well, and all sections stay alive
            onPressed: () => _resume(last),
            icon: const Icon(Icons.play_arrow),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text('Continue: ${last['item']['title'] ?? ''}', overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
      ],
    );
  }
}
