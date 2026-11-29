import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit/cards.dart';
import 'package:snippet/theme.dart';

// Regression: a Flexible name beside a Spacer left the time mid-card.
void main() {
  testWidgets('ask card time sits at the trailing edge', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Padding(
          padding: EdgeInsets.all(16),
          child: Column(children: [
            MkAskCard(
              key: ValueKey('card'),
              avatar: SizedBox(),
              who: 'Duke',
              time: '54m',
              question: 'Which of these move out of main?',
              primary: 'Answer',
              secondary: null,
            ),
          ]),
        ),
      ),
    ));
    final card = t.getRect(find.byKey(const ValueKey('card')));
    final time = t.getRect(find.text('54m'));
    expect(card.right - time.right, closeTo(16, 1));
  });
}
