import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/panels/panel_parts.dart';

const _names = ['Overview', 'Jobs', 'Lanes', 'Checkpoints', 'Usage', 'Files'];

void main() {
  testWidgets('the open page\'s tab is always whole', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    var open = 'Usage';
    var width = 340.0;
    late StateSetter set;
    await t.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: StatefulBuilder(builder: (context, setState) {
          set = setState;
          return SizedBox(
            width: width,
            child: Material(
              child: PanelTitleBar(
                title: 'Session',
                onMore: (_) {},
                onClose: () {},
                tabs: [
                  for (final n in _names)
                    DeskPanelTab(
                        key: ValueKey(n),
                        label: n,
                        selected: n == open,
                        onTap: () => setState(() => open = n)),
                ],
              ),
            ),
          );
        }),
      ),
    ));
    await t.pumpAndSettle();
    void whole(String name) {
      final row = t.getRect(find.byType(SingleChildScrollView));
      final tab = t.getRect(find.byKey(ValueKey(name)));
      expect(tab.left, greaterThanOrEqualTo(row.left), reason: name);
      expect(tab.right, lessThanOrEqualTo(row.right), reason: name);
    }

    whole('Usage');
    for (final n in [..._names, ..._names.reversed]) {
      set(() => open = n);
      await t.pumpAndSettle();
      whole(n);
    }
    set(() => open = 'Checkpoints');
    await t.pumpAndSettle();
    set(() => width = 260);
    await t.pumpAndSettle();
    whole('Checkpoints');

    // Looking along the row by hand is left alone.
    await t.drag(find.byType(SingleChildScrollView), const Offset(400, 0));
    await t.pumpAndSettle();
    whole('Overview');
    debugDefaultTargetPlatformOverride = null;
  });
}
