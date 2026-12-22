import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/shell_frame.dart';

void main() {
  testWidgets('the reader tab strip is 36 pt high', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: SizedBox(
        width: 600,
        child: Column(children: [
          ShellTabStripFrame(tabs: SizedBox(width: 120, height: 32)),
        ]),
      ),
    ));

    final strip = tester.getRect(find.byKey(const ValueKey('shell-tab-strip')));
    expect(strip.height, kShellTabStripHeight);
    expect(strip.height, 36);
  });
}
