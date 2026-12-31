import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/tap_detector.dart';

void main() {
  testWidgets('a hardware keyboard on Android reaches and presses a tap target',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: Center(
        child: TapDetector(onTap: () => taps++, child: const Text('go')),
      ),
    ));
    await t.tap(find.text('go'));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 2);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
