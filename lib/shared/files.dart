// The files on the server: a table on wide pages, a list on phones, or cards. The same page for both products, except
// that Android phones have the folder's name, the search and the selection in the app's top bar ([FilesPage.bare]).
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/device.dart';
import '../state/files.dart';
import '../state/place.dart';
import 'file_rows.dart';
import 'file_tools.dart';
import 'icons.dart';
import 'place_link.dart';
import 'search_field.dart';
import 'select.dart';
import 'strips.dart';
import 'subtitles.dart';
import 'ui.dart';

class FilesPage extends StatefulWidget {
  final Files files;
  final Place place;
  final bool bare;
  const FilesPage({super.key, required this.files, required this.place, this.bare = false});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> with Says {
  Files get _files => widget.files;
  late final _tools = FileTools(context, _files);
  final _scroll = ScrollController();
  int _columns = 1;

  @override
  void initState() {
    super.initState();
    _files.addListener(_point);
  }

  @override
  void dispose() {
    _files.removeListener(_point);
    _scroll.dispose();
    super.dispose();
  }

  // Selects what "Show in Files" is about, or a new folder, and brings it into view.
  void _point() {
    final path = widget.place.found, es = _files.shown;
    if (path == null || es == null || !_files.fresh) return;
    widget.place.found = null;
    final i = es.indexWhere((e) => e.path == path);
    if (i < 0) return tell("It isn't here any more. It was moved, renamed or deleted.");
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // As far down the page as it is down the list: then it is on screen, whatever a row measures.
      if (es.length > 1) _scroll.jumpTo(_scroll.position.maxScrollExtent * i / (es.length - 1));
      _files.selection.choose(path);
    });
  }

  // Where the pointer last went down, so a menu opened by a plain tap appears there.
  Offset _lastTap = Offset.zero;

  // Of the whole selection when it is part of it, as on any computer.
  void _menu(FileEntry e, Offset at) => _tools.menu(_files.selection.has(e.path) ? _files.chosen : [e], at);

  /// A folder that takes what is dragged onto it.
  Widget _dropInto(String path, Widget child) => DragTarget<String>(
    onWillAcceptWithDetails: (_) => !_files.readOnly && !_files.chosen.any((e) => _files.within(path, e)),
    onAcceptWithDetails: (_) => _tools.move(_files.chosen, path),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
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
    if (_files.readOnly) return 'Nothing can be added inside an archive';
    final e = _entryAt(at);
    return e != null && e.isVideo ? 'Add as subtitles of ${e.name}' : 'Drop subtitle files here';
  }

  Future<void> _dropped(List<(String, Uint8List)> files, Offset at) async {
    if (_files.readOnly) return;
    if (files.isEmpty) return tell('Only subtitle files can be added here. Drop .torrent files on Downloads.');
    final videos = (_files.entries ?? []).where((e) => e.isVideo).toList();
    final on = _entryAt(at), dir = _files.here.path;
    final done = <String>[];
    for (final (name, data) in files) {
      var video = on != null && on.isVideo ? on : videos.where((v) => subtitleTag(name, v.name) != null).firstOrNull;
      if (video == null && videos.isNotEmpty) {
        if (!mounted) return;
        video = await _whichVideo(name, videos);
        if (video == null) continue; // cancelled
      }
      try {
        done.add(await uploadSubtitle(_files.api, name, data, video: video?.path, dir: dir));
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

  // ---- above the list ----

  Widget _path() {
    final cs = Theme.of(context).colorScheme, way = _files.way;
    // Reversed: a path too long for the page shows its end, which is where the person is.
    return LayoutBuilder(
      builder: (_, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            children: [
              for (final (i, f) in way.indexed) ...[
                if (i > 0) Text('/', style: TextStyle(color: cs.onSurfaceVariant)),
                _dropInto(
                  f.archive == null ? f.path : '',
                  PlaceLink(
                    place: widget.place,
                    to: f.address,
                    selected: i == way.length - 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      child: Text(
                        i == 0 ? 'Home' : f.name,
                        style: i == way.length - 1
                            ? TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: cs.onSurface)
                            : TextStyle(fontSize: 15, color: cs.primary),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _search({bool opened = false}) =>
      SearchField(value: _files.query, hint: 'Search this folder', opened: opened, onChanged: (q) => _files.query = q);

  Widget _head(bool wide) => Padding(
    padding: EdgeInsets.fromLTRB(wide ? 16 : 8, 12, wide ? 16 : 4, 0),
    child: !wide && _files.query != null
        ? Padding(padding: const EdgeInsets.fromLTRB(8, 0, 12, 0), child: _search(opened: true))
        : Row(
            children: [
              Expanded(child: _path()),
              const SizedBox(width: 8),
              if (wide) ...[
                SizedBox(width: 240, child: _search()),
                if (!_files.readOnly) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _tools.newFolder,
                    icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('New folder'),
                  ),
                ],
                const SizedBox(width: 4),
                _look(),
                ?_trash(),
              ] else ...[
                IconButton(
                  icon: const Icon(Icons.search),
                  tooltip: 'Search this folder',
                  onPressed: () => _files.query = '',
                ),
                if (!_files.readOnly)
                  IconButton(
                    icon: const Icon(Icons.create_new_folder_outlined),
                    tooltip: 'New folder',
                    onPressed: _tools.newFolder,
                  ),
                ?_trash(),
              ],
            ],
          ),
  );

  Widget? _trash() => _files.downloads.hasTrash
      ? IconButton(icon: const Icon(Icons.delete_outline, size: 22), tooltip: 'Trash', onPressed: _tools.trash)
      : null;

  Widget _look() => IconButton(
    icon: Icon(_files.grid ? Icons.view_list_outlined : Icons.grid_view_outlined, size: 22),
    tooltip: _files.grid ? 'Show as list' : 'Show as cards',
    onPressed: () => _files.grid = !_files.grid,
  );

  // Where there is no table heading: the order, and on phones the look.
  Widget _order(bool wide) => Padding(
    padding: EdgeInsets.fromLTRB(wide ? 12 : 8, 0, 4, 0),
    child: Row(
      children: [
        Builder(
          builder: (b) => TextButton.icon(
            onPressed: () => _tools.sortMenu(anchorOf(b)),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant),
            iconAlignment: IconAlignment.end,
            icon: Icon(_files.down ? Icons.arrow_downward : Icons.arrow_upward, size: 16),
            label: Text(_files.by.label),
          ),
        ),
        const Spacer(),
        if (!wide) _look(),
      ],
    ),
  );

  // ---- the list ----

  Widget _tile(FileEntry e, Widget look, {double radius = 12}) {
    final tile = MetaData(
      metaData: e,
      child: Listener(
        onPointerDown: (p) => _lastTap = p.position,
        child: SelectTile(
          key: ValueKey(e.path),
          selection: _files.selection,
          id: e.path,
          onOpen: () => _tools.open(e, at: _lastTap),
          onMenu: (at) => _menu(e, at),
          dragLabel: _files.readOnly ? null : () => FileTools.what(_files.chosen),
          radius: radius,
          child: _files.isCut(e) ? Opacity(opacity: 0.45, child: look) : look,
        ),
      ),
    );
    return e.dir && !_files.readOnly ? _dropInto(e.path, tile) : tile;
  }

  Widget _more(FileEntry e) => Builder(
    builder: (b) => IconButton(
      icon: const Icon(Icons.more_vert, size: 20),
      tooltip: 'Actions',
      onPressed: () => _menu(e, anchorOf(b)),
    ),
  );

  Widget _none() {
    final q = _files.query?.trim() ?? '';
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.all(48),
          child: Column(
            children: [
              Icon(
                q.isEmpty ? Icons.folder_open : Icons.search_off,
                size: 56,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                q.isNotEmpty
                    ? 'Nothing in this folder is called “$q”.'
                    : _files.error.isNotEmpty
                    ? _files.error
                    : _files.here.top
                    ? 'Your finished downloads appear here.'
                    : 'This folder is empty.',
                textAlign: TextAlign.center,
              ),
              if (q.isEmpty && _files.error.isEmpty && _files.here.top) AddFirst(place: widget.place),
            ],
          ),
        ),
      ],
    );
  }

  // "5 items · 924 GB free on the server"
  Widget _foot() {
    final n = _files.shown!.length, space = _files.downloads.space;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
      child: Text(
        [
          n == 1 ? '1 item' : '$n items',
          if (_files.readOnly)
            'inside an archive, to look at only'
          else if (space != null) ...[
            '${space.text} on the server',
            if (space.trashText.isNotEmpty) space.trashText,
          ],
        ].join(' · '),
        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _list(List<FileEntry> es, {required bool table}) {
    final cs = Theme.of(context).colorScheme, side = BorderSide(color: cs.outlineVariant);
    if (_files.grid) {
      return LayoutBuilder(
        builder: (_, box) {
          final edge = box.maxWidth < 600 ? 12.0 : 16.0;
          _columns = ((box.maxWidth - 2 * edge) / (200 + 12)).ceil(); // as the delegate below counts them
          return CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(edge, 4, edge, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: TintCard.heightOf(context),
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: es.length,
                  itemBuilder: (_, i) => _tile(es[i], CardOf(es[i], _files)),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(edge, 0, edge, 24),
                sliver: SliverToBoxAdapter(child: _foot()),
              ),
            ],
          );
        },
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(table ? 16 : 0, 0, table ? 16 : 0, 24),
      itemCount: es.length + 1,
      itemBuilder: (_, i) {
        if (i == es.length) {
          return Padding(
            padding: EdgeInsets.only(left: table ? 0 : 12),
            child: _foot(),
          );
        }
        final e = es[i];
        if (!table) return _tile(e, ListRowOf(e, _files, more: _more(e)), radius: 0);
        final corners = BorderRadius.vertical(bottom: Radius.circular(i == es.length - 1 ? 12 : 0));
        return Material(
          color: cs.surface,
          borderRadius: corners,
          clipBehavior: Clip.antiAlias,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(left: side, right: side, bottom: side),
              borderRadius: corners,
            ),
            child: _tile(
              e,
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: isDesktop ? 44 : 54),
                child: TableRowOf(e, _files, more: _more(e)),
              ),
              radius: 0,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ListenableBuilder(
      listenable: _files,
      builder: (context, _) {
        final wide = box.maxWidth >= tableFrom(context), table = wide && !_files.grid;
        final es = _files.shown, cs = Theme.of(context).colorScheme;
        final showsLine = es != null && es.isNotEmpty;
        return Column(
          children: [
            ServerStrips(downloads: _files.downloads, place: widget.place),
            if (!widget.bare) _head(wide),
            // The bar of a selection takes the place of the line that is there anyway, so nothing moves away under the
            // mouse between the two clicks of a double-click.
            if (showsLine)
              ListenableBuilder(
                listenable: _files.selection,
                builder: (context, _) {
                  final choosing = !widget.bare && _files.selection.chosen.isNotEmpty;
                  return Container(
                    height: max(50, 30 + MediaQuery.textScalerOf(context).scale(20)), // the same for whatever is in it
                    margin: EdgeInsets.fromLTRB(table ? 16 : 0, table ? 12 : 4, table ? 16 : 0, 0),
                    decoration: BoxDecoration(
                      color: choosing ? cs.primaryContainer : (table ? cs.surface : null),
                      borderRadius: table ? const BorderRadius.vertical(top: Radius.circular(12)) : null,
                      border: table ? Border.all(color: cs.outlineVariant) : null,
                    ),
                    child: choosing
                        ? SelectionBar(_files, _tools)
                        : table
                        ? TableHeading(_files)
                        : _order(wide),
                  );
                },
              ),
            if (_files.error.isNotEmpty && showsLine && !_files.downloads.lost)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'This is the list from last time. ${_files.error}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            Expanded(
              child: FileDrop(
                extensions: FileEntry.subtitleExts,
                label: _dropLabel,
                onDrop: _dropped,
                child: SelectArea(
                  selection: _files.selection,
                  columns: () => _files.grid ? _columns : 1,
                  onOpen: (path) => _tools.open(_files.entry(path)),
                  onMenu: _tools.folderMenu,
                  shortcuts: {
                    ctrl(LogicalKeyboardKey.keyX): () => _tools.take(_files.chosen, cut: true),
                    ctrl(LogicalKeyboardKey.keyC): () => _tools.take(_files.chosen, cut: false),
                    ctrl(LogicalKeyboardKey.keyV): _tools.paste,
                    const SingleActivator(LogicalKeyboardKey.delete): () => _tools.delete(_files.chosen),
                    const SingleActivator(LogicalKeyboardKey.delete, shift: true): () =>
                        _tools.delete(_files.chosen, forever: true),
                    const SingleActivator(LogicalKeyboardKey.f2): () => _tools.rename(_files.chosen),
                    const SingleActivator(LogicalKeyboardKey.backspace): _files.up,
                    const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): _files.up,
                  },
                  child: RefreshIndicator(
                    onRefresh: _files.load,
                    child: es == null
                        ? const Center(child: CircularProgressIndicator())
                        : es.isEmpty
                        ? _none()
                        : _list(es, table: table),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// How many are chosen, and what is done with them most.
class SelectionBar extends StatelessWidget {
  final Files files;
  final FileTools tools;
  const SelectionBar(this.files, this.tools, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale, words = box.maxWidth >= scale(760);
      // The box, the count, ⋮ and the cross come first.
      final room = ((box.maxWidth - 44 - scale(88) - 2 * 48) / 48).floor();
      return _bar(context, words: words, most: max(0, words ? 4 : room));
    },
  );

  Widget _bar(BuildContext context, {required bool words, required int most}) {
    final cs = Theme.of(context).colorScheme, s = files.selection, es = files.chosen;
    if (es.isEmpty) return const SizedBox();
    return Row(
      children: [
        SizedBox(
          width: 44,
          child: SelectBox(value: s.full, onTap: s.full == true ? s.clear : s.pickAll, label: 'Select all'),
        ),
        Expanded(
          child: Text(
            '${es.length} selected',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w600, color: cs.onPrimaryContainer),
          ),
        ),
        for (final a in tools.bar(es, most: most))
          words
              ? TextButton(
                  onPressed: a.onTap,
                  style: TextButton.styleFrom(
                    foregroundColor: a.danger ? cs.error : cs.onPrimaryContainer,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(a.label),
                )
              : IconButton(
                  onPressed: a.onTap,
                  icon: Icon(a.icon, size: 22),
                  tooltip: a.label,
                  color: a.danger ? cs.error : cs.onPrimaryContainer,
                ),
        Builder(
          builder: (b) => IconButton(
            icon: const Icon(Icons.more_vert, size: 20),
            tooltip: 'More',
            color: cs.onPrimaryContainer,
            onPressed: () => tools.menu(es, anchorOf(b)),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.close, size: 20),
          tooltip: 'Clear selection',
          color: cs.onPrimaryContainer,
          onPressed: s.clear,
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}
