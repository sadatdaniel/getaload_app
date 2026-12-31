// Downloads as a web page: a field that is always there; pasting or dropping works anywhere on the page.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../shared/add.dart';
import '../shared/downloads.dart';
import '../shared/select.dart';
import '../shared/ui.dart';
import '../state/downloads.dart';
import '../state/place.dart';

class WebDownloads extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  const WebDownloads({super.key, required this.downloads, required this.place});
  @override
  State<WebDownloads> createState() => _WebDownloadsState();
}

class _WebDownloadsState extends State<WebDownloads> {
  final _box = GlobalKey<AddBoxState>();
  final _keys = FocusNode(debugLabel: 'downloads');

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Keys(
    focus: _keys,
    bindings: {ctrl(LogicalKeyboardKey.keyV): () => _box.currentState?.paste()},
    child: FileDrop(
      extensions: const {'torrent'},
      label: (_) => 'Drop .torrent files to download them',
      onDrop: (files, _) => addTorrents(context, widget.downloads, files),
      child: DownloadList(
        downloads: widget.downloads,
        place: widget.place,
        empty: 'Nothing here yet. Paste a link above, or drop a .torrent file anywhere on this page.',
        top: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: AddBox(key: _box, downloads: widget.downloads, place: widget.place),
        ),
      ),
    ),
  );
}
