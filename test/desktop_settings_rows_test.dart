import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/settings_form.dart';

void main() {
  Future<void> mount(WidgetTester t, double width,
      {ValueChanged<String>? onPick, VoidCallback? onSwitch}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsFit.wrap(SettingsChromeScope(
          child: SettingsReadingColumn(children: [
            SettingsGroup(header: 'Type', children: [
              SettingsRow(
                label: 'Code font',
                sub: 'Diffs, terminals and code.',
                trailing: SettingsPopup<String>(
                  key: const Key('font'),
                  label: 'Geist Mono',
                  items: const [('g', 'Geist Mono'), ('j', 'JetBrains Mono')],
                  selected: 'g',
                  onSelected: onPick,
                ),
              ),
              SettingsRow(
                key: const Key('plain'),
                label: 'Reduce motion',
                onTap: onSwitch,
                trailing: SettingsSwitch(
                    value: false, onChanged: (_) => onSwitch?.call()),
              ),
            ]),
          ]),
        )),
      ),
    ));
    await t.pumpAndSettle();
  }

  void desk(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          await body(t);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  desk('a menu narrows with the page, then takes its own line', (t) async {
    Rect box() => t.getRect(find.byKey(const Key('font')));
    await mount(t, 900, onPick: (_) {});
    expect(box().size, const Size(240, 32));
    expect(t.getSize(find.byKey(const Key('plain'))).height, 44);

    await mount(t, 480, onPick: (_) {});
    expect(box().size, const Size(172, 32));

    await mount(t, 400, onPick: (_) {});
    expect(box().width, 400 - 64);
    expect(box().top,
        greaterThan(t.getRect(find.text('Diffs, terminals and code.')).bottom));
    expect(t.takeException(), isNull);
  });

  desk('the menu and the switch say which row they belong to', (t) async {
    final handle = t.ensureSemantics();
    String? picked;
    var switched = 0;
    await mount(t, 900, onPick: (v) => picked = v, onSwitch: () => switched++);
    expect(find.bySemanticsLabel(RegExp('Code font[^]*Geist Mono')),
        findsOneWidget);
    expect(
        t.getSemantics(find.text('Reduce motion')),
        isSemantics(
            label: 'Reduce motion', hasToggledState: true, isToggled: false));

    await t.tap(find.text('Reduce motion'));
    expect(switched, 1);
    await t.tap(find.byKey(const Key('font')));
    await t.pumpAndSettle();
    await t.tap(find.text('JetBrains Mono'));
    await t.pumpAndSettle();
    expect(picked, 'j');
    handle.dispose();
  });
}
