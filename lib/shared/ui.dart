// Shared desktop-style UI: context menus (macOS/GNOME/Windows-like), GNOME-style settings groups, dialogs.
import 'dart:async' show scheduleMicrotask;
import 'dart:math' show max;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/device.dart';
import '../core/problem.dart';
import '../state/place.dart';
import 'window.dart';

/// Text in [child] can be selected and copied.
class Copyable extends StatelessWidget {
  final Widget child;
  const Copyable({super.key, required this.child});

  // On the web Flutter leaves these keys to the browser, which knows nothing of the selection.
  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: {
      ctrl(LogicalKeyboardKey.keyC): CopySelectionTextIntent.copy,
      ctrl(LogicalKeyboardKey.keyA): const SelectAllTextIntent(SelectionChangedCause.keyboard),
    },
    child: SelectionArea(child: child),
  );
}

/// One short message at the bottom of the screen. An error (anything but text) is put into plain words.
void say(BuildContext context, Object what, {SnackBarAction? action, Duration duration = const Duration(seconds: 4)}) {
  if (!context.mounted) return;
  final text = what is String ? what : explain(what).text;
  ScaffoldMessenger.of(context)
    ..clearSnackBars() // the newest counts, with its Undo
    ..showSnackBar(
      SnackBar(
        content: Copyable(child: Text(text)),
        action: action,
        duration: duration,
        persist: false,
      ),
    );
}

/// [say] for a screen that may have been closed meanwhile.
mixin Says<T extends StatefulWidget> on State<T> {
  void tell(Object what) => mounted ? say(context, what) : null;
}

/// One row of a context menu. [checked] draws a check mark (for choices such as download mode).
class MenuAction {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool danger, checked, divider;
  final String? shortcut; // the key that does the same, shown at the right on computers
  const MenuAction(this.label, {this.icon, this.onTap, this.danger = false, this.checked = false, this.shortcut})
    : divider = false;
  const MenuAction.divider()
    : label = '',
      icon = null,
      onTap = null,
      danger = false,
      checked = false,
      shortcut = null,
      divider = true;
}

// Whether the last press was a finger's. Not decided by the device: a tablet can have a mouse, a laptop a touch screen.
bool _finger = !isDesktop, _watching = false;
bool _own = false; // the mouse is over an [OwnMenu]

// Hears of it after everything the mouse is on did.
void _press(PointerEvent e) {
  if (e is PointerDownEvent) _finger = e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.stylus;
  if (e is! PointerHoverEvent) return;
  ownMenu(_own);
  _own = false;
}

/// Where a right click opens a menu of ours. Everywhere else it is the browser's: Back, Paste, Open link in a new tab.
/// Decided while the mouse moves: the browser opens its menu before the app hears of the click.
class OwnMenu extends StatelessWidget {
  final Widget child;
  const OwnMenu({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      kIsWeb ? Listener(onPointerHover: (_) => _own = true, behavior: HitTestBehavior.opaque, child: child) : child;
}

/// Call at start, so menus know whether they are opened by a finger or a mouse.
void watchPresses() {
  if (!_watching) GestureBinding.instance.pointerRouter.addGlobalRoute(_press);
  _watching = true;
}

// Fingers get a sheet at the bottom with rows they can hit, in reach of the thumb.
Future<void> _menuSheet(BuildContext context, List<MenuAction> items, String? title) async {
  final cs = Theme.of(context).colorScheme;
  final chosen = await showModalBottomSheet<MenuAction>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true, // as tall as its rows, not half the screen
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
              ),
            ),
          for (final a in items)
            if (a.divider)
              const Divider(height: 9, indent: 20, endIndent: 20)
            else
              ListTile(
                minTileHeight: 48,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: a.checked
                    ? Icon(Icons.check, color: cs.primary)
                    : a.icon == null
                    ? const SizedBox(width: 24)
                    : Icon(a.icon, color: a.danger ? cs.error : cs.onSurfaceVariant),
                title: Text(a.label, style: TextStyle(color: a.danger ? cs.error : null)),
                selected: a.checked,
                selectedColor: cs.onSurface,
                onTap: () => Navigator.pop(c, a),
              ),
        ],
      ),
    ),
  );
  chosen?.onTap?.call();
}

