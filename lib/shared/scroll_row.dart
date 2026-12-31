import 'package:flutter/material.dart';

/// Things side by side, more than fit. A mouse has no way to scroll sideways, so it gets arrows.
class ScrollRow extends StatefulWidget {
  final double height;
  final int count;
  final double gap;
  final EdgeInsets padding;
  final IndexedWidgetBuilder builder;
  const ScrollRow({
    super.key,
    required this.height,
    required this.count,
    required this.builder,
    this.gap = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });
  @override
  State<ScrollRow> createState() => _ScrollRowState();
}

class _ScrollRowState extends State<ScrollRow> {
  final _scroll = ScrollController();
  bool _mouse = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _arrow(IconData icon, String tip, bool there, double by) => Visibility(
    visible: _mouse && there,
    child: IconButton.filled(
      icon: Icon(icon),
      tooltip: tip,
      onPressed: () => _scroll.animateTo(
        (_scroll.offset + by * _scroll.position.viewportDimension * 0.8).clamp(0, _scroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _mouse = true),
    onExit: (_) => setState(() => _mouse = false),
    child: SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: widget.padding,
            itemCount: widget.count,
            separatorBuilder: (_, _) => SizedBox(width: widget.gap),
            itemBuilder: widget.builder,
          ),
          if (_mouse)
            // The first frame has no size yet; the pointer comes later.
            ListenableBuilder(
              listenable: _scroll,
              builder: (_, _) {
                final p = _scroll.hasClients && _scroll.position.hasContentDimensions ? _scroll.position : null;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      _arrow(Icons.chevron_left, 'Back', (p?.pixels ?? 0) > 1, -1),
                      const Spacer(),
                      _arrow(Icons.chevron_right, 'More', p != null && p.pixels < p.maxScrollExtent - 1, 1),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    ),
  );
}
