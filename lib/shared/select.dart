// The list or grid that shows a [Selection]: clicks, keys, right clicks, long presses, and dragging with the mouse.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/device.dart';
import '../state/selection.dart';
import 'ui.dart';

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
      child: OwnMenu(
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
  final double radius;
  final Widget child;
  const SelectTile({
    super.key,
    required this.selection,
    required this.id,
    required this.onOpen,
    required this.onMenu,
    this.dragLabel,
    this.radius = 12,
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
    final s = widget.selection, cs = Theme.of(context).colorScheme, corners = BorderRadius.circular(widget.radius);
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
            decoration: BoxDecoration(color: s.has(widget.id) ? cs.primaryContainer : null, borderRadius: corners),
            child: child,
          ),
        );
      },
      child: ContextMenuArea(
        onMenu: (at) {
          take();
          widget.onMenu(at);
        },
        onHold: () => s.has(widget.id) ? null : s.pick(widget.id),
        child: InkWell(
          borderRadius: corners,
          mouseCursor: SystemMouseCursors.basic,
          canRequestFocus: false,
          onHover: (h) => _mouse = h,
          onTap: () => s.click(
            widget.id,
            widget.onOpen,
            mouse: _mouse,
            extend: HardwareKeyboard.instance.isShiftPressed,
            toggle: HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed,
          ),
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
