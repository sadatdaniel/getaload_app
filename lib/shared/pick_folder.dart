import 'package:flutter/material.dart';

import '../core/api.dart';
import '../state/files.dart' show parentOf;
import 'icons.dart';
import 'ui.dart';

/// Lets the user pick a server folder (for move), or with [file] a file it accepts. Returns its path, or null.
Future<String?> pickFolder(
  BuildContext context,
  Api api,
  String action, {
  bool Function(FileEntry e)? file,
  String start = '/',
}) {
  var dir = start;
  return showPanel<String>(
    context,
    (d) => StatefulBuilder(
      builder: (d, set) => Panel(
        title: dir == '/' ? 'Home' : dir.substring(1).replaceAll('/', ' › '),
        content: SizedBox(
          height: 360, // the same for every folder, so nothing jumps; less when the window is lower
          child: FutureBuilder<List<FileEntry>>(
            key: ValueKey(dir),
            future: api.list(dir),
            builder: (_, snap) {
              if (!snap.hasData) {
                return Center(child: snap.hasError ? Text('${snap.error}') : const CircularProgressIndicator());
              }
              final dirs = snap.data!.where((e) => e.dir).toList();
              return ListView(
                children: [
                  if (dir != '/')
                    ListTile(
                      leading: const Icon(Icons.arrow_upward),
                      title: const Text('..'),
                      onTap: () => set(() => dir = parentOf(dir)),
                    ),
                  for (final e in dirs)
                    ListTile(
                      leading: Icon(Icons.folder, color: Theme.of(d).colorScheme.primary),
                      title: Text(e.name),
                      onTap: () => set(() => dir = e.path),
                    ),
                  if (file != null)
                    for (final e in snap.data!.where(file))
                      ListTile(
                        leading: Icon(fileStyle(d, e).$1),
                        title: Text(e.name),
                        onTap: () => Navigator.pop(d, e.path),
                      ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          if (file == null) FilledButton(onPressed: () => Navigator.pop(d, dir), child: Text(action)),
        ],
      ),
    ),
  );
}
