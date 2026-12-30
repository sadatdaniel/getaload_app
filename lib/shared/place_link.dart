import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/place.dart';

/// Something to click that leads to a place. On the web a real link: a middle or Ctrl click opens it in a new tab, and
/// then this one must stay where it is (see web/links.js).
class PlaceLink extends StatelessWidget {
  final Place place;
  final List<String> to;
  final bool selected;
  final Widget child;
  const PlaceLink({super.key, required this.place, required this.to, this.selected = false, required this.child});

  void _go() {
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isShiftPressed) return;
    place.go(to);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    link: true,
    linkUrl: Place.address(to),
    selected: selected,
    child: InkWell(borderRadius: BorderRadius.circular(8), onTap: _go, child: child),
  );
}
