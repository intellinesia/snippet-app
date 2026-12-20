import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

class _MachineClient extends _FakeClient {
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'manual_approval': false});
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

final _behindKey = GlobalKey(debugLabel: 'behind');
final _behindFocus = FocusNode(debugLabel: 'behind');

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
      return Center(
        child: ElevatedButton(
            key: _behindKey,
            focusNode: _behindFocus,
            onPressed: () {},
            child: const Text('Behind')),
      );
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

Future<void> _type(WidgetTester t, String q) async {
  await t.enterText(
      find.descendant(
          of: find.byKey(const Key('settings-search')),
          matching: find.byType(TextField)),
      q);
  await t.pumpAndSettle();
}

List<String> _labels(WidgetTester t) {
  final out = <String>[];
  void walk(SemanticsNode n) {
    if (n.label.isNotEmpty) out.add(n.label);
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return out;
}

void main() {
  _spec('Desktop Accounts keeps API keys inside the Settings card', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.general);
    final a = t.getRect(find.byKey(const Key('settings-row-models')));
    final b = t.getRect(find.byKey(const Key('settings-row-routing')));
    expect(a.height, 32);
    expect(b.top - a.top, 32);
    // Selection is the plate alone, as in a Mac source list: no side bar.
    expect(find.byKey(const Key('settings-row-bar')), findsNothing);
    final list = t.getRect(find.byKey(const Key('settings-list')));
    final last =
        t.getRect(find.byKey(const Key('settings-row-appearance')));
    expect(last.bottom <= list.bottom, isTrue);
    // The only blur is the backdrop behind the dialog, none inside it.
    expect(
        find.descendant(
            of: find.byKey(const Key('settings-card')),
            matching: find.byType(BackdropFilter)),
        findsNothing);
    expect(find.byKey(const Key('settings-row-classifiers')), findsNothing);
    await t.tap(find.byKey(const Key('settings-row-accounts')));
    await t.pumpAndSettle();
    final entry = find.byKey(const Key('accounts-api-keys'));
    expect(entry, findsOneWidget);
    expect(find.text('Jev'), findsNothing);
    await t.tap(entry);
    await t.pumpAndSettle();
    expect(find.text('API keys'), findsOneWidget);
    expect(find.text('Machine: 127.0.0.1:1'), findsOneWidget);
    expect(find.text('Jev'), findsOneWidget);
    expect(find.text('Gemini'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const Key('settings-card')),
            matching: find.text('Jev')),
        findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'API keys');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(entry, findsOneWidget);
    expect(find.text('Jev'), findsNothing);
  });

  _spec('D2 at 1440x560 the list scrolls and stays inside the card',
      (t) async {
    final ctx = await _host(t, 1440, 560);
    await _open(t, ctx);
    final card = t.getRect(find.byKey(const Key('settings-card')));
    expect(card.height, 504);
    final scroll = t.widget<ListView>(
        find.byKey(const Key('settings-list-rows')));
    expect(scroll.controller!.position.maxScrollExtent, greaterThan(0));
  });

  _spec('D4 search filters, Enter opens, Esc clears then closes', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.general);
    await _type(t, 'secrets');
    expect(find.text('Search results'), findsOneWidget);
    expect(find.byKey(const Key('settings-result-vault')), findsOneWidget);
    expect(find.byKey(const Key('settings-row-models')), findsNothing);
    expect(find.textContaining('1 result for'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Vault');

    await _type(t, 'wombat');
    expect(find.byKey(const Key('settings-no-results')), findsOneWidget);
    expect(find.byKey(const Key('settings-list-empty')), findsOneWidget);
    expect(find.byKey(const Key('settings-search-all')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('settings-card')), findsOneWidget);
    expect(find.byKey(const Key('settings-no-results')), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('settings-card')), findsNothing);
  });

  _spec('D6 keyboard: Down then Enter opens the next page', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.general);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Inference profiles');
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Theme and accent');
  });

  _spec('D6 Tab 20 times never reaches the app behind', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.vault);
    final behind = _behindFocus;
    for (var i = 0; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(behind.hasFocus, isFalse, reason: 'tab $i');
    }
  });

  _spec('D6 app behind is excluded from semantics while open', (t) async {
    final handle = t.ensureSemantics();
    final ctx = await _host(t, 1440, 900);
    expect(_labels(t), contains('Behind'));
    await _open(t, ctx);
    expect(_labels(t), isNot(contains('Behind')));
    expect(find.bySemanticsLabel('Close settings'), findsWidgets);
    expect(find.bySemanticsLabel('Settings pages'), findsOneWidget);
    handle.dispose();
  });

  _spec('D5 deep link: page, back line, closes like Close', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.vault, backLabel: 'App Redesign');
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Vault');
    expect(find.text('Back to App Redesign'), findsOneWidget);
    final line = t.getRect(find.byKey(const Key('settings-back-line')));
    expect(line.height, 28);
    await t.tap(find.byKey(const Key('settings-back-line')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('settings-card')), findsNothing);
  });

  _spec('D5 closing returns focus to the opener', (t) async {
    final ctx = await _host(t, 1440, 900);
    _behindFocus.requestFocus();
    await t.pump();
    await _open(t, ctx, page: SettingsPage.vault, backLabel: 'App Redesign');
    expect(_behindFocus.hasFocus, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, _behindFocus);
  });

  _spec('D5 plain reopen lands on the last page used', (t) async {
    final ctx = await _host(t, 1440, 900);
    await _open(t, ctx, page: SettingsPage.memory);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await _open(t, ctx);
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Memory');
  });

  _spec('D7 760 wide: picker row, no list column', (t) async {
    final ctx = await _host(t, 760, 700);
    await _open(t, ctx, page: SettingsPage.general);
    expect(find.byKey(const Key('settings-list')), findsNothing);
    final row = t.getRect(find.byKey(const Key('settings-picker-row')));
    final search = t.getRect(find.byKey(const Key('settings-search')));
    expect(search.width, row.width - 48);
    final chip = find.descendant(
        of: find.byKey(const Key('settings-nav-chips')),
        matching: find.text('Routing'));
    expect(chip, findsOneWidget);
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    await t.tap(chip);
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('settings-title'))).data,
        'Routing');
  });

  group('phone page', () {
    Future<BuildContext> phone(WidgetTester t, double w, double h,
            {double textScale = 1}) =>
        _host(t, w, h,
            platform: TargetPlatform.android,
            textScale: textScale,
            padding: const EdgeInsets.only(top: 22, bottom: 20));

    for (final (w, h) in const [(360.0, 640.0), (393.0, 852.0), (430.0, 932.0)]) {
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
        final r = t.getRect(
            find.byKey(const Key('settings-sheet-row-general')));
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

    _spec('P5 deep link opens on the page with a 48 back row',
        (t) async {
      final ctx = await phone(t, 393, 852);
      await _open(t, ctx,
          page: SettingsPage.vault, backLabel: 'App Redesign');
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
      expect(find.byKey(const Key('settings-sheet-result-count')),
          findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-sheet-index')), findsOneWidget);
      expect(find.byKey(const Key('settings-sheet')), findsOneWidget);
    });
  });

  _spec('D7 at 200% text the Machines page reflows instead of clipping',
      (t) async {
    final ctx = await _host(t, 1440, 900, textScale: 2);
    const inst = Instance(
        name: 'canvas-qa', url: 'http://127.0.0.1:1', token: 'tok');
    unawaited(showSettings(ctx,
        client: _MachineClient(),
        instances: const [inst],
        active: inst,
        onRemove: (_) {},
        page: SettingsPage.general,
        onSearchAll: (_) {}));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    // Values sit under the machine name, not in table columns.
    expect(find.text('Status'), findsNothing);
    final name = t.getRect(find.text('canvas-qa').last);
    final status = t.getRect(find.text('Offline'));
    expect(status.top, greaterThanOrEqualTo(name.bottom));
    expect(find.text('Active machine'), findsOneWidget);
    expect(find.text('Manage'), findsOneWidget);
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Approvals'), findsNothing);
    expect(find.textContaining('Approvals:'), findsNothing);
    expect(find.textContaining('agent'), findsNothing);
    // List names wrap rather than truncate; the list scrolls to its end.
    final label = t.widget<Text>(find.descendant(
        of: find.byKey(const Key('settings-row-models')),
        matching: find.text('Inference profiles')));
    expect(label.maxLines, isNull);
    await t.scrollUntilVisible(
        find.byKey(const Key('settings-row-appearance')), 40,
        scrollable: find.descendant(
            of: find.byKey(const Key('settings-list-rows')),
            matching: find.byType(Scrollable)));
    await t.ensureVisible(find.byKey(const Key('settings-row-appearance')));
    await t.pumpAndSettle();
    final list = t.getRect(find.byKey(const Key('settings-list')));
    final last = t.getRect(find.byKey(const Key('settings-row-appearance')));
    expect(last.bottom, lessThanOrEqualTo(list.bottom));
    expect(t.takeException(), isNull);
  });
}
