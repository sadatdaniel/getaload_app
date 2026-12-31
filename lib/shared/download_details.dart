// Everything about one download: beside the list in wide windows, a page of its own in others.
import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../state/downloads.dart';
import '../state/place.dart';
import 'download_row.dart';
import 'download_tools.dart';
import 'peers.dart';
import 'torrent_files.dart';
import 'ui.dart';

class DownloadPage extends StatelessWidget {
  final Downloads downloads;
  final Place place;
  final String id;
  const DownloadPage({super.key, required this.downloads, required this.place, required this.id});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Download')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListenableBuilder(
            listenable: downloads,
            builder: (context, _) {
              final d = downloads.find(id);
              if (d != null) return DownloadDetails(downloads: downloads, place: place, d: d);
              return Center(
                child: downloads.list == null && downloads.error.isEmpty
                    ? const CircularProgressIndicator()
                    : Text(downloads.error.isEmpty ? "This download isn't in the list any more." : downloads.error),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class DownloadDetails extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  final Download d;
  final VoidCallback? onClose; // beside the list
  const DownloadDetails({super.key, required this.downloads, required this.place, required this.d, this.onClose});
  @override
  State<DownloadDetails> createState() => _DownloadDetailsState();
}

enum _Tab { files, peers, trackers }

class _DownloadDetailsState extends State<DownloadDetails> with Says {
  var _tab = _Tab.files;
  List<TorrentFile>? _files; // null: not known (yet)
  bool _asked = false, _busy = false;
  Timer? _timer;

  Download get d => widget.d;

  @override
  void initState() {
    super.initState();
    if (d.kind != 'torrent') return;
    _loadFiles();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_tab == _Tab.files && !_busy && (d.running || _files == null) && Visibility.of(context)) _loadFiles();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _loadFiles() async {
    List<TorrentFile>? files;
    try {
      files = TorrentFile.list(await widget.downloads.api.call('GET', '/v1/jobs/${d.id}/files'));
    } catch (_) {} // a magnet link that isn't running: nobody knows them
    if (!mounted || _busy) return;
    setState(() {
      _files = files ?? _files;
      _asked = true;
    });
  }

  Future<void> _want(Iterable<TorrentFile> files, bool want) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      for (final f in files) {
        f.wanted = want;
      }
    });
    try {
      for (final f in files) {
        await widget.downloads.api.call('PUT', '/v1/jobs/${d.id}/files/${f.index}/priority', {
          'priority': want ? 'normal' : 'skip',
        });
      }
    } catch (e) {
      tell(e);
    }
    _busy = false;
    await _loadFiles();
    await widget.downloads.load(); // its size changed
  }

  String get _kind => switch (d.kind) {
    'torrent' => 'Torrent',
    'video' => 'Video page',
    'copy' => 'Copy to Google Drive',
    _ => 'Web link',
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, muted = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final tools = DownloadTools(context, widget.downloads, widget.place);
    final torrent = d.kind == 'torrent', files = _files;
    final choosable = !d.over && files != null && files.length > 1 && files.every((f) => f.canSkip);
    final details = d.problem?.details ?? '';
    final top = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(d.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
          if (widget.onClose != null)
            IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close), tooltip: 'Close'),
        ],
      ),
      const SizedBox(height: 4),
      Text([_kind, if (d.peers > 0) '${d.peers} peers', 'added ${when(d.added)}'].join(' · '), style: muted),
      DownloadBar(d),
      const SizedBox(height: 6),
      Text(d.status, style: TextStyle(fontSize: 13, color: d.failed ? cs.onErrorContainer : null)),
      if (d.hint.isNotEmpty && d.rate > 0) Text(d.hint, style: muted),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, t) in tools.visible(d).indexed)
            i == 0
                ? FilledButton.icon(onPressed: t.run, icon: Icon(t.icon, size: 18), label: Text(t.label))
                : OutlinedButton.icon(onPressed: t.run, icon: Icon(t.icon, size: 18), label: Text(t.label)),
          OutlinedButton(onPressed: () => tools.remove(d), child: const Text('Remove…')),
        ],
      ),
      if (details.isNotEmpty) ...[
        const SizedBox(height: 16),
        const _Head('What the server said'),
        Text(details, style: muted),
      ],
      if (!d.over && !d.failed && (torrent || d.kind == 'web'))
        SwitchListTile(
          contentPadding: const EdgeInsets.only(top: 8),
          title: const Text('Play while downloading', style: TextStyle(fontSize: 14.5)),
          subtitle: const Text('Fetches the beginning first. The whole download can take longer.'),
          value: d.playsWhileDownloading,
          onChanged: (v) => widget.downloads.playWhileDownloading(d, v).catchError(tell),
        ),
      const SizedBox(height: 12),
      if (d.path.isNotEmpty) ...[const _Head('Folder'), Text(_folder, style: muted), const SizedBox(height: 12)],
      const _Head('Source'),
      Row(
        children: [
          Expanded(child: Text(d.source, style: muted)),
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            tooltip: 'Copy the source',
            onPressed: () => Clipboard.setData(ClipboardData(text: d.source)),
          ),
        ],
      ),
      if (torrent) ...[
        const SizedBox(height: 12),
        Choice<_Tab>(
          options: const [(_Tab.files, 'Files'), (_Tab.peers, 'Peers'), (_Tab.trackers, 'Trackers')],
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
        ),
        const SizedBox(height: 8),
        if (_tab == _Tab.peers) Peers(api: widget.downloads.api, id: d.id),
        if (_tab == _Tab.trackers) Trackers(api: widget.downloads.api, id: d.id),
        if (_tab == _Tab.files && files == null)
          Text(_asked ? 'The files are known once it runs.' : 'Looking inside…', style: muted),
      ],
    ];
    final rows = torrent && _tab == _Tab.files && files != null ? files : const <TorrentFile>[];
    return Material(
      color: cs.surface,
      // Only what is on screen is built: a torrent can have thousands of files.
      child: Copyable(
        child: ListView.builder(
          padding: const EdgeInsets.only(top: 8, bottom: 32),
          itemCount: top.length + (rows.isEmpty ? 0 : rows.length + 2),
          itemBuilder: (_, i) {
            if (i < top.length) {
              final inset = top[i] is Peers ? 4.0 : 20.0; // a group brings 16 of its own
              return Padding(padding: EdgeInsets.fromLTRB(inset, 0, min(inset, 12), 0), child: top[i]);
            }
            i -= top.length;
            if (i == 0) {
              return AllFilesRow(
                rows,
                // Leaving out all of them would be removing the download.
                onChanged: choosable && rows.any((f) => !f.wanted)
                    ? (_) => _want(rows.where((f) => !f.wanted).toList(), true)
                    : null,
              );
            }
            if (i > rows.length) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
                child: Text(choosable ? 'Files without a tick are skipped.' : '', style: muted),
              );
            }
            final f = rows[i - 1];
            final only = f.wanted && rows.where((x) => x.wanted).length == 1;
            return TorrentFileRow(
              f,
              onChanged: choosable && !only && !(f.wanted && f.complete) ? (v) => _want([f], v) : null,
            );
          },
        ),
      ),
    );
  }

  String get _folder {
    final parts = d.path.split('/').where((s) => s.isNotEmpty).toList()..removeLast();
    return ['Files', ...parts].join(' › ');
  }
}

class _Head extends StatelessWidget {
  final String text;
  const _Head(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
  );
}
