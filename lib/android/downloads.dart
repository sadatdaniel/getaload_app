// Downloads as an Android screen: an Add button that opens a sheet, which links from other apps open too.
import 'package:flutter/material.dart';

import '../core/incoming.dart';
import '../shared/add.dart';
import '../shared/downloads.dart';
import '../shared/phone.dart';
import '../shared/ui.dart';
import '../state/downloads.dart';
import '../state/place.dart';

class AndroidDownloads extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  const AndroidDownloads({super.key, required this.downloads, required this.place});
  @override
  State<AndroidDownloads> createState() => _AndroidDownloadsState();
}

class _AndroidDownloadsState extends State<AndroidDownloads> {
  bool _phone = false;

  @override
  void initState() {
    super.initState();
    shared.addListener(_shared);
    WidgetsBinding.instance.addPostFrameCallback((_) => _shared());
  }

  @override
  void dispose() {
    shared.removeListener(_shared);
    super.dispose();
  }

  // Something another app handed over: links go into the sheet, a .torrent shows what is inside.
  void _shared() {
    final s = shared.value;
    if (s == null || !mounted) return;
    shared.value = null;
    setState(() => _phone = false);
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
    floatingActionButton: _phone
        ? null
        : FloatingActionButton.extended(
            heroTag: null, // Media has one as well, and all sections stay alive
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
    body: Column(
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
          child: IndexedStack(
            index: _phone ? 1 : 0,
            children: [
              DownloadList(
                downloads: widget.downloads,
                place: widget.place,
                empty: 'Nothing here yet. Tap Add, or share a link to GetALoad from another app.',
                bottom: 88,
              ),
              const PhoneView(),
            ],
          ),
        ),
      ],
    ),
  );
}
