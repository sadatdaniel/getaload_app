// What can be done with files: the same for a row's menu, the bar of a selection, the keyboard and dragging. Everything
// says what happened, and moving and renaming can be undone.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/device.dart';
import '../state/files.dart';
import 'file_actions.dart';
import 'media.dart';
import 'pick_folder.dart';
import 'subtitles.dart';
import 'trash.dart';
import 'ui.dart';
import 'viewer.dart' deferred as viewer;

class FileTools {
  final BuildContext context; // the page's: a row can be gone before the answer comes
  final Files files;
  const FileTools(this.context, this.files);

  Api get _api => files.api;
  void _tell(Object what) => say(context, what);

  void open(FileEntry e, {Offset at = Offset.zero}) {
    if (e.dir) return files.go(Folder(e.path, e.archive));
    if (e.isArchive) return files.go(Folder('.', e.path));
    if (e.viewable) return _view(e);
    if (e.isVideo || e.isAudio) return play(e);
    menu([e], at); // nothing opens it: what else can be done
  }

  void _view(FileEntry e) async {
    await viewer.loadLibrary();
    if (context.mounted) await viewer.openViewer(context, _api, e);
  }

  /// Plays it and then the rest of the folder, by name whatever order is shown, or the newest episode would lead to the
  /// one before it.
  void play(FileEntry e) {
    final media = [...?files.entries?.where((f) => f.isVideo || f.isAudio)];
    final i = media.indexWhere((f) => f.path == e.path);
    playFiles(context, _api, i < 0 ? [e] : media, i < 0 ? 0 : i, build: _arriving);
  }

  // A file still downloading is played through the job stream: it waits for missing bytes and, for torrents,
  // fetches the pieces under the playhead first. Reading the file from disk would hit unwritten parts.
  Future<Playable?> _arriving(FileEntry e) async {
    final job = files.arriving(e);
    if (job == null) return null;
    final (id, inside) = job;
    var url = (await _api.signedJobUrl(id)).toString();
    if (inside != null) {
      // A file inside a torrent folder: the stream endpoint picks files by index.
      final all = ((await _api.call('GET', '/v1/jobs/$id/files')) as List? ?? []).cast<Map<String, dynamic>>();
      final i = all.indexWhere((f) => (f['path'] as String? ?? '').endsWith(inside)); // the index is the list position
      if (i < 0) return null;
      url += '&file=$i';
    }
    return Playable(
      id: 'server:${_api.server.url}::${e.path}',
      title: e.name,
      url: url,
      via: _api.server,
      subtitles: await subtitlesOf(_api, e, files.entries ?? []),
      source: {'server': _api.server.url, 'path': e.path, 'archive': ''}, // synced like any server file
    );
  }

  static String what(List<FileEntry> es) => es.length == 1 ? es.first.name : '${es.length} items';

  // ---- menus ----

  MenuAction? _open(List<FileEntry> es) {
    if (es.length != 1) return null;
    final e = es.first;
    void run() => open(e);
    if (e.dir) return MenuAction('Open', icon: Icons.folder_open, shortcut: 'Enter', onTap: run);
    if (e.isArchive) {
      return MenuAction('Show contents', icon: Icons.folder_zip_outlined, shortcut: 'Enter', onTap: run);
    }
    if (e.isVideo || e.isAudio) return MenuAction('Play', icon: Icons.play_arrow, shortcut: 'Enter', onTap: run);
    return e.viewable ? MenuAction('Open', icon: Icons.open_in_new, shortcut: 'Enter', onTap: run) : null;
  }

  MenuAction? _save(List<FileEntry> es) =>
      es.any((e) => e.dir) ? null : MenuAction(saveLabel, icon: saveIcon, onTap: () => saveFiles(context, _api, es));

  MenuAction _moveTo(List<FileEntry> es) =>
      MenuAction('Move to…', icon: Icons.drive_file_move_outlined, onTap: () => moveTo(es));

  MenuAction _delete(List<FileEntry> es) =>
      MenuAction('Delete', icon: Icons.delete_outline, danger: true, shortcut: 'Del', onTap: () => delete(es));

