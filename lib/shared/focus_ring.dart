// A ring around whatever has the keyboard, from the first Tab until the mouse or a finger is used again.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Stands around the whole app: one ring for every button, link and row, in every window.
class FocusRing extends StatefulWidget {
  final Widget child;
  const FocusRing({super.key, required this.child});
  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  Rect? _at;
  bool _on = false, _following = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_press);
    FocusManager.instance.addListener(_look);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_press);
    FocusManager.instance.removeListener(_look);
    super.dispose();
  }

  bool _key(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.tab) {
      _on = true;
      _look();
    }
    return false; // Tab still does what it does
  }

  void _press(PointerEvent e) {
    if (e is! PointerDownEvent || !_on) return;
    _on = false;
    if (_at != null) setState(() => _at = null);
  }

  void _look() {
    if (!_on) return;
    WidgetsBinding.instance.scheduleFrame();
    if (!_following) WidgetsBinding.instance.addPostFrameCallback(_follow);
    _following = true;
  }

  // Looks again after every frame there is anyway, so the ring stays on it while the page scrolls or changes.
  void _follow(_) {
    _following = false;
    if (!mounted || !_on) return;
    final at = _place();
    if (at != _at) setState(() => _at = at);
    _following = true;
    WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  Rect? _place() {
    final node = FocusManager.instance.primaryFocus, c = node?.context;
    if (c == null || !c.mounted || node is FocusScopeNode) return null;
    if (c.findAncestorWidgetOfExactType<EditableText>() != null) return null; // a text field has a border of its own
    var at = node!.rect.inflate(3);
    if (!at.isFinite) return null; // kept alive by its list, but nowhere on screen
    // Scrolled out of view: it must not lie over what is there instead.
    final seen = Scrollable.maybeOf(c)?.context.findRenderObject();
    if (seen is RenderBox && seen.hasSize) {
      at = at.intersect((seen.localToGlobal(Offset.zero) & seen.size).inflate(3));
    }
    at = at.intersect((Offset.zero & MediaQuery.sizeOf(context)).deflate(1));
    return at.width < 8 || at.height < 8 ? null : at;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, at = _at;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (at != null)
          Positioned.fromRect(
            rect: at,
            child: IgnorePointer(
              // Two colours: it shows on any background, also over a video.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.surface, width: 3),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cs.primary, width: 2),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
