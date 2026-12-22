import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_faces.dart';
import 'package:snippet/desk/desk_layout.dart';
import 'package:snippet/desk/desk_list.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rail.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_strip_name.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

// Nothing in the rail or list may have a fixed height: at 200% text every
// piece grows with its words, at the list's narrowest too.

const _long = 'Fix the false group outage failover profile check';

SessionInfo _session({String status = 'idle', Map<String, dynamic>? ask}) =>
    SessionInfo.fromJson({
      'id': 's',
      'title': _long,
      'status': status,
      'running': status == 'running',
      'folder': '/w/snippet-mobile-desktop',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200,
      'result_summary': 'PR #356 passed independent review and merged',
      'keep_awake': true,
      'total_changes': {'files': 9, 'added': 15200, 'removed': 2300},
      if (ask != null) 'attention': ask,
    });

DeskItem _item(SessionInfo? s,
        {bool group = false, DeskAsk? ask, int? pinnedAt}) =>
    DeskItem(
      key: group ? 'group:g' : 'session:s',
      title: _long,
      preview: 'Acra: On it, Opus is live now and working',
      faces: group ? const ['a', 'b', 'c'] : const ['a'],
      at: DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200,
      ask: ask,
      pinnedAt: pinnedAt,
      unread: false,
      agents: const {'a'},
      session: s,
      group: group
          ? GroupSummary.fromJson({'id': 'g', 'title': _long, 'members': []})
          : null,
    );

Widget _row(DeskItem i) => DeskListRow(
    item: i, onOpen: () {}, onOpenNew: () {}, onReply: () {}, onMenu: (_) {});

Widget _card(DeskItem i) => DeskNeedsCard(
    item: i, onOpen: () {}, onOpenNew: () {}, onDecide: (_) async => false);

Widget _list(List<DeskItem> items,
        {DeskFilter filter = DeskFilter.all,
        bool offline = false,
        String? error}) =>
    DeskList(
      items: items,
      filter: filter,
      only: DeskSessionsOnly.running,
      offline: offline,
      error: error,
      onFilter: (_, __) {},
      onSearch: () {},
      onNew: (_) {},
      onNewSession: () {},
      onOpen: (_) {},
      onOpenNew: (_) {},
      onReply: (_) {},
      onMenu: (_, __) {},
      onDecide: (_, __) async => false,
      onRetry: () {},
    );

Future<void> _pump(WidgetTester t, Widget child, double width, double scale,
    {double? height}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: MediaQuery(
      data: MediaQueryData(
          size: Size(width, height ?? 900),
          textScaler: TextScaler.linear(scale)),
      child: Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
              width: width,
              height: height,
              child:
                  height == null ? SingleChildScrollView(child: child) : child),
        ),
      ),
    ),
  ));
  await t.pump(const Duration(milliseconds: 200));
}

void main() {
  void desktop(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          await body(t);
          await t.pumpWidget(const SizedBox());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  const approval = DeskAsk('Needs your approval', DeskAct.decide);
  final pieces = <String, Widget>{
    'section label': const DeskSectionLabel('Working now'),
    'idle session row': _row(_item(_session())),
    'working session row': _row(_item(_session(status: 'running'))),
    'pinned session row': _row(_item(_session(), pinnedAt: 1)),
    'group row': _row(_item(null, group: true)),
    'needs-you card': _card(_item(_session(), ask: approval)),
    'pinned needs-you card':
        _card(_item(_session(), ask: approval, pinnedAt: 1)),
  };
  for (final width in const [kDeskListMinWidth - 26, kDeskListWidth - 26]) {
    for (final MapEntry(key: name, value: piece) in pieces.entries) {
      desktop('$name grows at 200% in $width', (t) async {
        final box = find.byType(piece.runtimeType);
        await _pump(t, piece, width, 1);
        final plain = t.getSize(box).height;
        await _pump(t, piece, width, 2);
        expect(t.takeException(), isNull);
        final big = t.getSize(box);
        expect(big.height, greaterThan(plain));
        for (final text in find
            .descendant(of: box, matching: find.byType(RichText))
            .evaluate()) {
          final r = t.getRect(find.byWidget(text.widget));
          expect(r.bottom, lessThanOrEqualTo(big.height));
          expect(r.right, lessThanOrEqualTo(width));
        }

        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: t.getCenter(box));
        await t.pump(const Duration(milliseconds: 200));
        expect(t.takeException(), isNull, reason: 'under the pointer');
        await mouse.removePointer();
      });
    }

    desktop('a failed approval fits at 200% in $width', (t) async {
      await _pump(t, pieces['needs-you card']!, width, 2);
      await t.tap(find.text('Approve'));
      await t.pump();
      expect(find.text('Retry'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  desktop('the whole list fits at 200%, full, empty, offline and failed',
      (t) async {
    final items = [_item(_session(), ask: approval), _item(null, group: true)];
    for (final list in [
      _list(items),
      _list(items, filter: DeskFilter.sessions, offline: true),
      for (final f in DeskFilter.values) _list(const [], filter: f),
      _list(const [], error: 'The machine did not answer in time'),
    ]) {
      await _pump(t, list, kDeskListMinWidth, 2, height: 900);
      expect(t.takeException(), isNull);
    }
  });

  desktop('rail faces and tools grow at 200%', (t) async {
    DeskRailFace face(String id, {bool group = false}) => DeskRailFace(
          id: id,
          name: group ? 'Harness Improvements' : 'Search Meeeee',
          faces: group ? const ['a', 'b', 'c'] : const ['a'],
          group: group,
          badge: DeskBadge.working,
          onTap: () {},
        );
    final rail = DeskRail(
      faces: [face('group:g', group: true), face('agent:a')],
      tools: [
        for (var i = 0; i < 6; i++)
          DeskRailTool('$i', 'tasks', 'Tool $i', (_) {}),
      ],
    );
    double tall(String key) => t.getSize(find.byKey(ValueKey(key))).height;
    await _pump(t, rail, deskRailWidth(1), 1, height: 900);
    double nameWidth() => t
        .renderObject<RenderBox>(find.byType(DeskStripName).first)
        .constraints
        .maxWidth;
    expect(nameWidth(), 60);
    final (group, agent) =
        (tall('desk-face-group:g'), tall('desk-face-agent:a'));
    await _pump(t, rail, deskRailWidth(2), 2, height: 900);
    expect(t.takeException(), isNull);
    expect(nameWidth(), 120);
    expect(tall('desk-face-group:g'), greaterThan(group));
    expect(tall('desk-face-agent:a'), greaterThan(agent));
    Rect tool(int i) => t.getRect(find.byKey(ValueKey('desk-tool-$i')));
    for (var i = 0; i < 6; i++) {
      expect(tool(i).center.dx, tool(0).center.dx);
      expect(tool(i).shortestSide, greaterThanOrEqualTo(28));
      if (i > 0) expect(tool(i).top, greaterThanOrEqualTo(tool(i - 1).bottom));
    }
    await _pump(t, rail, deskRailWidth(2), 2, height: 500);
    expect(tool(0).center.dx, tool(5).center.dx);
    expect(tool(1).top, greaterThanOrEqualTo(tool(0).bottom));
    expect(tool(5).bottom, lessThan(500));
  });
}
