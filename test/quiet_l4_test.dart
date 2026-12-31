import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/quiet.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';
import 'package:snippet/app_icons.dart';
import 'package:snippet/snippet_icons.dart';

Widget _app(Widget child) => MaterialApp(theme: buildAppTheme(), home: child);

Finder _tabSemantics(String label, int i, int n) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == '$label tab, $i of $n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MkTabBar: icon-only, active tab is an inverted plate',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    final picked = <int>[];
    await t.pumpWidget(_app(
      Scaffold(
        bottomNavigationBar: MkTabBar(
          tabs: const [
            MkTab('Agents', 'agents'),
            MkTab('Sessions', 'sessions'),
            MkTab('Artifacts', 'artifacts'),
            MkTab('Tasks', 'list-checks'),
          ],
          selected: 1,
          onSelect: picked.add,
          onCompose: () {},
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Icon-only: no tab label text is painted.
    for (final l in ['Agents', 'Sessions', 'Artifacts', 'Tasks']) {
      expect(find.text(l), findsNothing, reason: '$l label still painted');
    }

    // The sliding indicator is the inverted near-white plate.
    final plate = t.widget<Container>(find.descendant(
        of: find.byKey(const ValueKey('tab-indicator')),
        matching: find.byType(Container)));
    expect((plate.decoration! as BoxDecoration).color, AppColors.fg1);

    // It centres on the selected tab's cell.
    final cell = t.getRect(_tabSemantics('Sessions', 2, 4));
    final indicator = t.getRect(find.byKey(const ValueKey('tab-indicator')));
    expect(indicator.center.dx, closeTo(cell.center.dx, 0.5));
    expect(indicator.center.dy, closeTo(cell.center.dy, 0.5));

    // Glyph ink inverts on the plate: the band copy is quiet, and the copy
    // drawn inside the plate is dark, so the selected glyph reads dark.
    AppIcon iconOf(String label, int i) => t.widget<AppIcon>(find.descendant(
        of: _tabSemantics(label, i, 4), matching: find.byType(AppIcon)));
    expect(iconOf('Agents', 1).color, AppColors.fg2);
    final inked = find.byWidgetPredicate(
        (w) => w is AppIcon && w.color == AppColors.bg);
    final onPlate = [
      for (var i = 0; i < inked.evaluate().length; i++)
        if (indicator.contains(t.getRect(inked.at(i)).center)) i,
    ];
    expect(onPlate, hasLength(1));

    // Semantics report the selected tab.
    expect(
        t
            .widget<Semantics>(_tabSemantics('Sessions', 2, 4))
            .properties
            .selected,
        isTrue);
    expect(
        t.widget<Semantics>(_tabSemantics('Agents', 1, 4)).properties.selected,
        isFalse);

    // Selection still works by tap.
    await t.tap(_tabSemantics('Tasks', 4, 4));
    await t.pumpAndSettle();
    expect(picked, [3]);
  },
      variant: const TargetPlatformVariant(
          {TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('QuietTabBar: selected tab carries the inverted plate',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(Scaffold(
      bottomNavigationBar: QuietTabBar(
          selected: QuietPlace.tasks, onSelect: (_) {}, onNew: () {}),
    )));
    await t.pumpAndSettle();
    final tab = t.widget<Container>(find
        .descendant(
            of: _tabSemantics('Tasks', 4, 4), matching: find.byType(Container))
        .first);
    expect((tab.decoration! as BoxDecoration).color, AppColors.fg1);
    expect(find.text('Tasks'), findsNothing);
  });

  testWidgets('AppIcon resolves named glyphs and falls back to appIcons',
      (t) async {
    await t.pumpWidget(_app(const Scaffold(
      body: Column(children: [
        AppIcon('search', size: 24),
        AppIcon('list-checks', size: 24),
        AppIcon('git-commit', size: 24),
      ]),
    )));
    await t.pumpAndSettle();
    // Every name draws from the one SnippetIcons font: named glyphs through
    // snippetGlyphs, the rest through appIcons.
    final icons = t.widgetList<Icon>(find.byType(Icon)).toList();
    expect(icons, hasLength(3));
    expect(icons.map((i) => i.icon!.fontFamily).toSet(), {'SnippetIcons'});
    expect(icons[0].icon, snippetGlyphs['search']);
    expect(icons[1].icon, snippetGlyphs['tasks']);
    expect(icons[2].icon, appIcons['git-commit']);
  });

  testWidgets('anchored menu groups rows and divides danger at the bottom',
      (t) async {
    String? picked;
    Future<String?> open(BuildContext context) => showAnchoredMenu<String>(
          context,
          anchor: context,
          title: 'Growth',
          sections: const [
            AnchoredMenuSection(label: 'Agent', items: [
              AnchoredMenuItem(value: 'model', icon: 'sliders', label: 'Model'),
              AnchoredMenuItem(value: 'pause', icon: 'pause', label: 'Pause'),
            ]),
            AnchoredMenuSection(danger: true, items: [
              AnchoredMenuItem(
                  value: 'delete', icon: 'trash', label: 'Delete agent'),
            ]),
          ],
        );
    await t.pumpWidget(_app(Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: Builder(builder: (context) {
          return TextButton(
            onPressed: () async => picked = await open(context),
            child: const Text('more'),
          );
        }),
      ),
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('more'));
    await t.pumpAndSettle();

    expect(find.text('Growth'), findsOneWidget);
    expect(find.text('Agent'), findsOneWidget);
    expect(find.text('Model'), findsOneWidget);
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Delete agent'), findsOneWidget);

    // The destructive row is drawn in danger ink.
    final danger = t.widget<Text>(find.text('Delete agent'));
    expect(danger.style!.color, AppColors.danger);

    // A hairline divides the destructive group.
    expect(
        find.byWidgetPredicate(
          (w) => w is Container && w.color == AppColors.line,
        ),
        findsWidgets);

    await t.tap(find.text('Delete agent'));
    await t.pumpAndSettle();
    expect(picked, 'delete');
  });
}
