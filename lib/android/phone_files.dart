// What concerns the phone itself: files on their way here (in Downloads, like all others) and those that are here (in
// Files).
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/system.dart';
import '../shared/download_row.dart';
import '../shared/download_tools.dart';
import '../shared/icons.dart';
import '../shared/launch.dart';
import '../shared/media.dart';
import '../shared/middle_text.dart';
import '../shared/ui.dart';
import '../state/downloads.dart';
import '../state/phone.dart';

/// Files on their way to this phone; nothing while there are none.
class SavingGroup extends StatelessWidget {
  final DownloadTools tools;
  const SavingGroup(this.tools, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Phone.instance,
    builder: (_, _) {
      final l = Phone.instance.list;
      if (l.isEmpty) return const SizedBox();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 8),
            child: Text('To this phone', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          for (final (i, s) in l.indexed)
            DownloadRow(s.row, _SavingTools(tools, s), key: ValueKey(s.id), first: i == 0, last: i == l.length - 1),
        ],
      );
    },
  );
}

/// The row's buttons and menu, for a file on its way to the phone.
class _SavingTools extends DownloadTools {
  final Saving s;
  _SavingTools(DownloadTools t, this.s) : super(t.context, t.downloads, t.place);

  @override
  List<Tool> visible(Download d) => [
    if (d.failed)
      (label: 'Retry', icon: Icons.refresh, run: () => Phone.instance.resume(s))
    else if (d.paused)
      (label: 'Resume', icon: Icons.play_arrow, run: () => Phone.instance.resume(s))
    else
      (label: 'Pause', icon: Icons.pause, run: () => Phone.instance.pause(s)),
  ];

  @override
  void open(Download d) => visible(d).first.run();

  @override
  void menu(Download d, Offset at) => showContextMenu(context, at, title: d.name, [
    for (final t in visible(d)) MenuAction(t.label, icon: t.icon, onTap: t.run),
    const MenuAction.divider(),
    MenuAction('Cancel', icon: Icons.close, danger: true, onTap: () => Phone.instance.cancel(s)),
  ]);
}

String _name(File f) => f.uri.pathSegments.last;
FileEntry _entry(File f) => FileEntry(name: _name(f), path: f.path);

/// Plays it, with the rest of what is here following, or hands it to an app that can show it.
Future<void> openOnPhone(BuildContext context, File f) async {
  Playable item(File x) => Playable(id: 'file:${x.path}', title: _name(x), url: x.path);
  final media = Phone.instance.files.where((x) => _entry(x).isVideo || _entry(x).isAudio).toList();
  final i = media.indexWhere((x) => x.path == f.path);
  if (i < 0) {
    if (!await openInOtherApp(f.path) && context.mounted) say(context, 'No app on this phone opens this kind of file.');
    return;
  }
  await play(
    context,
    item(f),
    list: Playlist(length: media.length, index: i, open: (n) async => item(media[n]), name: (n) => _name(media[n])),
  );
}

/// "On this phone", in Files.
class PhoneFiles extends StatelessWidget {
  const PhoneFiles({super.key});

  Future<void> _delete(BuildContext context, File f) async {
    final ok = await confirm(
      context,
      title: 'Delete ${_name(f)}?',
      body: const Text('It is deleted from this phone. The file on the server stays.'),
      action: 'Delete',
      danger: true,
    );
    if (ok) await Phone.instance.delete(f);
  }

  void _menu(BuildContext context, File f, Offset at) => showContextMenu(context, at, title: _name(f), [
    MenuAction('Open', icon: Icons.play_arrow, onTap: () => openOnPhone(context, f)),
    MenuAction(
      'Open in another app',
      icon: Icons.open_in_new,
      onTap: () async {
        if (!await openInOtherApp(f.path) && context.mounted) {
          say(context, 'No app on this phone opens this kind of file.');
        }
      },
    ),
    const MenuAction.divider(),
    MenuAction('Delete from this phone', icon: Icons.delete_outline, danger: true, onTap: () => _delete(context, f)),
  ]);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Phone.instance,
      builder: (context, _) {
        final files = Phone.instance.files;
        if (files.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(48),
            child: Text(
              'Nothing here yet. On the server, open a file\'s menu and choose "Save to this phone". You can watch it '
              'without a connection then.',
              textAlign: TextAlign.center,
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: Phone.instance.refresh,
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: files.length,
            itemBuilder: (context, i) {
              final f = files[i], at = f.statSync();
              return ContextMenuArea(
                key: ValueKey(f.path),
                onMenu: (at) => _menu(context, f, at),
                child: InkWell(
                  onTap: () => openOnPhone(context, f),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
                    child: Row(
                      children: [
                        RoundIcon(fileStyle(context, _entry(f))),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MiddleText(_name(f), lines: 2),
                              const SizedBox(height: 2),
                              Text(
                                '${fmtBytes(at.size)} · ${when(at.modified)}',
                                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        Builder(
                          builder: (b) => IconButton(
                            icon: const Icon(Icons.more_vert, size: 20),
                            tooltip: 'Actions',
                            onPressed: () => _menu(context, f, anchorOf(b)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
