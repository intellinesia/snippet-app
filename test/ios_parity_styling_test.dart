import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/app_popover.dart';
import 'package:snippet/glass.dart';
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/theme.dart';

Widget _app(Widget child) => MaterialApp(theme: buildAppTheme(), home: child);

Finder _tab(int i) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'T$i tab, $i of 4');

final _compose = find
    .byWidgetPredicate((w) => w is Semantics && w.properties.label == 'New');

const _bothPhones =
    TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => Glass.enabled = true);

  // Phone shell geometry: no compose FAB, 10 side margins with a 4 inner
  // inset, composer 8 above the bar, last list row 16 above the composer.
  for (final inset in [34.0, 0.0]) {
    testWidgets('bar, dock and clearance (bottom inset $inset)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 852);
      t.view.padding = FakeViewPadding(bottom: inset);
      addTearDown(t.view.reset);
      late double clearance;
      // The shell docks the bar as a solid band (PR #356): no extendBody.
      await t.pumpWidget(_app(Scaffold(
        bottomNavigationBar: MkTabBar(
          tabs: [for (var i = 1; i <= 4; i++) MkTab('T$i', 'agents')],
          selected: 0,
          onSelect: (_) {},
          onCompose: () {},
          fab: false,
        ),
        body: Stack(children: [
          Builder(builder: (c) {
            clearance = MkIndexComposer.clearance(c);
            return const SizedBox.expand();
          }),
          const MkIndexComposerDock(child: MkIndexComposer(hint: 'Message')),
        ]),
      )));
      await t.pumpAndSettle();

      expect(_compose, findsNothing, reason: 'compose FAB still drawn');
      final bar = t.getRect(find.byType(MkTabBar));
      final first = t.getRect(_tab(1));
      final last = t.getRect(_tab(4));
      expect(first.left, 8);
      expect(393 - last.right, 8);
      expect(bar.height, MK.tabBand + inset);

      final composer =
          t.getRect(find.byKey(const ValueKey('mk-index-composer')));
      expect(composer.height, 56);
      for (final key in [
        'mk-index-plus-face',
        'mk-index-mic-face',
        'mk-index-send-face',
      ]) {
        expect(t.getSize(find.byKey(ValueKey(key))), const Size(32, 32));
      }
      expect(bar.top - composer.bottom, MkIndexComposer.dockGap);
      // A list padded by [clearance] ends rowGap above the composer; the
      // body ends at the docked bar's top.
      expect(composer.top - (bar.top - clearance), MkIndexComposer.rowGap);
      debugPrint('${defaultTargetPlatform.name} inset $inset: bar ${bar.top}'
          '..${bar.bottom}, composer ${composer.top}..${composer.bottom}, '
          'clearance $clearance');
    }, variant: _bothPhones);
  }

  // The docked band is solid on both phones whatever the translucency
  // setting (boss ruling, PR #356).
  testWidgets('the phone bar never blurs, glass on or off', (t) async {
    Future<int> blurs() async {
      await t.pumpWidget(_app(Scaffold(
        bottomNavigationBar: MkTabBar(
          tabs: [for (var i = 1; i <= 4; i++) MkTab('T$i', 'agents')],
          selected: 0,
          onSelect: (_) {},
          onCompose: () {},
          fab: false,
        ),
      )));
      await t.pump();
      return find
          .descendant(
              of: find.byType(MkTabBar), matching: find.byType(BackdropFilter))
          .evaluate()
          .length;
    }

    Glass.enabled = true;
    expect(await blurs(), 0);
    Glass.enabled = false;
    expect(await blurs(), 0);
  }, variant: _bothPhones);

  testWidgets('anchored menu surface: glass on iPhone, opaque on Android',
      (t) async {
    await t.pumpWidget(_app(const Scaffold(
        body: Center(child: AppPopoverSurface(child: Text('Row'))))));
    final glass = find.byType(MkSheetGlass);
    final blur = find.byType(BackdropFilter);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      expect(glass, findsOneWidget);
      expect(blur, findsOneWidget);
      final fill = t.widget<ColoredBox>(
          find.descendant(of: glass, matching: find.byType(ColoredBox)).first);
      expect(fill.color, MK.sheetFill);
    } else {
      expect(glass, findsNothing);
      expect(blur, findsNothing);
    }
  }, variant: _bothPhones);

  testWidgets('expanded sheets take glass on iPhone', (t) async {
    await t.pumpWidget(_app(const Scaffold(
        body: AppSheetSurface(expand: true, child: SizedBox.expand()))));
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    expect(find.byType(MkSheetGlass), ios ? findsOneWidget : findsNothing);
    expect(find.byType(BackdropFilter), ios ? findsOneWidget : findsNothing);
  }, variant: _bothPhones);

  testWidgets('section heads: 14/400 third ink on both phones', (t) async {
    await t.pumpWidget(_app(const Scaffold(
        body: Column(children: [
      MkSection('Head'),
      MkGroup(header: 'Group', children: [SizedBox(height: 10)])
    ]))));
    for (final label in ['Head', 'Group']) {
      final style = t.widget<Text>(find.text(label)).style!;
      expect(style.fontSize, 14, reason: label);
      expect(style.fontWeight, FontWeight.w400, reason: label);
      expect(style.color, AppColors.fg3, reason: label);
    }
  }, variant: _bothPhones);
}