/// Opens the menu of an item: compact at [at] (global position) for a mouse, a sheet for fingers. By right click, long
/// press or a ⋮ button.
Future<void> showContextMenu(BuildContext context, Offset at, List<MenuAction> items, {String? title}) async {
  if (_finger) return _menuSheet(context, items, title);
  final cs = Theme.of(context).colorScheme;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final pos = RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size);
  // The menu's backdrop swallows the click that closes it. A right click elsewhere should open that item's menu, as on
  // any desktop, so it is noted here and sent again once this menu is gone.
  Offset? again;
  void watch(PointerEvent e) {
    ownMenu(true); // also on the backdrop
    if (e is PointerDownEvent) again = e.buttons == kSecondaryButton ? e.position : null;
  }

  // Once the click that opened this menu is over, or it would count as one elsewhere and open the menu again.
  scheduleMicrotask(() => GestureBinding.instance.pointerRouter.addGlobalRoute(watch));
  final chosen = await showMenu<int>(
    context: context,
    position: pos,
    color: cs.surface,
    elevation: 8,
    shadowColor: Colors.black26,
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
    constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: cs.outlineVariant),
    ),
    items: [
      if (title != null)
        PopupMenuItem<int>(
          enabled: false,
          height: 30,
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
          ),
        ),
      for (final (i, a) in items.indexed)
        if (a.divider)
          const PopupMenuDivider(height: 9)
        else
          PopupMenuItem<int>(
            value: i,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: a.checked
                      ? Icon(Icons.check, size: 16, color: cs.primary)
                      : (a.icon != null
                            ? Icon(a.icon, size: 16, color: a.danger ? cs.error : cs.onSurfaceVariant)
                            : null),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(a.label, style: TextStyle(fontSize: 13.5, color: a.danger ? cs.error : cs.onSurface)),
                ),
                if (a.shortcut != null) Text(a.shortcut!, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
    ],
  );
  GestureBinding.instance.pointerRouter.removeGlobalRoute(watch);
  if (chosen != null) return items[chosen].onTap?.call();
  final at2 = again;
  if (at2 == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    for (final e in [
      PointerDownEvent(pointer: _resent, position: at2, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton),
      PointerUpEvent(pointer: _resent, position: at2, kind: PointerDeviceKind.mouse),
    ]) {
      GestureBinding.instance.handlePointerEvent(e);
    }
  });
}

const _resent = 1 << 30; // a pointer id no real pointer reaches

/// Where a ⋮ button sits, so its menu opens next to it.
Offset anchorOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox;
  return box.localToGlobal(box.size.bottomLeft(Offset.zero));
}

/// Wraps an entry so right click (desktop, web) and long press (touch) open its context menu where it happened. With
/// [onHold] a long press does that instead.
class ContextMenuArea extends StatelessWidget {
  final Widget child;
  final void Function(Offset at) onMenu;
  final VoidCallback? onHold;
  const ContextMenuArea({super.key, required this.child, required this.onMenu, this.onHold});

  @override
  Widget build(BuildContext context) => OwnMenu(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (d) => onMenu(d.globalPosition),
      child: GestureDetector(
        // Not for the mouse: holding its button is the start of a drag.
        supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
        onLongPressStart: (d) {
          if (onHold == null) return onMenu(d.globalPosition);
          Feedback.forLongPress(context); // Android: the phone answers with a short buzz
          onHold!();
        },
        child: child,
      ),
    ),
  );
}

