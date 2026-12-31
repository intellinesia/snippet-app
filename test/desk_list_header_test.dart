// Every list's header: the name, its icons, the pills and the plus sit in
// the same places in each list, whatever it holds.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list.dart';
import 'package:snippet/theme.dart';

Widget _icon(String name) =>
    DeskHeaderIcon(name, key: ValueKey('i-$name'), label: name, onTap: (_) {});

/// A list's top: its header, its pills, then a first row.
Widget _list(
        {List<Widget> actions = const [],
        bool pills = false,
        bool plus = false,
        bool search = false}) =>
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DeskListHeader('Name',
          titleKey: const ValueKey('title'),
          actions: actions,
          search: search
              ? const SizedBox(key: ValueKey('search'), height: 30)
              : null),
      if (pills || plus)
        DeskPillsBar(
          pills: [
            if (pills)
              for (final p in ['All', 'Open', 'Done', 'Cancelled'])
                DeskFilterChip(
                    key: ValueKey('p-$p'),
                    label: p,
                    selected: p == 'All',
                    onTap: () {}),
          ],
          end: plus
              ? DeskNew(key: const ValueKey('plus'), onTap: (_) {})
              : null,
        ),
      const SizedBox(key: ValueKey('first'), height: 40),
    ]);

Future<Map<String, Rect>> _measure(WidgetTester t, Widget list,
    {double width = 400}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, height: 400, child: list)),
    ),
  ));
  await t.pump();
  Rect? at(String k) {
    final f = find.byKey(ValueKey(k));
    return f.evaluate().isEmpty ? null : t.getRect(f);
  }

  return {
    for (final k in [
      'title',
      'search',
      'first',
      'plus',
      'p-All',
      'i-search',
      'i-filter'
    ])
      if (at(k) != null) k: at(k)!,
  };
}

final _desk = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  testWidgets('the name and icons sit in one place in every header',
      (t) async {
    final bare = await _measure(t, _list());
    final two = await _measure(
        t, _list(actions: [_icon('filter'), _icon('search')], pills: true));
    final tasks = await _measure(t,
        _list(actions: [_icon('filter'), _icon('search')], pills: true, plus: true));
    final plusOnly = await _measure(t, _list(plus: true));
    for (final m in [two, tasks, plusOnly]) {
      expect(m['title']!.topLeft, bare['title']!.topLeft);
    }
    // The last icon of the title row ends where the plus under it ends.
    expect(tasks['i-search']!.right, tasks['plus']!.right);
    expect(tasks['i-search']!.right, 400 - 10);
    expect(tasks['i-search']!.center.dy,
        closeTo(tasks['title']!.center.dy, 0.5));
    // The pills row starts at the same height in each list that has one.
    expect(tasks['p-All']!.top, two['p-All']!.top);
    expect(tasks['plus']!.center.dy, closeTo(tasks['p-All']!.center.dy, 0.5));
    expect(plusOnly['plus']!.top, tasks['plus']!.top);
    // The first row follows at the same height.
    expect(tasks['first']!.top, two['first']!.top);
    expect(plusOnly['first']!.top, tasks['first']!.top);
  }, variant: _desk);

  testWidgets('opening search keeps the rows under it where they were',
      (t) async {
    final shut = await _measure(t,
        _list(actions: [_icon('search')], pills: true, plus: true));
    final open = await _measure(
        t, _list(actions: [_icon('search')], pills: true, plus: true, search: true));
    expect(open['search'], isNotNull);
    expect(open['p-All'], shut['p-All']);
    expect(open['first'], shut['first']);
  }, variant: _desk);

  testWidgets('in the narrowest list the pills give way, not the plus',
      (t) async {
    final m = await _measure(
        t,
        _list(actions: [_icon('filter'), _icon('search')], pills: true, plus: true),
        width: 260);
    expect(m['plus']!.right, 260 - 10);
    expect(m['i-search']!.right, 260 - 10);
    expect(t.takeException(), isNull);
  }, variant: _desk);
}
