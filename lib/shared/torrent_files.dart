// The files of a torrent with ticks, to leave some out: before it is added, and while it runs.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';

/// [index] is its place in the server's list; the rows are sorted by name.
class TorrentFile {
  final int index;
  final String path;
  final num size, got; // got: -1 when unknown
  bool wanted;
  final bool canSkip; // servers before 0.6 don't say a priority, and never finish a torrent with a file left out
  TorrentFile(this.index, Map<String, dynamic> j)
    : path = j['path'],
      size = j['length'] ?? 0,
      got = j['completed'] ?? -1,
      wanted = j['priority'] != 'skip',
      canSkip = j['priority'] != null;

  bool get complete => got >= size;

  static List<TorrentFile> list(Object? answer) =>
      [for (final (i, f) in ((answer as List?) ?? []).indexed) TorrentFile(i, f)]
        ..sort((a, b) => byName(a.path, b.path));
}

/// The row above them: how many are ticked, and a tick for all.
class AllFilesRow extends StatelessWidget {
  final List<TorrentFile> files;
  final ValueChanged<bool>? onChanged; // null: only to look at
  const AllFilesRow(this.files, {super.key, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final wanted = files.where((f) => f.wanted);
    final size = fmtBytes(wanted.fold<num>(0, (s, f) => s + f.size)), all = wanted.length == files.length;
    return _Row(
      value: all ? true : (wanted.isEmpty ? false : null),
      onChanged: onChanged == null ? null : (_) => onChanged!(!all),
      title: Text(
        all
            ? (files.length == 1 ? '1 file' : 'All ${files.length} files')
            : '${wanted.length} of ${files.length} files',
        style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface),
      ),
      trailing: size,
    );
  }
}

class TorrentFileRow extends StatelessWidget {
  final TorrentFile file;
  final ValueChanged<bool>? onChanged;
  const TorrentFileRow(this.file, {super.key, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final f = file, cs = Theme.of(context).colorScheme;
    final slash = f.path.indexOf('/'); // everything is in one folder named after the torrent: not worth repeating
    return _Row(
      value: f.wanted,
      onChanged: onChanged == null ? null : (v) => onChanged!(v == true),
      title: Text(
        slash < 0 ? f.path : f.path.substring(slash + 1),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: f.wanted ? cs.onSurface : cs.onSurfaceVariant), // also when it can't be changed
      ),
      trailing: f.wanted && f.got > 0 && !f.complete
          ? '${(f.got * 100 / f.size).floor()}% of ${fmtBytes(f.size)}'
          : fmtBytes(f.size),
    );
  }
}

class _Row extends StatelessWidget {
  final bool? value;
  final ValueChanged<bool?>? onChanged;
  final Widget title;
  final String trailing;
  const _Row({required this.value, required this.onChanged, required this.title, required this.trailing});

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    value: value,
    tristate: true,
    onChanged: onChanged,
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    title: title,
    secondary: Text(trailing, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}
