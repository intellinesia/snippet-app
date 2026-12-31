import 'package:flutter/material.dart';

/// [name] on one line: the whole words that fit [fits], then an ellipsis. A
/// first word too long for that is cut by its letters.
String deskStripName(String name, bool Function(String text) fits) {
  final words = name.trim().split(RegExp(r'\s+'));
  final whole = words.join(' ');
  if (fits(whole)) return whole;
  for (var n = words.length - 1; n > 0; n--) {
    final kept = '${words.take(n).join(' ')}…';
    if (fits(kept)) return kept;
  }
  var letters = words.first.characters;
  while (letters.length > 1) {
    letters = letters.skipLast(1);
    if (fits('$letters…')) break;
  }
  return '$letters…';
}

class DeskStripName extends StatelessWidget {
  const DeskStripName(this.name, {super.key, required this.style});
  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final painter = TextPainter(
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1);
        final shown = deskStripName(name, (text) {
          painter
            ..text = TextSpan(
                text: text,
                style: DefaultTextStyle.of(context).style.merge(style))
            ..layout();
          return painter.width <= box.maxWidth;
        });
        painter.dispose();
        return Text(shown,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: style);
      });
}
