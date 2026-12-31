// The list of downloads with its filters, and the details beside it where there is room. The web and Android each put
// their own way of adding one around it.
import 'package:flutter/material.dart';

import '../state/downloads.dart';
import '../state/place.dart';
import 'download_details.dart';
import 'download_row.dart';
import 'download_tools.dart';
import 'ui.dart';
import 'window.dart';

class DownloadList extends StatefulWidget {
  final Downloads downloads;
  final Place place;
  final Widget? top; // stays above the list
  final String empty; // how to add the first one
  final double bottom; // room below the last one, for a button that floats there
  const DownloadList({
    super.key,
    required this.downloads,
    required this.place,
    this.top,
    required this.empty,
    this.bottom = 24,
  });
  @override
  State<DownloadList> createState() => _DownloadListState();
}

class _DownloadListState extends State<DownloadList> with Says {
  Downloads get _all => widget.downloads;

  void _run(Future<void> f) => f.catchError(tell);

  void _clear() {
    final n = _all.clearFinished(tell);
    say(
      context,
      n == 1 ? '1 finished download cleared. Its files stay.' : '$n finished downloads cleared. Their files stay.',
      action: SnackBarAction(label: 'Undo', onPressed: _all.undoClear),
      duration: Downloads.undoFor,
    );
  }

  Widget _title(String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 0, 4),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          ?action,
        ],
      ),
    ),
  );

  Widget _group(List<Download> ds, int i, DownloadTools tools, String? open) => DownloadRow(
    key: ValueKey(ds[i].id),
    ds[i],
    tools,
    first: i == 0,
    last: i == ds.length - 1,
    shown: ds[i].id == open,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_all, widget.place]),
    builder: (context, _) {
      final size = WindowSize.of(context), column = size.width >= 1200;
      final open = size.expanded ? _all.find(widget.place.inside('downloads').firstOrNull ?? '') : null;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (column) ...[SizedBox(width: 208, child: _filters()), const VerticalDivider(width: 1)],
          Expanded(
            child: Align(
              alignment: column ? Alignment.topLeft : Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: column ? 1100 : 900),
                child: Column(
                  children: [
                    if (_all.lost && _all.list != null) _lostStrip(),
                    ?widget.top,
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _all.load,
                        child: _list(open?.id, chips: !column),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (open != null) ...[
            const VerticalDivider(width: 1),
            SizedBox(
              width: size.width >= 1600 ? 420 : 360,
              child: DownloadDetails(
                key: ValueKey(open.id),
                downloads: _all,
                place: widget.place,
                d: open,
                onClose: () => widget.place.go(const ['downloads']),
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _list(String? open, {required bool chips}) {
    final all = _all.list, f = _all.filter;
    if (all == null || all.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: [
          Center(
            child: all == null && _all.error.isEmpty
                ? const CircularProgressIndicator()
                : Text(all == null ? _all.error : widget.empty, textAlign: TextAlign.center),
          ),
          if (all == null && _all.error.isNotEmpty) ...[
            const SizedBox(height: 12),
            Center(
              child: OutlinedButton(onPressed: _all.load, child: const Text('Retry')),
            ),
          ],
        ],
      );
    }
    final tools = DownloadTools(context, _all, widget.place);
    final shown = f == Filter.all ? all : all.where((d) => d.group == f);
    final going = [...shown.where((d) => !d.over)], over = [...shown.where((d) => d.over)];
    final pausable = _all.pausable, paused = _all.paused;
    // Built one by one as they come on screen: there can be hundreds, and they are drawn again every second.
    final items = <Widget Function()>[
      if (chips) _chips,
      if (going.isNotEmpty)
        () => _title(
          f == Filter.all ? 'In progress' : f.label,
          pausable.isNotEmpty
              ? TextButton(onPressed: () => _run(_all.pauseAll()), child: const Text('Pause all'))
              : paused.isNotEmpty
              ? TextButton(onPressed: () => _run(_all.resumeAll()), child: const Text('Resume all'))
              : null,
        ),
      for (var i = 0; i < going.length; i++) () => _group(going, i, tools, open),
      if (over.isNotEmpty)
        () => _title(
          Filter.finished.label,
          over.any((d) => d.finished) ? TextButton(onPressed: _clear, child: const Text('Clear finished')) : null,
        ),
      for (var i = 0; i < over.length; i++) () => _group(over, i, tools, open),
      if (going.isEmpty && over.isEmpty)
        () => const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: Text('None right now.')),
        ),
    ];
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(12, 4, 12, widget.bottom),
      itemCount: items.length,
      itemBuilder: (_, i) => items[i](),
    );
  }

  // Filters without anything in them only take room on a phone.
  Widget _chips() {
    final summary = _all.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Text(
              summary,
              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in Filter.values)
                if (f == Filter.all || f == _all.filter || _all.count(f) > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8, top: 4),
                    child: ChoiceChip(
                      label: Text(f == Filter.all ? f.label : '${f.label} ${_all.count(f)}'),
                      selected: f == _all.filter,
                      showCheckmark: false,
                      onSelected: (_) => _all.filter = f,
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  // The same look as the list of topics in Settings.
  Widget _filters() {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          for (final f in Filter.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Material(
                color: f == _all.filter ? cs.secondaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: Semantics(
                  selected: f == _all.filter,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _all.filter = f,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(child: Text(f.label)),
                          Text(
                            '${_all.count(f)}',
                            style: TextStyle(
                              fontSize: 13,
                              color: f == Filter.attention && _all.count(f) > 0 ? cs.error : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
            child: Text(
              _all.summary.replaceAll(' · ', '\n'),
              style: TextStyle(fontSize: 12.5, height: 1.5, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _lostStrip() {
    final cs = Theme.of(context).colorScheme, at = _all.heardAt;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Icon(Icons.cloud_off, color: cs.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                [
                  "Can't reach your server. Trying again…",
                  if (at != null) 'Last update ${TimeOfDay.fromDateTime(at).format(context)}.',
                  'Downloads on the server continue without you.',
                ].join(' '),
                style: TextStyle(color: cs.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
