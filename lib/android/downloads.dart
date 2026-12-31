// Downloads as an Android screen: an Add button that opens a sheet, which links from other apps open too. Tapped
// notifications arrive here as well.
import 'package:flutter/material.dart';

import '../core/incoming.dart';
import '../shared/add.dart';
import '../shared/download_tools.dart';
import '../shared/downloads.dart';
import '../shared/ui.dart';
import '../state/downloads.dart';
import '../state/phone.dart';
import '../state/place.dart';
import 'phone_files.dart';

class AndroidDownloads extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  const AndroidDownloads({super.key, required this.downloads, required this.place});
  @override
  State<AndroidDownloads> createState() => _AndroidDownloadsState();
}

class _AndroidDownloadsState extends State<AndroidDownloads> {
  late final _tools = DownloadTools(context, widget.downloads, widget.place);

  @override
  void initState() {
    super.initState();
    shared.addListener(_shared);
    opened.addListener(_opened);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shared();
      _opened();
    });
  }

  @override
  void dispose() {
    shared.removeListener(_shared);
    opened.removeListener(_opened);
    super.dispose();
  }

  // A notification was tapped: what it is about opens, as a tap on it in its list would.
  Future<void> _opened() async {
    final what = opened.value;
    if (what == null || !mounted) return;
    opened.value = null;
    Navigator.popUntil(context, (r) => r.isFirst);
    if (what.startsWith('phone:')) {
      widget.place.go(const ['phone']);
      await Phone.instance.refresh(); // the app may just have started
      if (!mounted) return;
      final f = Phone.instance.files.where((f) => 'phone:${f.uri.pathSegments.last}' == what).firstOrNull;
      if (f != null) await openOnPhone(context, f);
      return;
    }
    widget.place.go(const ['downloads']);
    if (!what.startsWith('download:')) return;
    await widget.downloads.load(); // the app may just have started, with the list of last time
    final d = widget.downloads.find(what.substring(9));
    if (d != null && mounted) _tools.open(d);
  }

  // Something another app handed over: links go into the sheet, a .torrent shows what is inside.
  void _shared() {
    final s = shared.value;
    if (s == null || !mounted) return;
    shared.value = null;
    if (s.torrent case final t?) {
      addTorrents(context, widget.downloads, [t], ask: true);
    } else {
      _add(s.links);
    }
  }

  void _add([String links = '']) => showPanel(
    context,
    (c) => Panel(
      title: 'Add a download',
      content: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: AddBox(
          downloads: widget.downloads,
          place: widget.place,
          sheet: true,
          links: links,
          onDone: () => Navigator.pop(c),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    floatingActionButton: FloatingActionButton.extended(
      heroTag: null, // Media has one as well, and all sections stay alive
      onPressed: _add,
      icon: const Icon(Icons.add),
      label: const Text('Add'),
    ),
    body: DownloadList(
      downloads: widget.downloads,
      place: widget.place,
      empty: 'Nothing here yet. Tap Add, or share a link to GetALoad from another app.',
      bottom: 88,
      first: SavingGroup(_tools),
    ),
  );
}
