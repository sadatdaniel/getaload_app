// What was deleted on the server and can still come back.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/problem.dart';
import '../state/files.dart';
import 'icons.dart';
import 'middle_text.dart';
import 'ui.dart';

Future<void> showTrash(BuildContext context, Files files) =>
    showPanel(context, (_) => _Trash(files, (what) => say(context, what)));

class _Trash extends StatefulWidget {
  final Files files;
  final void Function(Object what) tell; // on the page: this window may be closed by then
  const _Trash(this.files, this.tell);
  @override
  State<_Trash> createState() => _TrashState();
}

class _TrashState extends State<_Trash> {
  ({int days, List<Deleted> items})? _trash;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _trash = await widget.files.api.trash();
      _error = '';
    } catch (e) {
      _error = explain(e).text;
    }
    if (mounted) setState(() {});
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      widget.tell(e);
    }
    Api.filesChanged.value++;
    if (mounted) await _load();
  }

  static String _in(String path) => parentOf(path) == '/' ? 'Home' : parentOf(path).substring(1);

  void _restore(Deleted d) => _do(() async {
    final path = await widget.files.api.restore(d.id);
    widget.tell('${path.split('/').last} is back in ${_in(path)}');
  });

  Future<void> _drop(Deleted? d) async {
    final ok = await confirm(
      context,
      title: d == null ? 'Empty the trash?' : 'Delete ${d.entry.name} for good?',
      body: const Text('This can\'t be undone.'),
      action: d == null ? 'Empty the trash' : 'Delete',
      danger: true,
    );
    if (ok) await _do(() => widget.files.api.emptyTrash(d?.id));
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);
    final items = _trash?.items ?? const [], total = items.fold<num>(0, (n, d) => n + d.entry.size);
    return Panel(
      title: 'Trash',
      content: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: _trash == null
                ? _error.isEmpty
                      ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
                      : Text(_error)
                : Text(
                    items.isEmpty
                        ? 'Nothing in it. What you delete stays here for ${_trash!.days} days.'
                        : 'Deleted files stay here for ${_trash!.days} days. When a download needs the room, the oldest '
                              'go earlier.',
                    style: muted,
                  ),
          ),
          for (final d in items)
            ListTile(
              contentPadding: const EdgeInsets.only(left: 20, right: 8),
              leading: RoundIcon(fileStyle(context, d.entry)),
              title: MiddleText(d.entry.name),
              subtitle: Text(
                '${fmtBytes(d.entry.size)} · ${when(d.at)} · from ${_in(d.entry.path)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(onPressed: () => _restore(d), icon: const Icon(Icons.undo), tooltip: 'Put back'),
                  IconButton(
                    onPressed: () => _drop(d),
                    icon: const Icon(Icons.delete_forever_outlined),
                    tooltip: 'Delete for good',
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        if (items.isNotEmpty)
          OutlinedButton(onPressed: () => _drop(null), child: Text('Empty the trash (${fmtBytes(total)})')),
      ],
    );
  }
}