/// A GNOME (libadwaita) style group: a small bold title above a rounded panel of rows separated by hairlines.
class SettingsGroup extends StatelessWidget {
  final String? title, description;
  final List<Widget> children;
  const SettingsGroup({super.key, this.title, this.description, required this.children});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = children.where((w) => w is! SizedBox || w.height != 0).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Text(title!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ),
          if (description != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(description!, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Column(
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: cs.outlineVariant),
                    r,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A settings row: title (and subtitle) on the left, the control on the right; or the control below when wide.
class SettingsRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing, below;
  final VoidCallback? onTap;
  final bool danger;
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.below,
    this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Small controls (switches, icons, short text) always sit on the right. Wide ones (choices, sliders,
    // buttons) move under the label on narrow screens instead of squeezing the text into a sliver.
    // Compact controls (a switch, an icon, a text button, a menu) always sit on the right.
    final small =
        trailing is Switch ||
        trailing is IconButton ||
        trailing is Text ||
        trailing is TextButton ||
        trailing is PopupMenuButton;
    return LayoutBuilder(
      builder: (context, box) {
        final stack = trailing != null && !small && box.maxWidth < 560;
        final label = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(fontSize: 14.5, color: danger ? cs.error : cs.onSurface)),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(subtitle!, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              ),
          ],
        );
        // Its own element for screen readers; otherwise a group with one row reads as one big button, heading included.
        return Semantics(
          container: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: label),
                      if (trailing != null && !stack) ...[
                        const SizedBox(width: 12),
                        // A long value (an address, a peer count) wraps instead of pushing the label off screen.
                        Flexible(
                          child: Align(alignment: Alignment.centerRight, child: trailing!),
                        ),
                      ],
                      if (onTap != null && trailing == null) Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
                    ],
                  ),
                  if (stack)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Align(alignment: Alignment.centerLeft, child: trailing!),
                    ),
                  if (below != null) Padding(padding: const EdgeInsets.only(top: 8), child: below!),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A row of mutually exclusive choices that looks like a GNOME/macOS segmented control.
class Choice<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  const Choice({super.key, required this.options, required this.value, required this.onChanged});

  // Joined buttons when the labels fit on one line; otherwise chips that wrap, so words never break mid-word
  // (narrow phones, large system font).
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = Theme.of(context).textTheme.labelLarge; // what SegmentedButton labels use
      final scaler = MediaQuery.textScalerOf(context);
      final widest = options.fold<double>(0, (w, o) {
        final tp = TextPainter(
          text: TextSpan(text: o.$2, style: style),
          textScaler: scaler,
          textDirection: TextDirection.ltr,
        )..layout();
        return max(w, tp.width + 40); // the segment's padding and border
      });
      // Every segment is as wide as the widest one.
      if (widest * options.length <= box.maxWidth) {
        return SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final (v, l) in options) ButtonSegment(value: v, label: Text(l, maxLines: 1, softWrap: false)),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        );
      }
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (v, l) in options)
            ChoiceChip(label: Text(l), selected: v == value, showCheckmark: false, onSelected: (_) => onChanged(v)),
        ],
      );
    },
  );
}

/// Something to choose or look at: a sheet from the bottom in small windows, a dialog in others. [builder] returns a
/// [Panel]. [beside]: at the right, without darkening the rest, for what changes the picture while it is chosen. (To
/// confirm something, use [confirm].)
Future<T?> showPanel<T>(BuildContext context, WidgetBuilder builder, {bool beside = false}) =>
    WindowSize.of(context).compact
    ? showModalBottomSheet<T>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (c) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom), // stays above the keyboard
          child: SafeArea(child: builder(c)),
        ),
      )
    : showDialog<T>(
        context: context,
        barrierColor: beside ? Colors.transparent : null,
        builder: (c) => Dialog(
          alignment: beside ? Alignment.centerRight : null,
          insetPadding: EdgeInsets.all(beside ? 12 : 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: beside ? 400 : 520, maxHeight: 620),
            child: Padding(padding: const EdgeInsets.only(top: 12), child: builder(c)),
          ),
        ),
      );

