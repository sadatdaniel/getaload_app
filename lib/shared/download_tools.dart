// What can be done with a download: the same for its row, its menu and its details.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/problem.dart';
import '../state/downloads.dart';
import '../state/place.dart';
import 'launch.dart';
import 'media.dart';
import 'ui.dart';

typedef Tool = ({String label, IconData icon, VoidCallback run});

class DownloadTools {
  final BuildContext context; // the page's: a row can be gone before the answer comes
  final Downloads downloads;
  final Place place;
  const DownloadTools(this.context, this.downloads, this.place);

  Api get _api => downloads.api;
  void _tell(Object what) => say(context, what);
  void _run(Future<void> f) => f.catchError(_tell);

  /// What a click on it does: a finished one plays or opens, any other shows its details.
  void open(Download d) => d.over && d.kind != 'copy' ? _run(_openFinished(d)) : details(d);
  void details(Download d) => place.go(['downloads', d.id]);
  void showInFiles(Download d) => place.find(d.path);

  /// The buttons on the row and in the details, at most two.
  List<Tool> visible(Download d) => [
    if (d.failed) ...[
      if (d.problem?.fix case final fix?)
        (
          label: switch (fix) {
            Fix.signInToSite => 'Sign in to the site…',
            Fix.connectDrive => 'Connect Google Drive…',
          },
          icon: Icons.login,
          run: () => place.go([
            'settings',
            switch (fix) {
              Fix.signInToSite => 'adding',
              Fix.connectDrive => 'drive',
            },
          ]),
        ),
      (label: d.retries() == null ? 'Retry' : 'Retry now', icon: Icons.refresh, run: () => _run(downloads.resume(d))),
    ] else if (!d.over)
      d.paused
          ? (label: 'Resume', icon: Icons.play_arrow, run: () => _run(downloads.resume(d)))
          : (label: 'Pause', icon: Icons.pause, run: () => _run(downloads.pause(d)))
    else if (d.kind != 'copy' && d.path.isNotEmpty) ...[
      if (d.playable) (label: 'Play', icon: Icons.play_arrow, run: () => _run(_openFinished(d))),
      (label: 'Show in Files', icon: Icons.folder_open, run: () => showInFiles(d)),
    ],
  ];

  void menu(Download d, Offset at) => showContextMenu(context, at, title: d.name, [
    for (final t in visible(d)) MenuAction(t.label, icon: t.icon, onTap: t.run),
    // What downloads now, and a finished folder that may hold a film. The site's own tool fetches video pages: those
    // can only be played when they are done.
    if (d.running && (d.kind == 'web' || d.kind == 'torrent') && !d.over ||
        d.over && d.kind == 'torrent' && !d.playable)
      MenuAction('Play', icon: Icons.play_circle_outline, onTap: () => _run(_playStream(d))),
    MenuAction('Details', icon: Icons.info_outline, onTap: () => details(d)),
    if (d.waiting) MenuAction('Start next', icon: Icons.vertical_align_top, onTap: () => _run(downloads.startNext(d))),
    if (d.kind == 'torrent' && d.running)
      MenuAction('Verify data', icon: Icons.fact_check_outlined, onTap: () => _run(downloads.verify(d))),
    const MenuAction.divider(),
    MenuAction('Remove…', icon: Icons.delete_outline, danger: true, onTap: () => remove(d)),
  ]);

  Future<void> remove(Download d) async {
    // Unfinished: the partial data is useless on its own, so deleting it is the default (like qBittorrent).
    // A copy to Drive has no files of its own, only the original it uploads: that always stays.
    final copy = d.kind == 'copy';
    var files = !copy && !d.over;
    final ok = await confirm(
      context,
      title: copy ? 'Remove this copy?' : 'Remove download?',
      action: 'Remove',
      body: copy
          ? const Text('The upload stops. Your file on the server stays.')
          : StatefulBuilder(
              builder: (_, set) => CheckboxListTile(
                value: files,
                onChanged: (v) => set(() => files = v ?? false),
                title: const Text('Also delete its files on the server'),
                subtitle: d.over
                    ? (downloads.hasTrash ? const Text('They go to the trash first.') : null)
                    : const Text('Unfinished downloads: the partial data cannot be resumed once removed.'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
    );
    if (!ok) return;
    if (place.inside('downloads').firstOrNull == d.id) place.go(const ['downloads']);
    _run(downloads.remove(d, files: files));
  }

  Future<void> _openFinished(Download d) async {
    if (d.playable) return _playFile(d.path, await _api.list(_parent(d.path)));
    if (d.kind == 'torrent') {
      // Its folder: one film plays, a season or anything else opens.
      final inside = await _api.list(d.path).then<List<FileEntry>?>((l) => l, onError: (_) => null); // null: a file
      final films = inside?.where((e) => e.isVideo).toList();
      if (films?.length == 1) return _playFile(films!.first.path, inside!);
      if (inside != null) return place.go(['files', ...d.path.split('/').skip(1)]);
    }
    showInFiles(d);
  }

  static String _parent(String p) => p.lastIndexOf('/') <= 0 ? '/' : p.substring(0, p.lastIndexOf('/'));

  Future<void> _playFile(String path, List<FileEntry> folder) async {
    final e = folder.where((e) => e.path == path).firstOrNull;
    if (e == null) return _tell("It isn't there any more. It was moved, renamed or deleted.");
    final item = await serverPlayable(_api, e, folder);
    if (context.mounted) await play(context, item);
  }

  // The file a job plays, as a path in the person's folder: the job's own file, or a torrent's largest file (what the
  // job stream plays). Null before the server knows it.
  Future<String?> _streamed(Download d) async {
    if (d.path.isEmpty || d.kind != 'torrent') return d.path.isEmpty ? null : d.path;
    try {
      final fs = ((await _api.call('GET', '/v1/jobs/${d.id}/files')) as List).where((f) => f['priority'] != 'skip');
      return '/${fs.reduce((a, b) => (b['length'] as num) > (a['length'] as num) ? b : a)['path']}';
    } catch (_) {
      return null;
    }
  }

  // Plays through the job stream, which waits for missing bytes (and fetches torrent pieces under the playhead).
  Future<void> _playStream(Download d) async {
    final url = (await _api.signedJobUrl(d.id)).toString(), server = _api.server;
    // The same identity as the file in Files and Media, so all three share one position, one Continue watching
    // entry, and the sync to the person's other devices.
    final file = await _streamed(d);
    if (!context.mounted) return;
    await play(
      context,
      Playable(
        id: file == null ? 'job:${server.url}:${d.id}' : 'server:${server.url}::$file',
        title: d.name,
        url: url,
        via: server,
        source: file == null ? const {} : {'server': server.url, 'path': file, 'archive': ''},
      ),
    );
  }
}
