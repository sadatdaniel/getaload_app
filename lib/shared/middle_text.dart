import 'package:flutter/material.dart';

/// A name that is shortened in the middle, because the end tells files apart: "Lecture reco… (part 2 of 12).mp4". The
/// whole name shows under the mouse, and is what screen readers say.
class MiddleText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int lines;
  final TextAlign align;
  const MiddleText(this.text, {super.key, this.style, this.lines = 1, this.align = TextAlign.start});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final measure = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: lines,
      );
      final look = DefaultTextStyle.of(context).style.merge(style);
      bool fits(String s) {
        measure
          ..text = TextSpan(text: s, style: look)
          ..layout(maxWidth: box.maxWidth);
        return !measure.didExceedMaxLines;
      }

      var shown = text;
      if (!fits(text)) {
        final c = text.characters.toList();
        String keep(int n) =>
            '${c.take((n * 0.55).ceil()).join().trimRight()}…${c.skip(c.length - n * 9 ~/ 20).join()}';
        var low = 2, high = c.length - 1;
        while (low < high) {
          final n = (low + high + 1) ~/ 2;
          fits(keep(n)) ? low = n : high = n - 1;
        }
        shown = keep(low);
      }
      measure.dispose();
      final t = Text(
        shown,
        style: style,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
        semanticsLabel: shown == text ? null : text,
      );
      // By hand: a long press belongs to the row.
      return shown == text
          ? t
          : Tooltip(
              message: text,
              triggerMode: TooltipTriggerMode.manual,
              excludeFromSemantics: true, // the text says it already
              child: t,
            );
    },
  );
}
