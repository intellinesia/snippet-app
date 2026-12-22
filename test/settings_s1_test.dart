import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/settings_overlay.dart';
import 'package:snippet/theme.dart';

class _FakeClient extends DaemonClient {
  _FakeClient() : super('http://127.0.0.1:1', 'tok');

  @override
  Future<Map<String, List<Account>>> getAccounts() async => {};

  @override
  Future<ClassifierSettingsStatus?> classifierSettings() async =>
      const ClassifierSettingsStatus(jevKeySet: true, geminiKeySet: false);

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      const [];
}

void _spec(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(t.view.reset);
    addTearDown(ThemeManager.instance.resetForTest);
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<BuildContext> _host(WidgetTester t, double w, double h,
    {TargetPlatform platform = TargetPlatform.linux,
    double textScale = 1,
    EdgeInsets padding = EdgeInsets.zero}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(w, h);
  t.view.padding = FakeViewPadding(top: padding.top, bottom: padding.bottom);
  debugDefaultTargetPlatformOverride = platform;
  late BuildContext ctx;
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    })),
  ));
  return ctx;
}

Future<void> _open(WidgetTester t, BuildContext ctx,
    {SettingsPage? page, String? backLabel}) async {
  unawaited(showSettings(
    ctx,
    client: _FakeClient(),
    instances: const [],
    active: null,
    onRemove: (_) {},
    page: page,
    backLabel: backLabel,
    onSearchAll: (_) {},
  ));
  await t.pumpAndSettle();
}

void main() {
  group('phone page', () {
    Future<BuildContext> phone(WidgetTester t, double w, double h,
            {double textScale = 1}) =>
        _host(t, w, h,
            platform: TargetPlatform.android,
            textScale: textScale,
            padding: const EdgeInsets.only(top: 22, bottom: 20));

    for (final (w, h) in const [
      (360.0, 640.0),
      (393.0, 852.0),
      (430.0, 932.0)
    ]) {
      _spec('P1 $w x $h: a full-screen page with a back target', (t) async {
        final ctx = await phone(t, w, h);
        await _open(t, ctx);
        final page = t.getRect(find.byKey(const Key('settings-sheet')));
        expect(page.width, w);
        expect(page.height, h);
        final back = t.getRect(find.bySemanticsLabel('Back'));
        expect(back.width, greaterThanOrEqualTo(44));
        expect(back.height, greaterThanOrEqualTo(44));
        expect(find.byKey(const Key('settings-sheet-index')), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      });
    }

    for (final scale in const [1.0, 1.35, 2.0]) {
      _spec('P2 rows stay at least 48 at ${scale}x text', (t) async {
        final ctx = await phone(t, 393, 852, textScale: scale);
        await _open(t, ctx);
        final r =
            t.getRect(find.byKey(const Key('settings-sheet-row-general')));
        expect(r.height >= 48, isTrue);
        expect(t.takeException(), isNull);
      });
    }

    _spec('340dp with 200% text opens API keys from Accounts and goes back',
        (t) async {
      final ctx = await phone(t, 340, 740, textScale: 2);
      await _open(t, ctx);
      expect(find.byKey(const Key('settings-sheet-row-classifiers')),
          findsNothing);
      final accounts = find.byKey(const Key('settings-sheet-row-accounts'));
      await t.ensureVisible(accounts);
      await t.tap(accounts);
      await t.pumpAndSettle();
      final entry = find.byKey(const Key('accounts-api-keys'));
      expect(entry, findsOneWidget);
      await t.tap(entry);
      await t.pumpAndSettle();
      expect(find.text('API keys'), findsOneWidget);
      expect(find.text('Machine: 127.0.0.1:1'), findsNothing);
      expect(find.textContaining('don’t sync to your account'), findsNothing);
      expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(find.text('Jev'), findsNothing);
    });

    _spec('P3/P6 row opens its page; back: page, index, closed', (t) async {
      final ctx = await phone(t, 393, 852);
      await _open(t, ctx);
      await t.tap(find.byKey(const Key('settings-sheet-row-models')));
      await t.pumpAndSettle();
      expect(find.text('Profiles'), findsWidgets);
      expect(find.byKey(const Key('settings-sheet-index')), findsNothing);
      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-sheet-index')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-sheet')), findsNothing);
    });

    _spec('P5 deep link opens on the page with a 48 back row', (t) async {
      final ctx = await phone(t, 393, 852);
      await _open(t, ctx, page: SettingsPage.vault, backLabel: 'App Redesign');
      expect(find.byKey(const Key('settings-sheet-index')), findsNothing);
      final row = t.getRect(find.byKey(const Key('settings-sheet-back-line')));
      expect(row.height, 48);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-sheet')), findsNothing);
    });

    _spec('P4 search: results, then back clears first', (t) async {
      final ctx = await phone(t, 360, 640);
      await _open(t, ctx);
      // Android keeps the field behind the app bar's search action.
      await t.tap(find.bySemanticsLabel('Search settings'));
      await t.pumpAndSettle();
      await t.enterText(
          find.descendant(
              of: find.byKey(const Key('settings-sheet-search')),
              matching: find.byType(TextField)),
          'voice');
      await t.pumpAndSettle();
      expect(
          find.byKey(const Key('settings-sheet-result-count')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-sheet-index')), findsOneWidget);
      expect(find.byKey(const Key('settings-sheet')), findsOneWidget);
    });
  });
}
