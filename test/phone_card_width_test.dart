import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/chat_style.dart';

void main() {
  for (final (plat, width) in [
    (TargetPlatform.android, 376.0),
    (TargetPlatform.iOS, 376.0),
    (TargetPlatform.linux, 400.0),
  ]) {
    testWidgets('a chat card on ${plat.name} is $width wide in a 400 lane',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      await t.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 400,
            child: PhoneBubbleWidth(
                child: SizedBox(
                    key: ValueKey('card'),
                    width: double.infinity,
                    height: 40)),
          ),
        ),
      ));
      expect(t.getSize(find.byKey(const ValueKey('card'))).width, width);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
