import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_rows.dart';

void main() {
  testWidgets('large text lays out the whole status above the age', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const status = 'Review requested: check the failing tests before merging';
    await t.pumpWidget(const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Center(
                child: SizedBox(
                    width: 260,
                    child: DeskSecondLine(
                        said: DeskSecondStatus(status,
                            style: TextStyle(fontSize: 13)),
                        facts: [Text('2h')]))))));
    final p = t.renderObject<RenderParagraph>(find.text(status));
    expect(p.didExceedMaxLines, isFalse);
    expect(t.getBottomLeft(find.text(status)).dy,
        lessThanOrEqualTo(t.getTopLeft(find.text('2h')).dy));
    debugDefaultTargetPlatformOverride = null;
  });
}