  /// The few that stand in the bar of a selection; the menu has them all. With little room, deleting and saving stay.
  List<MenuAction> bar(List<FileEntry> es, {int most = 4}) {
    final open = _open(es), save = _save(es);
    final move = files.readOnly ? null : _moveTo(es), delete = files.readOnly ? null : _delete(es);
    final kept = [?delete, ?save, ?open, ?move].take(most).toSet();
    return [?open, ?save, ?move, ?delete].where(kept.contains).toList();
  }

  Future<void> menu(List<FileEntry> es, Offset at) {
    final one = es.length == 1, e = es.first, first = _open(es), save = _save(es);
    return showContextMenu(context, at, title: what(es), [
      ?first,
      if (one && e.isVideo && !files.readOnly)
        MenuAction(
          'Find subtitles…',
          icon: Icons.closed_caption_outlined,
          onTap: () => findSubtitles(context, _api, e.path),
        ),
      if (one && (e.isVideo || e.isAudio))
        MenuAction('Copy stream link', icon: Icons.link, onTap: () => copyStreamLink(context, _api, e)),
      ?save,
      if (!files.readOnly) ...[
        if (first != null || save != null) const MenuAction.divider(),
        // Pasting needs a right click or a key, so touch gets the folder picker for both.
        if (isDesktop) ...[
          MenuAction('Cut', icon: Icons.content_cut, shortcut: ctrlKey('X'), onTap: () => take(es, cut: true)),
          MenuAction('Copy', icon: Icons.copy, shortcut: ctrlKey('C'), onTap: () => take(es, cut: false)),
        ],
        _moveTo(es),
        if (!isDesktop) MenuAction('Copy to…', icon: Icons.copy, onTap: () => copyTo(es)),
        if (one) MenuAction('Rename…', icon: Icons.edit_outlined, shortcut: 'F2', onTap: () => rename(es)),
        MenuAction(
          'Copy to Google Drive',
          icon: Icons.add_to_drive,
          onTap: () async => _report(
            es,
            await files.each(es, (e) => _api.toDrive(e.path)),
            'It is being copied. Downloads shows how far it is.',
          ),
        ),
        const MenuAction.divider(),
        _delete(es),
      ],
    ]);
  }

  /// Of the folder itself: a right click on the empty space, or ⋮ on Android.
  void folderMenu(Offset at) => showContextMenu(context, at, [
    if (!files.readOnly) ...[
      MenuAction('New folder…', icon: Icons.create_new_folder_outlined, onTap: newFolder),
      if (files.clip.isNotEmpty) MenuAction('Paste', icon: Icons.content_paste, shortcut: ctrlKey('V'), onTap: paste),
      const MenuAction.divider(),
    ],
    MenuAction(
      'Select all',
      icon: Icons.select_all,
      shortcut: ctrlKey('A'),
      onTap: isDesktop ? files.selection.all : files.selection.pickAll,
    ),
    MenuAction('Refresh', icon: Icons.refresh, onTap: files.load),
    if (files.downloads.hasTrash) MenuAction('Trash', icon: Icons.delete_outline, onTap: trash),
  ]);

  void trash() => showTrash(context, files);

  void sortMenu(Offset at) => showContextMenu(context, at, title: 'Sort by', [
    for (final s in SortBy.values)
      MenuAction(
        s == files.by ? '${s.label} ${files.down ? '↓' : '↑'}' : s.label,
        checked: s == files.by,
        onTap: () => files.sort(s),
      ),
  ]);

  // ---- what they do ----

  void _report(List<FileEntry> es, List<String> failed, [String? done]) {
    if (failed.isNotEmpty) return _tell(_failure(es.length, failed));
    if (done != null) _tell(done);
  }

  static String _failure(int all, List<String> failed) =>
      failed.length == all && all == 1 ? failed.first : '${failed.length} of $all failed. ${failed.first}';

