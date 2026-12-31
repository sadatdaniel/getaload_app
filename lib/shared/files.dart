// File manager for one server: browse folders and archives, rename, move, copy, delete, copy to Drive,
// download to the phone, share a link.
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/device.dart';
import '../core/api.dart';
import '../core/problem.dart';
import 'file_actions.dart';
import 'icons.dart';
import 'media.dart';
import 'launch.dart';
import 'select.dart';
import '../core/settings.dart';
import '../state/place.dart';
import 'subtitles.dart';
import 'ui.dart';
import 'viewer.dart' deferred as viewer;

class FilesView extends StatefulWidget {
  final Server server;
  final Place place; // which folder is open
  const FilesView({super.key, required this.server, required this.place});
  @override
  State<FilesView> createState() => _FilesViewState();
}

/// Where the view is: a server folder, or a folder inside an archive.
class _Place {
  final String path; // server path, or the folder inside the archive ('.' = its root)
  final String? archive;
  const _Place(this.path, [this.archive]);

  static List<String> _split(String p) => p.split('/').where((s) => s.isNotEmpty && s != '.').toList();

  /// Its address: files / Series / Season 1, or files / Backup / photos.zip / ! / 2026.
  List<String> get address => [
    'files',
    if (archive case final a?) ...[..._split(a), Place.inArchive],
    ..._split(path),
  ];

  /// The way from the top folder to an address (without "files").
  static List<_Place> way(List<String> at) {
    final way = [const _Place('/')];
    for (final name in at) {
      final _Place(:path, :archive) = way.last;
      if (archive != null) {
        way.add(_Place(path == '.' ? name : '$path/$name', archive));
      } else if (name == Place.inArchive && FileEntry(name: path, path: path).isArchive) {
        way.last = _Place('.', path);
      } else {
        way.add(_Place(path == '/' ? '/$name' : '$path/$name'));
      }
    }
    return way;
  }
}

class _FilesViewState extends State<FilesView> with Says {
  // Last listing per server and place: shown at once, then refreshed in the background, so browsing
  // never waits for the network. Lives as long as the app process.
  static final _cache = <String, List<FileEntry>>{};
  late final Api _api = Api(widget.server);
  late List<_Place> _stack = _Place.way(widget.place.inside('files'));
  List<FileEntry>? _entries;
  String _error = '';
  String _free = '';

  final _sel = Selection();
  final _scroll = ScrollController();
  int _columns = 1;
  // Cut or copied in this app, pasted into any folder. Shared by the servers' views only through [_clipFrom].
  static List<FileEntry> _clip = [];
  static bool _clipCut = false;
  static String _clipFrom = '';

  _Place get _here => _stack.last;
  bool get _readOnly => _here.archive != null;
  FileEntry _entry(String path) => _entries!.firstWhere((e) => e.path == path);
  List<FileEntry> get _chosen => (_entries ?? []).where((e) => _sel.has(e.path)).toList();

  @override
  void initState() {
    super.initState();
    widget.place.addListener(_moved);
    _load();
    Api.filesChanged.addListener(_load); // downloads finishing, files changed elsewhere
  }

  @override
  void dispose() {
    Api.filesChanged.removeListener(_load);
    widget.place.removeListener(_moved);
    _sel.dispose();
    _scroll.dispose();
    _api.close();
    super.dispose();
  }

  // Per server and user: a shared device never shows one person's folders to another.
  String _key(_Place p) => '${widget.server.url}|${widget.server.user}|files|${p.archive}|${p.path}';

  // The folder as it was last time (saved between visits), shown until the server answers.
  List<FileEntry>? _saved(_Place p) =>
      AppSettings.instance.savedList(_key(p))?.map((e) => FileEntry.fromJson(e, archive: p.archive)).toList();

