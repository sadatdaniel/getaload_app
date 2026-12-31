// How one file looks: a row of the table (wide pages), a row of the list (phones), or a card.
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../state/files.dart';
import '../state/selection.dart';
import 'icons.dart';
import 'middle_text.dart';

/// "Downloading 62%", or null for a file that is all there.
String? arrivingText(FileStatus? s, FileEntry e) => s?.percent == null
    ? (e.ext == 'part' ? 'Not complete' : null)
    : s!.percent! < 0
    ? 'Not complete'
    : 'Downloading ${s.percent}%';

/// The box that chooses one entry, or all.
class SelectBox extends StatelessWidget {
  final bool? value; // null: some of them
  final VoidCallback onTap;
  final String label;
  const SelectBox({super.key, required this.value, required this.onTap, required this.label});

  @override
  Widget build(BuildContext context) => Checkbox(
    value: value,
    tristate: true,
    onChanged: (_) => onTap(),
    semanticLabel: label,
    side: BorderSide(color: Theme.of(context).colorScheme.onSurfaceVariant, width: 1.5),
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

class FileText extends StatelessWidget {
  final FileEntry e;
  final FileStatus? status;
  final bool wide; // everything on one line; the size and the date have columns of their own
  const FileText(this.e, this.status, {super.key, this.wide = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, arriving = arrivingText(status, e);
    final small = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
    final cloud = status?.cloud ?? false
        ? Tooltip(
            message: 'Copied to Google Drive',
            triggerMode: TooltipTriggerMode.manual,
            child: Icon(Icons.cloud_done_outlined, size: 16, color: cs.onSurfaceVariant),
          )
        : null;
    final now = arriving == null
        ? null
        : Text(
            arriving,
            style: small.copyWith(color: cs.primary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    if (wide) {
      return Row(
        children: [
          Flexible(child: MiddleText(e.name)),
          if (now != null) ...[const SizedBox(width: 10), now],
          if (cloud != null) ...[const SizedBox(width: 8), cloud],
        ],
      );
    }
    final at = e.modTime == null ? '' : when(e.modTime!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MiddleText(e.name, lines: 2),
        const SizedBox(height: 2),
        Row(
          children: [
            Flexible(
              child:
                  now ??
                  Text(
                    [if (!e.dir) fmtBytes(e.size), if (at.isNotEmpty) e.dir ? capital(at) : at].join(' · '),
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            ),
            if (cloud != null) ...[const SizedBox(width: 6), cloud],
          ],
        ),
      ],
    );
  }
}

const _box = 44.0, _icon = 36.0, _more = 48.0;
double _size(BuildContext c) => MediaQuery.textScalerOf(c).scale(84);
double _date(BuildContext c) => MediaQuery.textScalerOf(c).scale(132);

/// How wide a page must be for the table; large text needs more.
double tableFrom(BuildContext context) => MediaQuery.textScalerOf(context).scale(600);

/// The first line of the table: a click sorts, the same again turns it round.
class TableHeading extends StatelessWidget {
  final Files files;
  const TableHeading(this.files, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget heading(SortBy s) {
      final on = files.by == s;
      return Semantics(
        button: true,
        label: '${s.label}, ${on ? 'sorted, ${files.down ? 'descending' : 'ascending'}' : 'sort'}',
        excludeSemantics: true,
        onTap: () => files.sort(s),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => files.sort(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    s.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: on ? cs.onSurface : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (on) ...[
                  const SizedBox(width: 4),
                  Icon(files.down ? Icons.arrow_downward : Icons.arrow_upward, size: 14, color: cs.onSurface),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final s = files.selection;
    return Row(
      children: [
        SizedBox(
          width: _box,
          child: SelectBox(value: false, onTap: s.pickAll, label: 'Select all'),
        ),
        const SizedBox(width: _icon),
        Expanded(child: heading(SortBy.name)),
        SizedBox(width: _size(context), child: heading(SortBy.size)),
        SizedBox(width: _date(context), child: heading(SortBy.modified)),
        const SizedBox(width: _more),
      ],
    );
  }
}

class TableRowOf extends StatelessWidget {
  final FileEntry e;
  final Files files;
  final Widget more;
  const TableRowOf(this.e, this.files, {super.key, required this.more});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final (glyph, color) = fileStyle(context, e);
    Widget cell(String text, double width) => SizedBox(
      width: width,
      child: Text(text, style: small, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return Row(
      children: [
        SizedBox(width: _box, child: PickBox(files.selection, e)),
        SizedBox(
          width: _icon,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Icon(glyph, size: 22, color: color),
          ),
        ),
        Expanded(
          child: Padding(padding: const EdgeInsets.only(right: 16), child: FileText(e, files.statusOf(e), wide: true)),
        ),
        cell(e.dir ? '' : fmtBytes(e.size), _size(context)),
        cell(e.modTime == null ? '' : capital(when(e.modTime!)), _date(context)),
        SizedBox(width: _more, child: more),
      ],
    );
  }
}

/// The box of one entry.
class PickBox extends StatelessWidget {
  final Selection selection;
  final FileEntry e;
  const PickBox(this.selection, this.e, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (_, _) =>
        SelectBox(value: selection.has(e.path), onTap: () => selection.pick(e.path), label: 'Select ${e.name}'),
  );
}

/// A row on a phone. While choosing, a tick takes the place of the symbol.
class ListRowOf extends StatelessWidget {
  final FileEntry e;
  final Files files;
  final Widget more;
  const ListRowOf(this.e, this.files, {super.key, required this.more});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
    child: Row(
      children: [
        ListenableBuilder(
          listenable: files.selection,
          builder: (_, _) {
            final on = files.selection.picking && files.selection.has(e.path);
            return RoundIcon(fileStyle(context, e), on: on, child: on ? const Icon(Icons.check, size: 20) : null);
          },
        ),
        const SizedBox(width: 14),
        Expanded(child: FileText(e, files.statusOf(e))),
        ListenableBuilder(
          listenable: files.selection,
          // Keeps its place, so no name gets longer or shorter when choosing starts.
          builder: (_, child) => Visibility(
            visible: !files.selection.picking,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: child!,
          ),
          child: more,
        ),
      ],
    ),
  );
}

class CardOf extends StatelessWidget {
  final FileEntry e;
  final Files files;
  const CardOf(this.e, this.files, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = files.selection, status = files.statusOf(e), arriving = arrivingText(status, e);
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: s,
      builder: (_, _) => TintCard(
        style: fileStyle(context, e),
        on: s.has(e.path),
        corner: s.picking ? PickBox(s, e) : null,
        title: MiddleText(e.name, lines: 2, style: const TextStyle(fontSize: 13.5)),
        below: Text(
          arriving ?? (e.dir ? (e.modTime == null ? '' : capital(when(e.modTime!))) : fmtBytes(e.size)),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: arriving == null ? cs.onSurfaceVariant : cs.primary),
        ),
      ),
    );
  }
}
