import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/dialog_widgets.dart';
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/theme.dart';

void _phone(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

late BuildContext _trigger;

Future<void> _page(WidgetTester t,
    {double top = 100, double scale = 1}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(children: [
        Positioned(
          left: 16,
          top: top,
          child: Builder(builder: (c) {
            _trigger = c;
            return const SizedBox(width: 48, height: 48);
          }),
        ),
      ]),
    ),
  ));
}

const _long = 'Open the session that owns this task';

Future<String?> _menu({int rows = 3, String? detail}) =>
    showAnchoredMenu<String>(_trigger, anchor: _trigger, sections: [
      AnchoredMenuSection(items: [
        AnchoredMenuItem(value: 'a', label: _long, detail: detail),
        for (var i = 1; i < rows; i++)
          AnchoredMenuItem(value: '$i', label: 'Row $i'),
      ]),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  _phone('a short menu stays anchored with whole labels', (t) async {
    await _page(t);
    _menu(detail: 'Runs on the machine in the hall cupboard upstairs');
    await t.pumpAndSettle();
    expect(find.byType(AppSheetSurface), findsNothing);
    for (final s in [
      _long,
      'Runs on the machine in the hall cupboard upstairs'
    ]) {
      expect(t.widget<Text>(find.text(s)).maxLines, isNull);
    }
    expect(t.takeException(), isNull);
  });

  _phone('a screen reader can activate a menu row and hears its detail',
      (t) async {
    final handle = t.ensureSemantics();
    await _page(t);
    _menu(detail: 'On the hall machine');
    await t.pumpAndSettle();
    final node = t.getSemantics(find.text(_long));
    expect(node.value, 'On the hall machine');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  _phone('an anchored menu stays above the keyboard and below the status bar',
      (t) async {
    t.view.padding = const FakeViewPadding(top: 40);
    t.view.viewInsets = const FakeViewPadding(bottom: 340);
    await _page(t, top: 440);
    _menu();
    await t.pumpAndSettle();
    expect(find.byType(AppSheetSurface), findsNothing);
    expect(t.getBottomLeft(find.text('Row 2')).dy, lessThanOrEqualTo(504));
    expect(t.getTopLeft(find.text(_long)).dy, greaterThanOrEqualTo(40));
  });

  _phone('a menu too tall to sit beside its control opens as a sheet',
      (t) async {
    await _page(t, top: 400);
    final picked = _menu(rows: 14);
    await t.pumpAndSettle();
    expect(find.byType(AppSheetSurface), findsOneWidget);
    await t.tap(find.text('Row 2'));
    await t.pumpAndSettle();
    expect(await picked, '2');
  });

  _phone('200% text opens the menu as a sheet', (t) async {
    await _page(t, scale: 2);
    _menu();
    await t.pumpAndSettle();
    expect(find.byType(AppSheetSurface), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  _phone('a sheet opened from a sheet does not dim the screen again',
      (t) async {
    await _page(t);
    late BuildContext inner;
    showAppSheet<void>(_trigger,
        title: 'Parent',
        child: Builder(builder: (c) {
          inner = c;
          return const TextField();
        }));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'draft');
    int dimmed() => t
        .widgetList<ModalBarrier>(find.byType(ModalBarrier))
        .where((b) => (b.color?.a ?? 0) > 0)
        .length;
    final before = dimmed();
    showAppMenu<String>(inner,
        items: [appMenuItem(value: 'a', label: 'Child')]);
    await t.pumpAndSettle();
    expect(find.text('Child'), findsOneWidget);
    expect(dimmed(), before);
    // Back closes one level and keeps what was typed.
    Navigator.of(inner).pop();
    await t.pumpAndSettle();
    expect(find.text('Child'), findsNothing);
    expect(find.text('draft'), findsOneWidget);
  });
}