  Future<void> _load() async {
    final h = _here;
    setState(() {
      _error = '';
      _entries = _cache[_key(h)] ?? _saved(h) ?? _entries;
    });
    try {
      final es = h.archive == null ? await _api.list(h.path) : await _api.listArchive(h.archive!, h.path);
      es.sort((a, b) => a.dir != b.dir ? (a.dir ? -1 : 1) : byName(a.name, b.name));
      if (!mounted) return; // also after signing out: nothing may be saved any more
      _cache[_key(h)] = es;
      AppSettings.instance.saveList(_key(h), [for (final e in es.take(500)) e.toJson()]);
      if (_here != h) return; // the user moved on meanwhile
      setState(() => _entries = es);
      _point();
      _loadStatus();
      _api.usage().then(
        (u) => mounted ? setState(() => _free = '${fmtBytes(u['free'] ?? 0)} free') : null,
        onError: (_) {},
      );
    } catch (e) {
      if (mounted && _here == h) {
        setState(() {
          _entries ??= [];
          _error = explain(e).text;
        });
      }
    }
  }

  // Selects what "Show in Files" is about and brings it into view.
  void _point() {
    final path = widget.place.found, es = _entries!;
    if (path == null) return;
    widget.place.found = null;
    final i = es.indexWhere((e) => e.path == path);
    if (i < 0) return tell("It isn't here any more. It was moved, renamed or deleted.");
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // As far down the page as it is down the list: then it is on screen, whatever a row measures.
      if (es.length > 1) _scroll.jumpTo(_scroll.position.maxScrollExtent * i / (es.length - 1));
      _sel.choose(path);
    });
  }

  void _go(_Place p) => widget.place.go(p.address);
  void _up() => _stack.length > 1 ? _go(_stack[_stack.length - 2]) : null;

  // The place changed: by a tap here, or by Back, Forward or an address.
  void _moved() {
    final at = widget.place.inside('files');
    if (listEquals(at, _here.address.sublist(1))) {
      if (widget.place.found != null) _load();
      return;
    }
    _sel.clear();
    _stack = _Place.way(at);
    _entries = null;
    _load();
  }

  // Runs [f] for each file and reports once. One that fails doesn't stop the others.
  Future<void> _each(List<FileEntry> es, Future<void> Function(FileEntry e) f, String done) async {
    final failed = <String>[];
    for (final e in es) {
      try {
        await f(e);
      } catch (x) {
        failed.add(e.name.isEmpty ? explain(x).text : '${e.name}: ${explain(x).text}');
      }
    }
    final ok = es.length - failed.length;
    tell(
      failed.isEmpty
          ? (ok == 1 ? done : '$done ($ok)')
          : [if (ok > 0) '$done ($ok).', '${failed.length} failed: ${failed.first}'].join(' '),
    );
    Api.filesChanged.value++; // also reloads this folder
  }

  Future<void> _act(Future<void> Function() f, String ok) => _each([FileEntry(name: '', path: '')], (_) => f(), ok);

  String _join(String dir, String name) => dir == '/' ? '/$name' : '$dir/$name';
  String _parent(String p) => p.lastIndexOf('/') <= 0 ? '/' : p.substring(0, p.lastIndexOf('/'));

  void _open(FileEntry e) {
    if (e.dir) return _go(_Place(e.path, e.archive));
    if (e.isArchive) return _go(_Place('.', e.path));
    if (e.viewable) {
      _view(e);
      return;
    }
    if (e.isVideo || e.isAudio) {
      _play(e);
      return;
    }
    _menu(e);
  }

  // A file still downloading is played through the job stream: it waits for missing bytes and, for torrents,
  // fetches the pieces under the playhead first. Reading the file from disk would hit unwritten parts.
  Future<Playable?> _livePlayable(FileEntry e) async {
    if (e.archive != null) return null;
    String? id, rel;
    for (final MapEntry(:key, :value) in _status.entries) {
      if (value.jobId == null || value.progress == null) continue;
      if (e.path == key) id = value.jobId;
      if (e.path.startsWith('$key/')) (id, rel) = (value.jobId, e.path.substring(key.length + 1));
    }
    if (id == null) return null;
    var url = (await _api.signedJobUrl(id)).toString();
    if (rel != null) {
      // A file inside a torrent folder: the stream endpoint picks files by index.
      final files = ((await _api.call('GET', '/v1/jobs/$id/files')) as List? ?? []).cast<Map<String, dynamic>>();
      final i = files.indexWhere((f) => (f['path'] as String? ?? '').endsWith(rel!)); // the index is the list position
      if (i < 0) return null;
      url += '&file=$i';
    }
    return Playable(
      id: 'server:${_api.server.url}::${e.path}',
      title: e.name,
      url: url,
      via: _api.server,
      subtitles: await subtitlesOf(_api, e, _entries ?? []),
      source: {'server': _api.server.url, 'path': e.path, 'archive': ''}, // synced like any server file
    );
  }

  Future<void> _play(FileEntry e) async {
    try {
      final entries = _entries ?? [];
      Future<Playable> build(FileEntry f) async =>
          await _livePlayable(f) ?? await serverPlayable(_api, f, f.archive == null ? entries : []);
      // The rest of the folder (same order as shown) becomes the playlist for previous/next.
      final media = entries.where((f) => f.isVideo || f.isAudio).toList();
      final i = media.indexWhere((f) => f.path == e.path);
      final p = await build(e);
      if (!mounted) return;
      await play(
        context,
        p,
        list: i < 0 ? null : Playlist(length: media.length, index: i, open: (n) => build(media[n])),
      );
    } catch (x) {
      tell(x);
    }
  }

  Future<void> _view(FileEntry e) async {
    await viewer.loadLibrary();
    if (mounted) await viewer.openViewer(context, _api, e);
  }

  Future<String?> _ask(String title, String initial, String action) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: Text(action)),
        ],
      ),
    );
  }

  // Where the pointer last went down, so a menu opened by a plain tap appears there.
  Offset _lastTap = Offset.zero;

  String _what(List<FileEntry> es) => es.length == 1 ? es.first.name : '${es.length} items';

  // Desktop-style context menu for the selection: right click, long press, the ⋮ button, or a tap on a file nothing
  // else opens.
  Future<void> _menu(FileEntry e, [Offset? at]) async {
    if (!_sel.has(e.path)) _sel.choose(e.path);
    final es = _chosen, one = es.length == 1, media = e.isVideo || e.isAudio;
    await showContextMenu(context, at ?? _lastTap, title: _what(es), [
      if (one) ...[
        if (e.dir) MenuAction('Open', icon: Icons.folder_open, shortcut: 'Enter', onTap: () => _open(e)),
        if (e.isArchive)
          MenuAction('Show contents', icon: Icons.folder_zip_outlined, shortcut: 'Enter', onTap: () => _open(e)),
        if (media) MenuAction('Play', icon: Icons.play_arrow, shortcut: 'Enter', onTap: () => _play(e)),
        if (e.viewable) MenuAction('Open', icon: Icons.open_in_new, shortcut: 'Enter', onTap: () => _view(e)),
        if (e.isVideo && !_readOnly)
          MenuAction(
            'Find subtitles…',
            icon: Icons.closed_caption_outlined,
            onTap: () => findSubtitles(context, _api, e.path),
          ),
        if (media) MenuAction('Copy stream link', icon: Icons.link, onTap: () => copyStreamLink(context, _api, e)),
      ],
      if (es.every((e) => !e.dir))
        MenuAction(
          Api.canDownload ? 'Download to this phone' : 'Download',
          icon: Icons.download,
          onTap: () {
            for (final e in es) {
              downloadFile(context, _api, e);
            }
          },
        ),
      if (!_readOnly) ...[
        const MenuAction.divider(),
        // Pasting needs a right click or a key, so touch gets the folder picker for both.
        if (isDesktop) ...[
          MenuAction('Cut', icon: Icons.content_cut, shortcut: 'Ctrl+X', onTap: () => _take(cut: true)),
          MenuAction('Copy', icon: Icons.copy, shortcut: 'Ctrl+C', onTap: () => _take(cut: false)),
        ],
        MenuAction('Move to…', icon: Icons.drive_file_move_outlined, onTap: () => _moveTo(es)),
        if (!isDesktop) MenuAction('Copy to…', icon: Icons.copy, onTap: () => _copyTo(es)),
        if (one) MenuAction('Rename…', icon: Icons.edit_outlined, shortcut: 'F2', onTap: _rename),
        MenuAction(
          'Copy to Google Drive',
          icon: Icons.add_to_drive,
          onTap: () => _each(es, (e) => _api.toDrive(e.path), 'Copy to Drive queued (see Downloads)'),
        ),
        const MenuAction.divider(),
        MenuAction('Delete', icon: Icons.delete_outline, danger: true, shortcut: 'Del', onTap: _delete),
      ],
    ]);
    if (!isDesktop) _sel.clear(); // touch has no selection to keep
  }

  void _emptyMenu(Offset at) => showContextMenu(context, at, [
    if (!_readOnly) ...[
      MenuAction('New folder…', icon: Icons.create_new_folder_outlined, onTap: _newFolder),
      if (_canPaste) MenuAction('Paste', icon: Icons.content_paste, shortcut: 'Ctrl+V', onTap: _paste),
      const MenuAction.divider(),
    ],
    MenuAction('Select all', icon: Icons.select_all, shortcut: 'Ctrl+A', onTap: _sel.all),
    MenuAction('Refresh', icon: Icons.refresh, onTap: _load),
  ]);

  Future<void> _newFolder() async {
    final n = await _ask('New folder', '', 'Create');
    if (n != null && n.isNotEmpty) await _act(() => _api.mkdir(_join(_here.path, n)), 'Created');
  }

  Future<void> _rename() async {
    if (_readOnly || _chosen.length != 1) return;
    final e = _chosen.first, n = await _ask('Rename', e.name, 'Rename');
    if (n != null && n.isNotEmpty && n != e.name) {
      await _act(() => _api.move(e.path, _join(_parent(e.path), n)), 'Renamed');
    }
  }

  Future<void> _delete() async {
    final es = _chosen;
    if (_readOnly || es.isEmpty) return;
    final ok = await confirm(
      context,
      title: 'Delete ${_what(es)}?',
      body: Text(
        es.any((e) => e.dir)
            ? 'Folders are deleted with everything in them, on the server.'
            : es.length == 1
            ? 'The file is deleted on the server.'
            : 'The files are deleted on the server.',
      ),
      action: 'Delete',
      danger: true,
    );
    if (ok) await _each(es, (e) => _api.delete(e.path), 'Deleted');
  }

  // ---- cut, copy, paste, move (menus, keys and dragging) ----

  void _take({required bool cut}) {
    if (_readOnly || _chosen.isEmpty) return;
    _clip = _chosen;
    _clipCut = cut;
    _clipFrom = '${widget.server.url}|${widget.server.user}';
    tell('${_what(_clip)} ${cut ? 'cut' : 'copied'}. Paste in any folder.');
  }

  bool get _canPaste => !_readOnly && _clip.isNotEmpty && _clipFrom == '${widget.server.url}|${widget.server.user}';

  Future<void> _paste() async {
    if (!_canPaste) return;
    final es = _clip;
    if (_clipCut) {
      _clip = [];
      return _move(es, _here.path);
    }
    await _copy(es, _here.path, _entries ?? []);
  }

  // Copying next to the original makes "Film copy.mkv". [there]: what the folder already holds.
  Future<void> _copy(List<FileEntry> es, String to, List<FileEntry> there) async {
    final taken = {for (final e in there) e.name};
    String free(FileEntry e) {
      final stem = e.dir ? e.name : stemOf(e.name), ext = e.name.substring(stem.length);
      var n = e.name;
      for (var i = 1; taken.contains(n); i++) {
        n = '$stem copy${i > 1 ? ' $i' : ''}$ext';
      }
      taken.add(n);
      return n;
    }

    await _each(es, (e) async {
      if (_inside(to, e)) throw 'a folder can\'t be copied into itself';
      await _api.copy(e.path, _join(to, free(e)));
    }, 'Copied');
  }

  bool _inside(String folder, FileEntry e) => folder == e.path || folder.startsWith('${e.path}/');

  Future<void> _move(List<FileEntry> es, String to) async {
    es = es.where((e) => _parent(e.path) != to).toList(); // already there
    if (es.isEmpty) return;
    await _each(es, (e) async {
      if (_inside(to, e)) throw 'a folder can\'t be moved into itself';
      await _api.move(e.path, _join(to, e.name));
    }, 'Moved');
  }

  Future<void> _moveTo(List<FileEntry> es) async {
    final to = await pickFolder(context, _api, 'Move here');
    if (to != null) await _move(es, to);
  }

  Future<void> _copyTo(List<FileEntry> es) async {
    final to = await pickFolder(context, _api, 'Copy here');
    if (to == null) return;
    try {
      await _copy(es, to, await _api.list(to));
    } catch (e) {
      tell(e);
    }
  }

  /// A folder that takes what is dragged onto it.
  Widget _dropInto(String path, Widget child) => DragTarget<String>(
    onWillAcceptWithDetails: (_) => !_readOnly && !_chosen.any((e) => _inside(path, e)),
    onAcceptWithDetails: (_) => _move(_chosen, path),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: over.isEmpty ? null : Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
      ),
      child: child,
    ),
  );

  // ---- subtitle files dropped from the computer ----

  // The entry shown at a point of the screen (its tile carries it as metadata).
  FileEntry? _entryAt(Offset at) {
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, at, View.of(context).viewId);
    for (final h in hit.path) {
      if (h.target case RenderMetaData(metaData: final FileEntry e)) return e;
    }
    return null;
  }

  String _dropLabel(Offset at) {
    if (_readOnly) return 'Nothing can be added inside an archive';
    final e = _entryAt(at);
    return e != null && e.isVideo ? 'Add as subtitles of ${e.name}' : 'Drop subtitle files here';
  }

  Future<void> _dropped(List<(String, Uint8List)> files, Offset at) async {
    if (_readOnly) return;
    if (files.isEmpty) return tell('Only subtitle files can be added here. Drop .torrent files on Downloads.');
    final videos = (_entries ?? []).where((e) => e.isVideo).toList();
    final on = _entryAt(at), dir = _here.path;
    final done = <String>[];
    for (final (name, data) in files) {
      var video = on != null && on.isVideo ? on : videos.where((v) => subtitleTag(name, v.name) != null).firstOrNull;
      if (video == null && videos.isNotEmpty) {
        if (!mounted) return;
        video = await _whichVideo(name, videos);
        if (video == null) continue; // cancelled
      }
      try {
        done.add(await uploadSubtitle(_api, name, data, video: video?.path, dir: dir));
      } catch (e) {
        tell('$name: $e');
      }
    }
    if (done.isEmpty) return;
    tell('Saved ${done.length == 1 ? done.first.split('/').last : '${done.length} subtitle files'}');
    Api.filesChanged.value++;
  }

  Future<FileEntry?> _whichVideo(String name, List<FileEntry> videos) => showDialog<FileEntry>(
    context: context,
    builder: (d) => SimpleDialog(
      title: Text('Which video is $name for?', style: Theme.of(d).textTheme.titleMedium),
      children: [
        for (final v in videos)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(d, v),
            child: Text(v.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
      ],
    ),
  );

  // Badges from the job list: still downloading, or copied to a cloud. Keyed by server path.
  Map<String, FileStatus> _status = {};

  Future<void> _loadStatus() async {
    try {
      final st = <String, FileStatus>{};
      for (final j in await _api.jobs()) {
        final p = (j['path'] as String?) ?? '';
        if (p.isEmpty) continue;
        final key = '/$p';
        final prev = st[key];
        if (j['kind'] == 'copy') {
          if (j['state'] == 'done') st[key] = FileStatus(progress: prev?.progress, cloud: true, jobId: prev?.jobId);
        } else if (j['state'] != 'done' && j['state'] != 'seeding') {
          final done = (j['done'] as num?) ?? 0, total = (j['total'] as num?) ?? 0;
          st[key] = FileStatus(progress: total > 0 ? done / total : -1, cloud: prev?.cloud ?? false, jobId: j['id']);
        }
      }
      if (mounted) setState(() => _status = st);
    } catch (_) {} // badges are a nicety; the listing still works without them
  }

  Widget _crumbs(_Place h) {
    final parts = <(String, int)>[];
    for (var i = 0; i < _stack.length; i++) {
      final p = _stack[i];
      final label = i == 0
          ? 'Home'
          : p.archive != null && p.path == '.'
          ? p.archive!.split('/').last
          : p.path.split('/').last;
      parts.add((label, i));
    }
    final cs = Theme.of(context).colorScheme;
    // Reversed: a path too long for the screen shows its end, which is where you are.
    return LayoutBuilder(
      builder: (_, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            children: [
              for (final (label, i) in parts) ...[
                if (i > 0) Icon(Icons.chevron_right, size: 18, color: cs.outline),
                _dropInto(
                  _stack[i].archive == null ? _stack[i].path : '',
                  ActionChip(
                    label: Text(
                      label,
                      style: i == parts.length - 1 ? TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface) : null,
                    ),
                    avatar: i == 0 ? const Icon(Icons.home_outlined, size: 18) : null,
                    side: BorderSide.none,
                    onPressed: i == parts.length - 1 ? _load : () => _go(_stack[i]),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(FileEntry e, Widget look) {
    final tile = MetaData(
      metaData: e,
      child: Listener(
        onPointerDown: (p) => _lastTap = p.position,
        child: SelectTile(
          key: ValueKey(e.path),
          selection: _sel,
          id: e.path,
          onOpen: () => _open(e),
          onMenu: (at) => _menu(e, at),
          dragLabel: _readOnly ? null : () => _what(_chosen),
          child: look,
        ),
      ),
    );
    return e.dir && !_readOnly ? _dropInto(e.path, tile) : tile;
  }

  Widget _gridTile(FileEntry e) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
    child: Column(
      children: [
        EntryIcon(entry: e, size: 64, status: _status[e.path]),
        const SizedBox(height: 6),
        Text(
          e.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );

  Widget _listTile(FileEntry e) => ListTile(
    leading: EntryIcon(entry: e, size: 40, status: _status[e.path]),
    title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: e.dir ? null : Text(fmtBytes(e.size)),
    trailing: Builder(
      builder: (b) =>
          IconButton(icon: const Icon(Icons.more_vert), tooltip: 'Actions', onPressed: () => _menu(e, anchorOf(b))),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final h = _here;
    final s = AppSettings.instance;
    final es = _entries;
    _sel.show([for (final e in es ?? <FileEntry>[]) e.path]);
    final note = _error.isNotEmpty && (es?.isNotEmpty ?? false)
        ? 'Showing the saved list: $_error'
        : h.archive != null
        ? 'Inside an archive (read-only)'
        : _free;
    final Widget body;
    if (es == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (es.isEmpty) {
      body = ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(48),
            child: Column(
              children: [
                Icon(Icons.folder_open, size: 64, color: Theme.of(context).colorScheme.outlineVariant),
                const SizedBox(height: 12),
                Text(
                  _error.isNotEmpty
                      ? _error
                      : _stack.length == 1
                      ? 'Your finished downloads appear here.'
                      : 'This folder is empty',
                  textAlign: TextAlign.center,
                ),
                if (_error.isEmpty && _stack.length == 1) AddFirst(place: widget.place),
              ],
            ),
          ),
        ],
      );
    } else if (s.filesGrid) {
      body = LayoutBuilder(
        builder: (_, box) {
          _columns = ((box.maxWidth - 24) / 120).ceil(); // as the delegate below counts them
          return GridView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 116,
              mainAxisExtent: 124,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            itemCount: es.length,
            itemBuilder: (_, i) => _tile(es[i], _gridTile(es[i])),
          );
        },
      );
    } else {
      body = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: es.length,
        itemBuilder: (_, i) => _tile(es[i], _listTile(es[i])),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
          child: Row(
            children: [
              Expanded(child: _crumbs(h)),
              if (h.archive == null)
                IconButton(
                  icon: const Icon(Icons.create_new_folder_outlined),
                  tooltip: 'New folder',
                  onPressed: _newFolder,
                ),
              IconButton(
                icon: Icon(s.filesGrid ? Icons.view_list_outlined : Icons.grid_view),
                tooltip: s.filesGrid ? 'List view' : 'Grid view',
                onPressed: () => setState(() => s.filesGrid = !s.filesGrid),
              ),
            ],
          ),
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(note, style: Theme.of(context).textTheme.labelSmall),
            ),
          ),
        Expanded(
          child: FileDrop(
            extensions: FileEntry.subtitleExts,
            label: _dropLabel,
            onDrop: _dropped,
            child: SelectArea(
              selection: _sel,
              columns: () => s.filesGrid ? _columns : 1,
              onOpen: (path) => _open(_entry(path)),
              onMenu: _emptyMenu,
              shortcuts: {
                ctrl(LogicalKeyboardKey.keyX): () => _take(cut: true),
                ctrl(LogicalKeyboardKey.keyC): () => _take(cut: false),
                ctrl(LogicalKeyboardKey.keyV): _paste,
                const SingleActivator(LogicalKeyboardKey.delete): _delete,
                const SingleActivator(LogicalKeyboardKey.f2): _rename,
                const SingleActivator(LogicalKeyboardKey.backspace): _up,
                const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): _up,
              },
              child: RefreshIndicator(onRefresh: _load, child: body),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lets the user pick a server folder (for move), or with [file] a file it accepts. Returns its path, or null.
Future<String?> pickFolder(
  BuildContext context,
  Api api,
  String action, {
  bool Function(FileEntry e)? file,
  String start = '/',
}) {
  var dir = start;
  return showPanel<String>(
    context,
    (d) => StatefulBuilder(
      builder: (d, set) => Panel(
        title: dir == '/' ? 'Home' : dir.substring(1).replaceAll('/', ' › '),
        content: SizedBox(
          height: 360, // the same for every folder, so nothing jumps; less when the window is lower
          child: FutureBuilder<List<FileEntry>>(
            key: ValueKey(dir),
            future: api.list(dir),
            builder: (_, snap) {
              if (!snap.hasData) {
                return Center(child: snap.hasError ? Text('${snap.error}') : const CircularProgressIndicator());
              }
              final dirs = snap.data!.where((e) => e.dir).toList();
              return ListView(
                children: [
                  if (dir != '/')
                    ListTile(
                      leading: const Icon(Icons.arrow_upward),
                      title: const Text('..'),
                      onTap: () =>
                          set(() => dir = dir.lastIndexOf('/') <= 0 ? '/' : dir.substring(0, dir.lastIndexOf('/'))),
                    ),
                  for (final e in dirs)
                    ListTile(
                      leading: const Icon(Icons.folder),
                      title: Text(e.name),
                      onTap: () => set(() => dir = e.path),
                    ),
                  if (file != null)
                    for (final e in snap.data!.where(file))
                      ListTile(
                        leading: const Icon(Icons.insert_drive_file_outlined),
                        title: Text(e.name),
                        onTap: () => Navigator.pop(d, e.path),
                      ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          if (file == null) FilledButton(onPressed: () => Navigator.pop(d, dir), child: Text(action)),
        ],
      ),
    ),
  );
}
