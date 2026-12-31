import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_rail.dart';
import 'package:snippet/desk/desk_seam.dart';

// With the list hidden, the rail's Show list button goes while the tab row
// carries the page's own one, so the window never shows two.
void main() {
  testWidgets('one Show list button: the tab row, not the rail', (t) async {
    final owner = Object();
    addTearDown(() => DeskSeam.instance.header.value = null);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 44,
          height: 600,
          child: DeskRail(tools: const [], onShowList: () {}),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('desk-show-list')), findsOneWidget);

    DeskSeam.instance.header.value = (
      owner: owner,
      leading: const [SizedBox(key: ValueKey('reader-list-toggle'))],
      actions: const <Widget>[],
    );
    await t.pump();
    expect(find.byKey(const ValueKey('desk-show-list')), findsNothing);

    DeskSeam.instance.header.value = null;
    await t.pump();
    expect(find.byKey(const ValueKey('desk-show-list')), findsOneWidget);
  });
}