  // Says what was moved, with a way back.
  void _moved(Moved m, String done, {bool undone = false}) {
    final all = m.done.length + m.failed.length;
    if (all == 0) return; // it was there already
    say(
      context,
      m.failed.isEmpty ? done : _failure(all, m.failed),
      duration: const Duration(seconds: 6),
      action: m.done.isEmpty || undone
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () async => _moved(
                await files.relocate([for (final (from, to) in m.done.reversed) (to, from)]),
                'Undone',
                undone: true,
              ),
            ),
    );
  }

  Future<void> move(List<FileEntry> es, String to) async {
    files.selection.clear();
    final where = to == '/' ? 'Home' : to.split('/').last;
    _moved(await files.move(es, to), es.length == 1 ? 'Moved to $where' : '${es.length} items moved to $where');
  }

  Future<void> moveTo(List<FileEntry> es) async {
    final to = await pickFolder(context, _api, 'Move here');
    if (to != null) await move(es, to);
  }

  Future<void> _copy(List<FileEntry> es, String to) async {
    try {
      final failed = await files.copy(es, to);
      _report(es, failed, to == files.here.path ? null : 'Copied to ${to == '/' ? 'Home' : to.split('/').last}');
    } catch (e) {
      _tell(e); // the folder could not be read
    }
  }

  Future<void> copyTo(List<FileEntry> es) async {
    final to = await pickFolder(context, _api, 'Copy here');
    if (to == null) return;
    files.selection.clear();
    await _copy(es, to);
  }

  void take(List<FileEntry> es, {required bool cut}) {
    if (files.readOnly || es.isEmpty) return;
    files.take(es, cut: cut);
    _tell('${what(es)} ${cut ? 'cut' : 'copied'}. Paste in any folder.');
  }

  Future<void> paste() async {
    final es = files.clip;
    if (files.readOnly || es.isEmpty) return;
    if (!files.cut) return _copy(es, files.here.path);
    files.take(const [], cut: false);
    await move(es, files.here.path);
  }

  Future<String?> _ask(String title, String action, {String start = '', int? marked}) {
    final c = TextEditingController(text: start)
      ..selection = TextSelection(baseOffset: 0, extentOffset: marked ?? start.length);
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          selectAllOnFocus: false, // only the name is marked, not its ending
          onSubmitted: (s) => Navigator.pop(d, s.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: Text(action)),
        ],
      ),
    );
  }

  Future<void> newFolder() async {
    final n = await _ask('New folder', 'Create');
    if (n == null || n.isEmpty) return;
    await files.newFolder(n).catchError(_tell);
  }

  Future<void> rename(List<FileEntry> es) async {
    if (files.readOnly || es.length != 1) return;
    final e = es.first, dot = e.dir ? -1 : e.name.lastIndexOf('.');
    final n = await _ask('Rename', 'Rename', start: e.name, marked: dot > 0 ? dot : null);
    if (n == null || n.isEmpty || n == e.name) return;
    files.selection.clear();
    _moved(await files.relocate([(e.path, joined(parentOf(e.path), n))]), 'Renamed');
  }

  /// To the trash, with a way back. [forever], and on servers without one: for good, after asking.
  Future<void> delete(List<FileEntry> es, {bool forever = false}) async {
    if (files.readOnly || es.isEmpty) return;
    if (forever || !files.downloads.hasTrash) return _deleteForGood(es);
    files.selection.clear();
    final Binned(:ids, :failed, :stuck) = await files.delete(es);
    if (failed.isNotEmpty) {
      _tell(_failure(es.length, failed));
    } else if (ids.isNotEmpty && context.mounted) {
      say(
        context,
        ids.length == 1 ? 'Moved to the trash' : '${ids.length} items moved to the trash',
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => files.restore(ids).then((_) => _tell('Undone'), onError: _tell),
        ),
      );
    }
    if (stuck.isNotEmpty) await _deleteForGood(stuck, why: 'There is no room for it in the trash. ');
  }

  Future<void> _deleteForGood(List<FileEntry> es, {String why = ''}) async {
    final ok = await confirm(
      context,
      title: 'Delete ${what(es)}${files.downloads.hasTrash ? ' for good' : ''}?',
      body: Text(
        why +
            (es.any((e) => e.dir)
                ? 'Folders are deleted with everything in them, on the server. This can\'t be undone.'
                : '${es.length == 1 ? 'The file is' : 'The files are'} deleted on the server. This can\'t be undone.'),
      ),
      action: 'Delete',
      danger: true,
    );
    if (ok) _report(es, await files.deleteForGood(es)); // they are gone from the list: that says it
  }
}
