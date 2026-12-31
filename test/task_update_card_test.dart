import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/screens/tasks/task_sheet_parts.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets('a desktop task update is set apart by fill, not an edge',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
          body: TaskUpdateLine(text: 'Claimed the task.', when: '13:52')),
    ));
    await t.pumpAndSettle();
    final boxes = find.ancestor(
        of: find.textContaining('Claimed', findRichText: true),
        matching: find.byType(AnimatedContainer));
    final card = t.widget<AnimatedContainer>(boxes.first);
    expect((card.foregroundDecoration as BoxDecoration?)?.border, isNull);
    expect((card.decoration as BoxDecoration).color, Desk.cardFill);
    debugDefaultTargetPlatformOverride = null;
  });
}
