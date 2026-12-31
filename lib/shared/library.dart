// Media: one card per folder with something to play, and a page for what is inside. The seasons of a series share a
// card and play one after another. On Android phones the app's top bar has the title and the search ([MediaPage.bare]).
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../state/media.dart';
import '../state/place.dart';
import 'file_actions.dart';
import 'icons.dart';
import 'middle_text.dart';
import 'place_link.dart';
import 'scroll_row.dart';
import 'search_field.dart';
import 'strips.dart';
import 'subtitles.dart';
import 'ui.dart';

/// "Episode 3" or the file's name without its ending.
String nameOf(FileEntry e) => episodeOf(e.name) ?? stemOf(e.name);

FileStyle styleOf(MediaFolder f) => f.music
    ? musicStyle
    : f.files.length > 1
    ? seriesStyle
    : videoStyle;

class MediaPage extends StatelessWidget {
  final Media media;
  final Place place;
  final bool bare;
  const MediaPage({super.key, required this.media, required this.place, this.bare = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([media, place]),
    builder: (context, _) => Column(
      children: [
        ServerStrips(downloads: media.downloads, place: place),
        Expanded(
          child: RefreshIndicator(
            onRefresh: media.load,
            child: media.all == null
                ? _Message(media.error.isEmpty ? null : media.error)
                : place.inside('media').isEmpty
                ? _start(context)
                : media.open == null
                ? _Message(
                    'There is nothing to play here any more.',
                    action: FilledButton(onPressed: () => place.go(const ['media']), child: const Text('All media')),
                  )
                : _FolderPage(media, place, media.open!, bare: bare),
          ),
        ),
      ],
    ),
  );

  void _play(BuildContext context, MediaFolder f) => playFiles(context, media.api, f.files, media.next(f) ?? 0);

  Widget _search() => SearchField(value: media.query, hint: 'Search media', onChanged: (q) => media.query = q);

  Widget _start(BuildContext context) {
    if (media.all!.isEmpty) {
      return _Message(
        media.error.isEmpty ? 'Videos and music you download appear here.' : media.error,
        action: media.error.isEmpty ? AddFirst(place: place) : null,
      );
    }
    final shown = media.shown!, searching = (media.query ?? '').trim().isNotEmpty, going = media.going;
    final wide = MediaQuery.sizeOf(context).width >= 600, pad = wide ? 16.0 : 14.0;
    final chips = !media.mixed
        ? null
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final k in MediaKind.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(k.label),
                      selected: k == media.kind,
                      showCheckmark: false,
                      onSelected: (_) => media.kind = k,
                    ),
                  ),
              ],
            ),
          );
    return CustomScrollView(
      key: const PageStorageKey('media'), // back from a folder, it is where it was
      slivers: [
        if (going.isNotEmpty && !searching)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: LayoutBuilder(
                builder: (context, box) => ScrollRow(
                  height: 40 + MediaQuery.textScalerOf(context).scale(44),
                  count: going.length > 10 ? 10 : going.length,
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  builder: (context, i) => SizedBox(
                    // On a phone the next one peeks in, so it can be seen that there are more.
                    width: going.length == 1 && !wide
                        ? box.maxWidth - 2 * pad
                        : (box.maxWidth - 2 * pad - (wide ? 0 : 28)).clamp(200, 440).toDouble(),
                    child: _GoOn(media, going[i].$1, going[i].$2),
                  ),
                ),
              ),
            ),
          ),
        if (!bare || chips != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 14, pad, 0),
            sliver: SliverToBoxAdapter(
              child: wide && !bare
                  ? Row(
                      children: [
                        Expanded(child: chips ?? const SizedBox()),
                        SizedBox(width: 240, child: _search()),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [if (!bare) _search(), if (!bare && chips != null) const SizedBox(height: 8), ?chips],
                    ),
            ),
          ),
        if (shown.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(48),
              child: Text(
                searching ? 'Nothing is called “${media.query!.trim()}”.' : 'Nothing here.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 14, pad, 24),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 236,
              mainAxisExtent: TintCard.heightOf(context) + 8,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final f = shown[i];
              return _FolderCard(
                key: ValueKey(f.id),
                media,
                f,
                onOpen: () => f.files.length == 1 ? _play(context, f) : place.go(f.address),
                onPlay: () => _play(context, f),
                onMenu: (at) => showContextMenu(context, at, title: f.title, [
                  MenuAction(
                    media.next(f) == null ? 'Play' : 'Continue',
                    icon: Icons.play_arrow,
                    onTap: () => _play(context, f),
                  ),
                  if (f.files.length > 1) MenuAction('Open', icon: Icons.list, onTap: () => place.go(f.address)),
                  MenuAction('Show in Files', icon: Icons.folder_open, onTap: () => place.find(f.files.first.path)),
                ]),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Waiting (null), or why there is nothing.
class _Message extends StatelessWidget {
  final String? text;
  final Widget? action;
  const _Message(this.text, {this.action});

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.all(48),
        child: Column(
          children: [
            if (text == null) const CircularProgressIndicator() else Text(text!, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    ],
  );
}

class _Bar extends StatelessWidget {
  final double value;
  const _Bar(this.value);
  // Not for screen readers: a card would become a progress bar as a whole, and could not be clicked in a browser.
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(value: value, minHeight: 4, borderRadius: BorderRadius.circular(2)),
  );
}

/// Continue watching: where the person is in one folder.
class _GoOn extends StatelessWidget {
  final Media media;
  final MediaFolder f;
  final int i;
  const _GoOn(this.media, this.f, this.i);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, e = f.files[i], seen = media.seen(e);
    final part = f.parts.length < 2 ? '' : f.parts.firstWhere((p) => p.files.contains(e)).label;
    final where = f.files.length == 1 ? '' : [if (part.isNotEmpty) part, nameOf(e)].join(', ');
    final going = seen != null && !seen.done;
    final left = going && seen.total > seen.pos ? '${minutes(seen.total - seen.pos)} left' : '';
    return Semantics(
      button: true,
      label: 'Continue ${[f.title, where, left].where((s) => s.isNotEmpty).join(', ')}',
      excludeSemantics: true,
      onTap: () => playFiles(context, media.api, f.files, i),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => playFiles(context, media.api, f.files, i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  child: const Icon(Icons.play_arrow),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MiddleText(f.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      MiddleText(
                        [
                          if (!going) 'Next: $where' else if (where.isNotEmpty) where,
                          if (left.isNotEmpty) left,
                        ].join(' · '),
                        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                      ),
                      if (going && seen.total > Duration.zero) ...[
                        const SizedBox(height: 6),
                        _Bar(seen.pos.inSeconds / seen.total.inSeconds),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderCard extends StatefulWidget {
  final Media media;
  final MediaFolder f;
  final VoidCallback onOpen, onPlay;
  final void Function(Offset at) onMenu;
  const _FolderCard(this.media, this.f, {super.key, required this.onOpen, required this.onPlay, required this.onMenu});
  @override
  State<_FolderCard> createState() => _FolderCardState();
}

class _FolderCardState extends State<_FolderCard> {
  bool _mouse = false;

  @override
  Widget build(BuildContext context) {
    final f = widget.f, cs = Theme.of(context).colorScheme;
    final progress = widget.media.progress(f), watched = widget.media.watched(f);
    return MouseRegion(
      onEnter: (_) => setState(() => _mouse = true),
      onExit: (_) => setState(() => _mouse = false),
      child: ContextMenuArea(
        onMenu: widget.onMenu,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: widget.onOpen,
            child: Semantics(
              button: true,
              child: TintCard(
                style: styleOf(f),
                over: _mouse
                    ? FilledButton.icon(
                        onPressed: widget.onPlay,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: Text(widget.media.next(f) == null ? 'Play' : 'Continue'),
                      )
                    : null,
                title: MiddleText(f.title, lines: 2, style: const TextStyle(fontWeight: FontWeight.w600)),
                below: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (watched) ...[Icon(Icons.check, size: 15, color: cs.tertiary), const SizedBox(width: 4)],
                        Flexible(
                          child: Text(
                            watched ? 'Watched' : f.contents,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                    if (progress > 0 && !watched) ...[const SizedBox(height: 7), _Bar(progress)],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What is inside one folder, in the order it plays.
class _FolderPage extends StatelessWidget {
  final Media media;
  final Place place;
  final MediaFolder f;
  final bool bare;
  const _FolderPage(this.media, this.place, this.f, {required this.bare});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, next = media.next(f);
    void play([int? i]) => playFiles(context, media.api, f.files, i ?? next ?? 0);
    final label = next == null ? 'Play' : 'Continue';
    var i = 0;
    final rows = <Widget Function()>[
      if (!bare)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
          child: Row(
            children: [
              PlaceLink(
                place: place,
                to: const ['media'],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Text('Media', style: TextStyle(fontSize: 15, color: cs.primary)),
                ),
              ),
              Text('/', style: TextStyle(color: cs.onSurfaceVariant)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: MiddleText(f.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.folder_open),
                tooltip: 'Show in Files',
                onPressed: () => place.find(f.files.first.path),
              ),
              const SizedBox(width: 4),
              FilledButton.icon(onPressed: play, icon: const Icon(Icons.play_arrow, size: 18), label: Text(label)),
            ],
          ),
        ),
      for (final p in f.parts) ...[
        if (p.label.isNotEmpty || f.parts.length > 1)
          () => Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Semantics(
              header: true,
              child: Text(
                p.label.isEmpty ? 'More' : p.label,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
              ),
            ),
          ),
        for (final (n, e) in p.files.indexed)
          (() {
            final at = i++;
            return () => _row(context, e, number: n + 1, now: at == next, onPlay: () => play(at));
          })(),
      ],
    ];
    final list = ListView.builder(
      key: ValueKey('media ${f.id}'),
      padding: EdgeInsets.only(top: bare ? 4 : 0, bottom: bare ? 96 : 24),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i](),
    );
    if (!bare) return list;
    return Stack(
      children: [
        list,
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            heroTag: null, // Downloads has one as well, and all sections stay alive
            onPressed: play,
            icon: const Icon(Icons.play_arrow),
            label: Text(label),
          ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    FileEntry e, {
    required int number,
    required bool now,
    required VoidCallback onPlay,
  }) {
    final cs = Theme.of(context).colorScheme, seen = media.seen(e), done = seen?.done ?? false;
    final going = seen != null && !done && seen.total > Duration.zero, episode = episodeOf(e.name);
    void menu(Offset at) => showContextMenu(context, at, title: e.name, [
      MenuAction('Play', icon: Icons.play_arrow, onTap: onPlay),
      if (e.isVideo)
        MenuAction(
          'Find subtitles…',
          icon: Icons.closed_caption_outlined,
          onTap: () => findSubtitles(context, media.api, e.path),
        ),
      MenuAction('Copy stream link', icon: Icons.link, onTap: () => copyStreamLink(context, media.api, e)),
      MenuAction(saveLabel, icon: saveIcon, onTap: () => saveFiles(context, media.api, [e])),
      MenuAction('Show in Files', icon: Icons.folder_open, onTap: () => place.find(e.path)),
    ]);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: bare ? 0 : 8),
      child: ContextMenuArea(
        onMenu: menu,
        child: Material(
          color: now ? cs.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(bare ? 0 : 12),
          child: InkWell(
            borderRadius: BorderRadius.circular(bare ? 0 : 12),
            onTap: onPlay,
            child: Padding(
              padding: EdgeInsets.fromLTRB(bare ? 16 : 8, 9, 4, 9),
              child: Row(
                children: [
                  RoundIcon(
                    e.isAudio ? musicStyle : seriesStyle,
                    on: now,
                    child: now
                        ? const Icon(Icons.play_arrow, size: 22)
                        : done
                        ? const Icon(Icons.check, size: 20)
                        : ExcludeSemantics(
                            child: Text(
                              '$number',
                              textScaler: TextScaler.noScaling,
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MiddleText(nameOf(e), lines: 2, style: TextStyle(fontWeight: now ? FontWeight.w600 : null)),
                        const SizedBox(height: 2),
                        MiddleText(
                          [
                            if (going)
                              '${minutes(seen.pos)} of ${minutes(seen.total)}'
                            else if (done)
                              'Watched'
                            else
                              fmtBytes(e.size),
                            if (episode != null) e.name,
                          ].join(' · '),
                          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                        ),
                        if (going) ...[
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: _Bar(seen.pos.inSeconds / seen.total.inSeconds),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Builder(
                    builder: (b) => IconButton(
                      icon: const Icon(Icons.more_vert, size: 20),
                      tooltip: 'Actions',
                      onPressed: () => menu(anchorOf(b)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
