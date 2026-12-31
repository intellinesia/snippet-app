import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_frame.dart';
import 'package:snippet/desk/desk_layout.dart';
import 'package:snippet/desk/desk_seam.dart';

// The Mac window buttons centre on the header row: the list's name and New,
// and the reader's tabs, all sit on one line 30pt from the window top. They
// were centred 4pt higher, at 26.

void main() {
  test('the buttons line is the middle of the reader\'s top row', () {
    // The docked reader's tab row is 44pt tall, 8pt from the top.
    expect(kMacLightsCentre, kDeskReaderInset + 44 / 2);
    expect(kMacLightsCentre, 30);
  });

  testWidgets(
      'with the list hidden, the tabs sit on the buttons line and the card '
      'starts level with the face strip', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Material(
        child: DeskFrame(
          listHidden: true,
          nav: (_, __) => const SizedBox(),
          reader: const Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                key: ValueKey('row'), height: kDeskLiftedRow, width: 200),
          ),
          onCloseList: () {},
        ),
      ),
    ));
    await t.pump();
    final row = t.getRect(find.byKey(const ValueKey('row')));
    expect(row.center.dy, kMacLightsCentre);
    expect(DeskSeam.instance.stage.value?.reader.top, kDeskHeaderHeight);
    debugDefaultTargetPlatformOverride = null;
  });
}
