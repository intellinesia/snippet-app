import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/group_panel.dart';
import 'package:snippet/theme.dart';

Widget _rowHarness({required VoidCallback onRemove}) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 292,
            child: GroupPanelSection(
              children: [
                GroupPanelMemberRow(
                  avatar: const SizedBox.square(dimension: 24),
                  name: 'Acra | Harness Architect',
                  role: 'Lead',
                  status: const Text('Idle'),
                  onRemove: onRemove,
                ),
              ],
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('member rows are uniform and removal is not an accidental tap',
      (tester) async {
    var removed = false;
    await tester.pumpWidget(_rowHarness(onRemove: () => removed = true));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(GroupPanelMemberRow)).height, 56);
    expect(tester.getSize(find.byType(InkResponse)).width,
        greaterThanOrEqualTo(32));

    await tester.tap(find.text('Acra | Harness Architect'));
    await tester.pumpAndSettle();
    expect(removed, isFalse);

    await tester.longPress(find.text('Acra | Harness Architect'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove from group'));
    await tester.pumpAndSettle();
    expect(removed, isTrue);
  });

  testWidgets('member removal is reachable and activatable by keyboard',
      (tester) async {
    var removed = false;
    await tester.pumpWidget(_rowHarness(onRemove: () => removed = true));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(removed, isTrue);
  });
}
