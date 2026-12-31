import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/theme.dart';

void _phone(String name, Future<void> Function(WidgetTester) body,
    {TargetPlatform platform = TargetPlatform.android}) {
  testWidgets(name, (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<Future<String?>> _open(
  WidgetTester t,
  List<PopupMenuEntry<String>> items, {
  double scale = 1,
  String? title,
}) async {
  late BuildContext ctx;
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    })),
  ));
  final result = showAppMenu<String>(ctx, items: items, title: title);
  await t.pumpAndSettle();
  return result;
}

List<PopupMenuEntry<String>> _many(int current) => [
      for (var i = 0; i < 30; i++)
        appMenuRow(value: '$i', label: 'Choice $i', selected: i == current),
    ];

bool _whole(WidgetTester t, String text) =>
    !t.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  _phone('descriptions and disabled reasons sit below the label', (t) async {
    await _open(t, [
      appMenuRow(
          value: 'a',
          label: 'Lean',
          description: 'Asks before anything that writes'),
      appMenuItem(
          value: 'b',
          label: 'Export',
          enabled: false,
          detail: 'Needs a running session'),
    ]);
    for (final pair in [
      ('Lean', 'Asks before anything that writes'),
      ('Export', 'Needs a running session'),
    ]) {
      expect(t.getTopLeft(find.text(pair.$2)).dy,
          greaterThanOrEqualTo(t.getBottomLeft(find.text(pair.$1)).dy));
      expect(t.getTopLeft(find.text(pair.$2)).dx,
          t.getTopLeft(find.text(pair.$1)).dx);
    }
  });

  for (final w in [320.0, 390.0]) {
    _phone('distinct values wrap at ${w.toInt()} and 200% text', (t) async {
      t.view.physicalSize = Size(w, 844);
      const branch = 'snippet/approvals-follow-up-second-attempt';
      const path = '/srv/work/checkouts/payments-service-release';
      await _open(t, scale: 2, [
        appMenuItem(value: 'a', label: branch, detail: path),
      ]);
      expect(t.takeException(), isNull);
      for (final s in [branch, path]) {
        expect(_whole(t, s), isTrue);
        expect(t.widget<Text>(find.text(s)).overflow, isNull);
        expect(t.getRect(find.text(s)).right, lessThanOrEqualTo(w - 24));
      }
    });
  }

  _phone('a row is read once with its value, selected and enabled', (t) async {
    final handle = t.ensureSemantics();
    await _open(t, [
      appMenuItem(value: 'a', label: 'Model', detail: 'opus', selected: true),
      appMenuItem(
          value: 'b', label: 'Fork', enabled: false, detail: 'No transcript'),
    ]);
    expect(
        t.getSemantics(find.text('Model')),
        matchesSemantics(
          label: 'Model\nopus',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          isSelected: true,
          isFocusable: true,
          isFocused: true,
          hasTapAction: true,
          hasFocusAction: true,
        ));
    expect(
        t.getSemantics(find.text('Fork')),
        matchesSemantics(
          label: 'Fork\nNo transcript',
          isButton: true,
          hasEnabledState: true,
        ));
    handle.dispose();
  });

  _phone('the current choice is in view on open', (t) async {
    await _open(t, _many(27), title: 'Model');
    final sheet = t.getRect(find.byType(AppSheetSurface));
    final row = t.getRect(find.text('Choice 27'));
    expect(row.bottom, lessThanOrEqualTo(sheet.bottom));
    expect(row.top, greaterThan(t.getBottomLeft(find.text('Model')).dy));
    // The title stays put while the body scrolls.
    final before = t.getTopLeft(find.text('Model'));
    await t.drag(find.text('Choice 27'), const Offset(0, 200));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Model')), before);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      _phone(
          'the sheet stays above the keyboard, '
          '${platform.name} ${size.width.toInt()}', platform: platform,
          (t) async {
        t.view.physicalSize = size;
        t.view.padding = const FakeViewPadding(top: 40);
        t.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
        await _open(t, _many(29), title: 'Model', scale: 2);
        expect(t.takeException(), isNull);
        final keyboardTop = size.height * 0.6;
        expect(t.getRect(find.byType(AppSheetSurface)).bottom,
            lessThanOrEqualTo(keyboardTop));
        expect(t.getTopLeft(find.byType(AppSheetSurface)).dy,
            greaterThanOrEqualTo(40));
        expect(t.getTopLeft(find.text('Model')).dy, greaterThanOrEqualTo(40));
      });
    }
  }

  _phone('one pick is one dismissal; cancel picks nothing', (t) async {
    final first = await _open(t, _many(0));
    await t.tap(find.text('Choice 1'));
    await t.tap(find.text('Choice 2'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(await first, '1');
    expect(find.byType(Scaffold), findsOneWidget);

    final second = await _open(t, _many(0));
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(await second, isNull);
  });

  _phone('a keyboard starts on the current choice and shows it', (t) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic);
    final result = await _open(t, [
      appMenuItem(value: 'a', label: 'Delete', danger: true),
      appMenuItem(value: 'b', label: 'Lean'),
      appMenuItem(value: 'c', label: 'Full', selected: true),
    ]);
    final ink = t.widget<InkWell>(
        find.ancestor(of: find.text('Full'), matching: find.byType(InkWell)));
    expect(ink.autofocus, isTrue);
    expect(ink.focusColor, AppColors.surface2);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(await result, 'c');
  });
}