/// Title, contents that scroll by themselves, and buttons that always stay in view.
class Panel extends StatelessWidget {
  final String title;
  final Widget content;
  final List<Widget> actions;
  const Panel({super.key, required this.title, required this.content, this.actions = const []});

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
          ],
        ),
      ),
      Flexible(child: content),
      if (actions.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: OverflowBar(alignment: MainAxisAlignment.end, spacing: 8, overflowSpacing: 8, children: actions),
        ),
    ],
  );
}

/// On an empty page: the way to put something there.
class AddFirst extends StatelessWidget {
  final Place place;
  const AddFirst({super.key, required this.place});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: FilledButton.icon(
      onPressed: () => place.go(const ['downloads']),
      icon: const Icon(Icons.download, size: 18),
      label: const Text('Add a download'),
    ),
  );
}

Future<void> showPopup(BuildContext context, String title, WidgetBuilder content, {bool beside = false}) => showPanel(
  context,
  beside: beside,
  (c) => Panel(title: title, content: content(c)),
);

/// The original text of an error, to read or to copy for someone who can help.
Future<void> showDetails(BuildContext context, String text) => showPopup(
  context,
  'Details',
  (c) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(text),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: text)),
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
        ),
      ],
    ),
  ),
);

/// A centered confirmation dialog (instead of a bottom sheet). Returns true when the action is chosen.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  Widget? body,
  required String action,
  bool danger = false,
}) async {
  final cs = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: body == null
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Copyable(child: body),
            ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

/// A text field with its button: side by side on wide screens, the button under the field on narrow ones
/// (phones with large text squeeze the field otherwise).
class FieldWithButton extends StatelessWidget {
  final Widget field, button;
  final Widget? before; // a second button between the field and the main one (e.g. Paste link)
  const FieldWithButton({super.key, required this.field, required this.button, this.before});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < 480
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field,
              const SizedBox(height: 8),
              if (before != null) ...[before!, const SizedBox(height: 8)],
              button,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: field),
              const SizedBox(width: 8),
              if (before != null) ...[before!, const SizedBox(width: 8)],
              button,
            ],
          ),
  );
}

bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

/// Ctrl+key, or Cmd+key on a Mac.
SingleActivator ctrl(LogicalKeyboardKey key) => SingleActivator(key, control: !_mac, meta: _mac);
String ctrlKey(String key) => _mac ? '⌘$key' : 'Ctrl+$key';

/// Files dropped from the computer onto [child]. Only those with one of [extensions] are read and handed over (none:
/// an empty list). Ignores drops while its tab is hidden or something is open above it. [label] says what a drop
/// at that point does.
class FileDrop extends StatefulWidget {
  final Widget child;
  final Set<String> extensions;
  final String Function(Offset at) label;
  final void Function(List<(String, Uint8List)> files, Offset at) onDrop;
  const FileDrop({super.key, required this.child, required this.extensions, required this.label, required this.onDrop});
  @override
  State<FileDrop> createState() => _FileDropState();
}

class _FileDropState extends State<FileDrop> {
  Offset? _over;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DropTarget(
      enable: Visibility.of(context) && (ModalRoute.of(context)?.isCurrent ?? true),
      onDragEntered: (d) => setState(() => _over = d.globalPosition),
      onDragUpdated: (d) => setState(() => _over = d.globalPosition),
      onDragExited: (_) => setState(() => _over = null),
      onDragDone: (d) async {
        final files = <(String, Uint8List)>[];
        try {
          for (final f in d.files) {
            if (widget.extensions.contains(f.name.split('.').last.toLowerCase())) {
              files.add((f.name, await f.readAsBytes()));
            }
          }
        } catch (e) {
          if (context.mounted) {
            say(context, 'The file could not be read: $e');
          }
          return;
        }
        if (mounted) widget.onDrop(files, d.globalPosition);
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (_over case final at?)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.08),
                    border: Border.all(color: cs.primary, width: 2),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Material(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: Text(
                        widget.label(at),
                        style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
