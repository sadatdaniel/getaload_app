// The top bar of a phone: the name of the place, the search, and while files are chosen what to do with them.
import 'package:flutter/material.dart';

import '../core/servers.dart';
import '../shared/file_tools.dart';
import '../shared/person.dart';
import '../shared/search_field.dart';
import '../shared/ui.dart';
import '../state/files.dart';
import '../state/media.dart';
import '../state/place.dart';

class PlainBar extends StatelessWidget {
  final String title;
  final Servers servers;
  final Place place;
  const PlainBar({super.key, required this.title, required this.servers, required this.place});

  @override
  Widget build(BuildContext context) => AppBar(title: Text(title), actions: _person(servers, place));
}

List<Widget> _person(Servers servers, Place place) => [
  PersonButton(servers: servers, place: place, small: true, withServers: true),
  const SizedBox(width: 8),
];

Widget _searching(String? value, String hint, ValueChanged<String?> onChanged) => AppBar(
  leading: BackButton(onPressed: () => onChanged(null)),
  titleSpacing: 0,
  title: SearchField(value: value, hint: hint, opened: true, plain: true, onChanged: onChanged),
);

class FilesBar extends StatelessWidget {
  final Files files;
  final Servers servers;
  final Place place;
  const FilesBar({super.key, required this.files, required this.servers, required this.place});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([files, files.selection, place]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme, s = files.selection, tools = FileTools(context, files);
      if (place.section == 'phone') return PlainBar(title: 'Files', servers: servers, place: place);
      if (s.picking) {
        final es = files.chosen;
        return AppBar(
          backgroundColor: cs.primaryContainer,
          foregroundColor: cs.onPrimaryContainer,
          leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Clear selection', onPressed: s.clear),
          title: Text('${es.length} selected', style: TextStyle(color: cs.onPrimaryContainer)),
          actions: [
            // The rest is in the menu: moving, copying, renaming.
            for (final a in tools.bar(es, most: 2))
              IconButton(icon: Icon(a.icon), tooltip: a.label, onPressed: a.onTap),
            Builder(
              builder: (b) => IconButton(
                icon: const Icon(Icons.more_vert),
                tooltip: 'More',
                onPressed: () => tools.menu(es, anchorOf(b)),
              ),
            ),
          ],
        );
      }
      if (files.query != null) return _searching(files.query, 'Search this folder', (q) => files.query = q);
      final top = files.here.top;
      return AppBar(
        leading: top ? null : BackButton(onPressed: place.back),
        title: Text(top ? 'Files' : files.here.name),
        actions: [
          IconButton(icon: const Icon(Icons.search), tooltip: 'Search this folder', onPressed: () => files.query = ''),
          Builder(
            builder: (b) => IconButton(
              icon: const Icon(Icons.more_vert),
              tooltip: 'More',
              onPressed: () => tools.folderMenu(anchorOf(b)),
            ),
          ),
          if (top) ..._person(servers, place),
        ],
      );
    },
  );
}

class MediaBar extends StatelessWidget {
  final Media media;
  final Servers servers;
  final Place place;
  const MediaBar({super.key, required this.media, required this.servers, required this.place});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([media, place]),
    builder: (context, _) {
      if (place.inside('media').isNotEmpty) {
        final open = media.open;
        return AppBar(
          leading: BackButton(onPressed: place.back),
          title: Text(open?.title ?? 'Media'),
          actions: [
            if (open != null)
              IconButton(
                icon: const Icon(Icons.folder_open),
                tooltip: 'Show in Files',
                onPressed: () => place.find(open.files.first.path),
              ),
          ],
        );
      }
      if (media.query != null) return _searching(media.query, 'Search media', (q) => media.query = q);
      return AppBar(
        title: const Text('Media'),
        actions: [
          IconButton(icon: const Icon(Icons.search), tooltip: 'Search media', onPressed: () => media.query = ''),
          ..._person(servers, place),
        ],
      );
    },
  );
}
