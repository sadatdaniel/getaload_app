// The keyboard everywhere on the website: "/" goes to the search, "?" lists the keys.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../shared/search_field.dart';
import '../shared/ui.dart';
import '../state/files.dart';
import '../state/place.dart';

class WebShortcuts extends StatelessWidget {
  final GlobalKey<NavigatorState> navigator;
  final Place place;
  final Files? files; // null while nobody is signed in
  final Widget child;
  const WebShortcuts({
    super.key,
    required this.navigator,
    required this.place,
    required this.files,
    required this.child,
  });

  static bool get _typing {
    final f = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
    return f != null && !f.readOnly;
  }

  bool _search() {
    if (SearchHere.go()) return true;
    // Small windows have a magnifier there: opening the search brings the field.
    if (files == null || place.section != 'files' || navigator.currentState!.canPop()) return false;
    files!.query ??= '';
    return true;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, e) {
      if (e is! KeyDownEvent || _typing) return KeyEventResult.ignored;
      final done = switch (e.character) {
        '/' => _search(),
        '?' => _list(navigator.currentContext!),
        _ => false,
      };
      return done ? KeyEventResult.handled : KeyEventResult.ignored;
    },
    child: child,
  );
}

var _listed = false;

bool _list(BuildContext context) {
  if (!_listed) showShortcuts(context);
  return true;
}

Future<void> showShortcuts(BuildContext context) async {
  _listed = true;
  await showPopup(context, 'Keyboard shortcuts', (_) => const _Shortcuts());
  _listed = false;
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts();

  static final _all = {
    'Everywhere': [
      (['/'], 'Search'),
      (['?'], 'This list'),
      (['Tab'], 'Go to the next button or link'),
      (['Esc'], 'Close what is open, or select nothing'),
    ],
    'Downloads': [
      ([ctrlKey('V')], 'Add the link you copied'),
    ],
    'Files': [
      (['↑', '↓'], 'Go through the list; with Shift select several'),
      (['Enter'], 'Open or play'),
      ([ctrlKey('A')], 'Select all'),
      ([ctrlKey('X'), ctrlKey('C'), ctrlKey('V')], 'Cut, copy, paste'),
      (['F2'], 'Rename'),
      (['Del'], 'Delete'),
      (['Shift+Del'], 'Delete for good, without the trash'),
      (['Backspace'], 'Up one folder'),
    ],
    'Player': [
      (['Space', 'K'], 'Play or pause'),
      (['←', '→'], 'Back or forward (also J and L)'),
      (['↑', '↓'], 'Louder or quieter'),
      (['M'], 'Sound off'),
      (['F'], 'Full screen'),
      (['N', 'P'], 'Next or previous file'),
      (['C'], 'Subtitles and audio'),
      (['V'], 'Next subtitle'),
      (['[', ']'], 'Slower or faster'),
      (['S'], 'Playback settings'),
      (['I'], 'Stats for nerds'),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget key(String k) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cs.outline),
      ),
      child: Text(k, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final MapEntry(key: title, value: rows) in _all.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Text(
                title,
                style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
              ),
            ),
            for (final (keys, what) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(flex: 2, child: Wrap(spacing: 4, runSpacing: 4, children: [for (final k in keys) key(k)])),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: Text(what)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
