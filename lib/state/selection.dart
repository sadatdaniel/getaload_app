// Which entries of a list are chosen, by mouse, keyboard or finger. With a mouse: click selects, Ctrl and Shift add, a
// double-click opens. With a finger: a tap opens, and a long press starts choosing, then every tap adds or removes.
import 'package:flutter/widgets.dart' show FocusNode;
import 'package:flutter/foundation.dart';

class Selection extends ChangeNotifier {
  List<String> _ids = const []; // what is shown, in order
  final _chosen = <String>{};
  String? _cursor, _anchor; // where the keyboard is, and where a Shift range starts
  String? _clicked;
  DateTime _at = DateTime(0), _opened = DateTime(0);
  bool _picking = false;
  final focus = FocusNode(debugLabel: 'list');

  Set<String> get chosen => _chosen;
  String? get cursor => _cursor;
  bool has(String id) => _chosen.contains(id);

  /// Choosing by finger or with the boxes: a tap adds or removes instead of opening.
  bool get picking => _picking;

  /// All of them, some (null), or none.
  bool? get full => _chosen.isEmpty
      ? false
      : _chosen.length == _ids.length
      ? true
      : null;

  /// Call when the list changes: what is gone from it leaves the selection. Tells nobody, as the list is drawn again.
  void show(List<String> ids) {
    _ids = ids;
    final here = ids.toSet();
    _chosen.retainAll(here);
    if (_chosen.isEmpty) _picking = false;
    if (!here.contains(_cursor)) _cursor = null;
    if (!here.contains(_anchor)) _anchor = null;
  }

  void clear() => _set(const []);
  void all() => _set(_ids);

  void _set(Iterable<String> ids) {
    _chosen
      ..clear()
      ..addAll(ids);
    if (_chosen.isEmpty) _picking = false;
    notifyListeners();
  }

  /// All of them, for fingers.
  void pickAll() {
    _picking = true;
    all();
  }

  /// Adds or removes one, and keeps choosing.
  void pick(String id) {
    _picking = true;
    choose(id, toggle: true);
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
    if (!toggle) {
      _picking = false;
      return _set([id]);
    }
    if (!_chosen.remove(id)) _chosen.add(id);
    if (_chosen.isEmpty) _picking = false;
    notifyListeners();
  }

  void move(int by, {bool extend = false}) {
    if (_ids.isEmpty) return;
    final i = _cursor == null ? (by > 0 ? 0 : _ids.length - 1) : _ids.indexOf(_cursor!) + by;
    if (i < 0 || i >= _ids.length) return; // at the edge: stay
    choose(_ids[i], extend: extend);
  }

  void click(String id, VoidCallback open, {required bool mouse, bool extend = false, bool toggle = false}) {
    final now = DateTime.now();
    if (!mouse) {
      if (_picking) return pick(id);
      // A double tap opens once: its second tap must not open what sits in the same spot of the opened folder.
      if (now.difference(_opened) < const Duration(milliseconds: 300)) return;
      _opened = now;
      return open();
    }
    final twice = _clicked == id && now.difference(_at) < const Duration(milliseconds: 500);
    _clicked = twice ? null : id;
    _at = now;
    if (twice) return open();
    choose(id, extend: extend, toggle: toggle);
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }
}
