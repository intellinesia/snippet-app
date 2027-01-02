// The usage limit card says whose limit and when it ends in one line, on
// desktop and phone, and keeps its buttons on the card at any width.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/limit_card.dart';
import 'package:snippet/theme.dart';

Future<void> _pump(WidgetTester t, {required bool desk, required int resetsAt,
    List<String> options = const ['claude-work'], double width = 360,
    double scale = 1, String profile = 'gpt-astra'}) async {
  debugDefaultTargetPlatformOverride =
      desk ? TargetPlatform.macOS : TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 600);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: MediaQuery(
      data: MediaQueryData(
          size: Size(width, 600), textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: LimitCard(
              client: DaemonClient('https://x.invalid', 't'),
              session: 's',
              profile: profile,
              resetsAt: resetsAt,
              options: options,
              settled: false),
        ),
      ),
    ),
  ));
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  int at(Duration d) =>
      DateTime.now().add(d).millisecondsSinceEpoch ~/ 1000;

  testWidgets('desktop: one line with a quiet countdown, buttons together',
      (t) async {
    await _pump(t, desk: true, width: 900, resetsAt: at(const Duration(hours: 4, minutes: 21)));
    expect(find.textContaining('gpt-astra is at its usage limit until', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('in 4h 20m', findRichText: true), findsOneWidget);
    final wait = t.getRect(find.text('Wait for reset'));
    final go = t.getRect(find.text('Continue on claude-work'));
    expect(go.left, greaterThan(wait.right));
    expect(go.left - wait.right, lessThan(40));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a reset that has passed shows no countdown', (t) async {
    await _pump(t, desk: true, width: 900, resetsAt: at(const Duration(minutes: -2)));
    expect(find.textContaining('should be past its usage limit', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('in 0m', findRichText: true), findsNothing);
    // Nothing to wait for: the button tries the same model again.
    expect(find.text('Wait for reset'), findsNothing);
    expect(find.text('Try gpt-astra again'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('phone at 360 with a long name and text scale $scale fits',
        (t) async {
      await _pump(t,
          desk: false,
          scale: scale,
          resetsAt: at(const Duration(hours: 2)),
          profile: 'gpt-astra-pro-extended-reasoning-2026-11',
          options: const ['claude-work-account-main']);
      expect(t.takeException(), isNull);
      // Two named buttons, each a full 48 dp target, the main one longer.
      final buttons = find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_PhoneLimitButton');
      final wait = t.getRect(buttons.first);
      final use = t.getRect(buttons.last);
      expect(wait.height, greaterThanOrEqualTo(48));
      expect(use.width, greaterThan(wait.width));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
