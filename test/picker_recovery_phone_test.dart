import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/canvas/canvas_desk.dart' show CanvasDraft;
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_panels.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/inference_profile_editor.dart';
import 'package:snippet/screens/vault_rule_editor.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/vault_rules.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('http://127.0.0.1:1', 'unused');

  @override
  Future<Map<String, dynamic>> reasoningSpec(
          String provider, String model) async =>
      throw Exception('offline');

  @override
  Future<VaultRuleDocument?> vaultRules(String name) async => VaultRuleDocument(
        name,
        'r1',
        const ['Read the status.'],
        policySupported: true,
        liveProviders: const ['google'],
        evaluation:
            const VaultRuleEvaluation('jev', 'https://api.example.com/status'),
      );
}

void _phone(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 1600);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<void> _show(WidgetTester t, Widget child) async {
  await t.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: Scaffold(body: child)));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  _phone('a failed effort lookup offers only the saved level, with Retry',
      (t) async {
    await _show(
        t,
        InferenceProfileEditor(
            client: _Daemon(),
            existing: InferenceProfile.fromJson(const {
              'name': 'work',
              'provider': 'anthropic',
              'model': 'm',
              'reasoning_effort': 'high',
            })));
    expect(find.text("Couldn't check effort levels"), findsOneWidget);
    await t.tap(find.text('Reasoning effort'));
    await t.pumpAndSettle();
    expect(find.text('Default'), findsOneWidget);
    expect(find.text('High'), findsWidgets);
    expect(find.text('X-High'), findsNothing);
    expect(find.text('Low'), findsNothing);
  });

  _phone('an unavailable classifier is named, never swapped for another',
      (t) async {
    await _show(t, VaultRuleEditor(client: _Daemon(), name: 'TOKEN'));
    await t.tap(find.text('Edit rules'));
    await t.pumpAndSettle();
    expect(find.textContaining('Choose a classifier'), findsOneWidget);
    expect(find.textContaining('is unavailable on this machine'),
        findsOneWidget);
  });

  _phone('a pin that did not save keeps its words and offers Retry', (t) async {
    final draft = CanvasDraft();
    const anchor = PendingPinAnchor(
        frame: CanvasFrame(
            id: 'f', title: 'Home', x: 0, y: 0, w: 100, h: 100, rev: 1),
        dx: 0.5,
        dy: 0.5);
    Widget composer() => PinComposerView(
        anchor: anchor,
        draft: draft,
        onCancel: () {},
        onSubmit: (_) async => false);
    await _show(t, composer());
    await t.enterText(find.byType(TextField), 'Too tight');
    await t.tap(find.text('Place pin'));
    await t.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Too tight'), findsOneWidget);
    await _show(t, const SizedBox());
    await _show(t, composer());
    expect(find.text('Too tight'), findsOneWidget);
  });
}
