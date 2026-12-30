// Selecting with mouse and keyboard, for file lists and grids. With a mouse: click selects, Ctrl and Shift add, a
// double-click opens, dragging takes the selection along. On touch: a tap opens and a long press shows the menu.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/device.dart';
import 'ui.dart';

class Selection extends ChangeNotifier {
  List<String> _ids = const []; // what is shown, in order
  final _chosen = <String>{};
  String? _cursor, _anchor; // where the keyboard is, and where a Shift range starts
  String? _clicked;
  DateTime _at = DateTime(0), _opened = DateTime(0);
  final focus = FocusNode(debugLabel: 'list');

  Set<String> get chosen => _chosen;
  String? get cursor => _cursor;
  bool has(String id) => _chosen.contains(id);

  /// Call with what is shown on every build: what is gone from the list leaves the selection.
  void show(List<String> ids) {
    _ids = ids;
    _chosen.retainAll(ids);
    if (!ids.contains(_cursor)) _cursor = null;
    if (!ids.contains(_anchor)) _anchor = null;
  }

  void clear() => _set(const []);
  void all() => _set(_ids);

  void _set(Iterable<String> ids) {
    _chosen
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  /// [extend] keeps the range from the anchor (Shift), [toggle] adds or removes one (Ctrl).
  void choose(String id, {bool extend = false, bool toggle = false}) {
    focus.requestFocus();
    if (extend && _anchor != null) {
      final a = _ids.indexOf(_anchor!), b = _ids.indexOf(id);
      _cursor = id;
      return _set(_ids.sublist(a < b ? a : b, (a < b ? b : a) + 1));
    }
    _cursor = _anchor = id;
    if (!toggle) return _set([id]);
    if (!_chosen.remove(id)) _chosen.add(id);
    notifyListeners();
  }

  void move(int by, {bool extend = false}) {
    if (_ids.isEmpty) return;
    final i = _cursor == null ? (by > 0 ? 0 : _ids.length - 1) : _ids.indexOf(_cursor!) + by;
    if (i < 0 || i >= _ids.length) return; // at the edge: stay
    choose(_ids[i], extend: extend);
  }

  void _click(String id, VoidCallback open, {required bool mouse}) {
    final now = DateTime.now();
    if (!mouse) {
      // A double tap opens once: its second tap must not open what sits in the same spot of the opened folder.
      if (now.difference(_opened) < kDoubleTapTimeout) return;
      _opened = now;
      return open();
    }
    final keys = HardwareKeyboard.instance;
    final twice = _clicked == id && now.difference(_at) < const Duration(milliseconds: 500);
    _clicked = twice ? null : id;
    _at = now;
    if (twice) return open();
    choose(id, extend: keys.isShiftPressed, toggle: keys.isControlPressed || keys.isMetaPressed);
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }
}

/// Runs [bindings] while [focus] itself has the keyboard, so never while someone types in a text field inside [child].
/// Takes the keyboard whenever its tab is shown.
class Keys extends StatefulWidget {
  final FocusNode focus;
  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;
  const Keys({super.key, required this.focus, required this.bindings, required this.child});
  @override
  State<Keys> createState() => _KeysState();
}

class _KeysState extends State<Keys> {
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = Visibility.of(context);
    if (shown && !_shown && isDesktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? widget.focus.requestFocus() : null);
    }
    _shown = shown;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: widget.focus,
    onKeyEvent: (node, event) {
      if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
      for (final MapEntry(:key, :value) in widget.bindings.entries) {
        if (key.accepts(event, HardwareKeyboard.instance)) {
          value();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: widget.child,
  );
}

/// The list or grid of [SelectTile]s: arrow keys, Enter, Ctrl+A, Escape and the screen's own [shortcuts], and a click or
/// right click on the empty space.
class SelectArea extends StatelessWidget {
  final Selection selection;
  final int Function() columns; // 1 for a list
  final void Function(String id) onOpen;
  final Map<ShortcutActivator, VoidCallback> shortcuts;
  final void Function(Offset at)? onMenu;
  final Widget child;
  const SelectArea({
    super.key,
    required this.selection,
    required this.columns,
    required this.onOpen,
    this.shortcuts = const {},
    this.onMenu,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final s = selection;
    void clear() {
      s.focus.requestFocus();
      s.clear();
    }

    return Keys(
      focus: s.focus,
      bindings: {
        for (final extend in [false, true])
          for (final (key, by) in [
            (LogicalKeyboardKey.arrowRight, () => columns() > 1 ? 1 : 0),
            (LogicalKeyboardKey.arrowLeft, () => columns() > 1 ? -1 : 0),
            (LogicalKeyboardKey.arrowDown, columns),
            (LogicalKeyboardKey.arrowUp, () => -columns()),
          ])
            SingleActivator(key, shift: extend): () => s.move(by(), extend: extend),
        const SingleActivator(LogicalKeyboardKey.enter): () => s.cursor == null ? null : onOpen(s.cursor!),
        const SingleActivator(LogicalKeyboardKey.escape): s.clear,
        ctrl(LogicalKeyboardKey.keyA): s.all,
        ...shortcuts,
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: clear,
        onSecondaryTapDown: onMenu == null
            ? null
            : (d) {
                clear();
                onMenu!(d.globalPosition);
              },
        child: child,
      ),
    );
  }
}

/// One entry of a [SelectArea]. With [dragLabel] the mouse can drag it, and with it the whole selection, onto a
/// `DragTarget<String>`.
class SelectTile extends StatefulWidget {
  final Selection selection;
  final String id;
  final VoidCallback onOpen;
  final void Function(Offset at) onMenu;
  final String Function()? dragLabel;
  final Widget child;
  const SelectTile({
    super.key,
    required this.selection,
    required this.id,
    required this.onOpen,
    required this.onMenu,
    this.dragLabel,
    required this.child,
  });
  @override
  State<SelectTile> createState() => _SelectTileState();
}

class _SelectTileState extends State<SelectTile> {
  // Taps can arrive without their pointer (the web's accessibility layer), so "is this a mouse" is asked of the
  // hover, which only a mouse has.
  bool _mouse = false;
  bool _shown = false; // the keyboard's place was scrolled to

  @override
  Widget build(BuildContext context) {
    final s = widget.selection, cs = Theme.of(context).colorScheme;
    void take() => s.has(widget.id) ? null : s.choose(widget.id);
    final tile = ListenableBuilder(
      listenable: s,
      builder: (context, child) {
        final here = s.cursor == widget.id;
        if (here && !_shown) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            for (final p in [
              ScrollPositionAlignmentPolicy.keepVisibleAtStart,
              ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            ]) {
              Scrollable.ensureVisible(context, alignmentPolicy: p);
            }
          });
        }
        _shown = here;
        return Semantics(
          selected: s.has(widget.id),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: s.has(widget.id) ? cs.primaryContainer : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: child,
          ),
        );
      },
      child: ContextMenuArea(
        onMenu: (at) {
          take();
          widget.onMenu(at);
        },
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          mouseCursor: SystemMouseCursors.basic,
          canRequestFocus: false,
          onHover: (h) => _mouse = h,
          onTap: () => s._click(widget.id, widget.onOpen, mouse: _mouse),
          child: widget.child,
        ),
      ),
    );
    if (widget.dragLabel == null) return tile;
    return _MouseDrag(
      data: widget.id,
      onDragStarted: take,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Builder(
        builder: (_) => Transform.translate(
          offset: const Offset(12, 12),
          child: Material(
            elevation: 4,
            color: cs.primary,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(widget.dragLabel!(), style: TextStyle(color: cs.onPrimary)),
            ),
          ),
        ),
      ),
      child: tile,
    );
  }
}

/// A Draggable for the mouse only: on touch the same movement scrolls.
class _MouseDrag extends Draggable<String> {
  const _MouseDrag({
    required super.child,
    required super.feedback,
    super.data,
    super.onDragStarted,
    super.dragAnchorStrategy,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      ImmediateMultiDragGestureRecognizer(
        supportedDevices: {PointerDeviceKind.mouse},
        allowedButtonsFilter: (b) => b == kPrimaryButton,
      )..onStart = onStart;
}
