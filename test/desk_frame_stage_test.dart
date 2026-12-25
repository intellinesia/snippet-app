import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_frame.dart';
import 'package:snippet/desk/desk_seam.dart';

void main() {
  final stage = DeskSeam.instance.stage;

  testWidgets('a reader that outlives its frame keeps a stage', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    final kept = GlobalKey();
    Widget reader() => ValueListenableBuilder(
        key: kept,
        valueListenable: stage,
        builder: (_, s, __) => Text('list ${s?.listShown}'));
    Widget frame({bool hidden = false}) => DeskFrame(
        listHidden: hidden,
        nav: (_, __) => const SizedBox(),
        reader: reader(),
        onCloseList: () {});
    Widget app(Widget child) => MaterialApp(home: Material(child: child));

    await t.pumpWidget(app(frame()));
    await t.pump();
    expect(find.text('list true'), findsOneWidget);
    final first = stage.value;

    // Wrapped, as the Mac menu bar does: a new frame with an equal stage.
    await t.pumpWidget(app(SizedBox(child: frame())));
    expect(t.takeException(), isNull);
    await t.pump();
    expect(stage.value, first);
    expect(find.text('list true'), findsOneWidget);

    // The new frame still reports.
    await t.pumpWidget(app(SizedBox(child: frame(hidden: true))));
    await t.pump();
    expect(find.text('list false'), findsOneWidget);

    // With no frame left, the reader hears that too.
    await t.pumpWidget(app(reader()));
    expect(t.takeException(), isNull);
    await t.pump();
    expect(stage.value, isNull);
    expect(find.text('list null'), findsOneWidget);
  });
}
