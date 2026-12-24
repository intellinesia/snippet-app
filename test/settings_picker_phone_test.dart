import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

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

Future<void> _show(WidgetTester t, Widget child, {double scale = 1}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(body: ListView(children: [child])),
  ));
  await t.pumpAndSettle();
}

Finder _icon(String name) =>
    find.byWidgetPredicate((w) => w is AppIcon && w.name == name);

const _items = [('a', 'On this device'), ('b', 'On the server')];

Widget _menuRow(ValueChanged<String>? onSelected) => SettingsRow(
      label: 'Listening',
      sub: 'Where speech is turned into text.',
      trailing: SettingsPopup<String>(
          key: const Key('listening'),
          label: 'On this device',
          items: _items,
          selected: 'a',
          onSelected: onSelected),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    _phone('the whole row opens a sheet named after it, ${platform.name}',
        platform: platform, (t) async {
      String? picked;
      await _show(t, _menuRow((v) => picked = v));
      expect(t.getTopLeft(find.text('On this device')).dy,
          greaterThanOrEqualTo(t.getBottomLeft(find.text('Listening')).dy));
      expect(_icon('chevron-down'), findsOneWidget);
      expect(_icon('chevron-right'), findsNothing);
      // The name, far from the value, is part of the same target.
      await t.tap(find.text('Listening'));
      await t.pumpAndSettle();
      expect(find.text('Listening'), findsNWidgets(2));
      await t.tap(find.text('On the server'));
      await t.pumpAndSettle();
      expect(picked, 'b');
    });

    _phone('a picker row sheet is named after it, ${platform.name}',
        platform: platform, (t) async {
      await _show(
          t,
          SettingsPickerRow<String>(
              label: 'Retention',
              value: 'A week',
              items: const [('w', 'A week'), ('m', 'A month')],
              selected: 'w',
              onSelected: (_) {}));
      expect(_icon('chevron-down'), findsOneWidget);
      await t.tap(find.text('Retention'));
      await t.pumpAndSettle();
      expect(find.text('Retention'), findsNWidgets(2));
    });
  }

  for (final w in [320.0, 390.0]) {
    for (final light in [false, true]) {
      _phone(
          'a menu row holds 200% text at ${w.toInt()}, '
          '${light ? 'light' : 'dark'}', (t) async {
        t.view.physicalSize = Size(w, 844);
        await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
        addTearDown(() => ThemeManager.instance.setName('quiet'));
        await _show(t, _menuRow((_) {}), scale: 2);
        expect(t.takeException(), isNull);
        expect(t.getRect(find.text('On this device')).right,
            lessThanOrEqualTo(w));
        expect(
            t
                .getSize(find
                    .ancestor(
                        of: find.text('Listening'),
                        matching: find.byType(InkWell))
                    .first)
                .height,
            greaterThanOrEqualTo(48));
      });
    }
  }

  _phone('a row whose choice cannot change opens nothing', (t) async {
    await _show(t, _menuRow(null));
    expect(_icon('chevron-down'), findsNothing);
    await t.tap(find.text('Listening'));
    await t.pumpAndSettle();
    expect(find.byType(AppSheetSurface), findsNothing);
  });

  _phone('a menu on its own is at least 48 high', (t) async {
    await _show(
        t,
        Align(
            alignment: Alignment.centerLeft,
            child: SettingsPopup<String>(
                label: 'Manage',
                items: _items,
                selected: 'a',
                onSelected: (_) {})));
    expect(
        t
            .getSize(find.ancestor(
                of: find.text('Manage'), matching: find.byType(InkWell)))
            .height,
        greaterThanOrEqualTo(48));
  });
}
