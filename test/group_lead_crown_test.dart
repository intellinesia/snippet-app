import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/presence.dart';
import 'package:snippet/screens/group_panel.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';

import 'support/wake_fakes.dart';

const _shotKey = ValueKey('group-lead-crown-shot');
const _normalLeadName = 'Revenue Scout';
const _longLeadName =
    'Revenue Scout With An Exceptionally Long Display Name That Must Ellipse';

class _Client extends FakeWakeClient {
  _Client({this.leadName = _normalLeadName});

  final String leadName;
  final _events = DeviceEventHub.local();
  final PresenceStore _presence =
      PresenceStore(Stream<DeviceEventFrame>.empty());

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  PresenceStore get presence => _presence;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'scout', 'display_name': leadName}),
        CoordinationAgent.fromJson({'id': 'miner', 'display_name': 'Miner'}),
        CoordinationAgent.fromJson(
            {'id': 'snippet', 'display_name': 'Snippet'}),
      ];
}

GroupSummary _group({String lead = 'scout'}) => GroupSummary.fromJson({
      'id': 'group:crown',
      'title': 'Launch room',
      'members': [
        {'kind': 'human', 'id': 'human'},
        {'kind': 'agent', 'id': 'scout'},
        {'kind': 'agent', 'id': 'miner'},
      ],
      'lead': lead,
      'created_at': '2026-11-12T00:00:00Z',
    });

Finder _leadTooltip() => find.byTooltip('Group lead');

Finder _crownBox() => find
    .descendant(
        of: find.byType(GroupLeadCrown), matching: find.byType(SizedBox))
    .first;

Future<void> _setTheme(bool light) async {
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
}

Future<void> _pumpDesktop(
  WidgetTester tester, {
  required _Client client,
  double width = 340,
  double height = 720,
  bool light = false,
  double textScale = 1,
  String lead = 'scout',
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await _setTheme(light);
  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Container(
        color: AppColors.panelBg,
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: GroupInfoPanel(
            key: ValueKey('desktop-group-${client.leadName}'),
            client: client,
            group: _group(lead: lead),
            docked: true,
            onOpenTasks: () {},
            onClose: () {},
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  debugDefaultTargetPlatformOverride = null;
}

Future<void> _pumpMobile(
  WidgetTester tester, {
  required _Client client,
  double width = 390,
  double height = 844,
  bool light = false,
  double textScale = 1,
  String lead = 'scout',
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await _setTheme(light);
  await tester.pumpWidget(RepaintBoundary(
    key: _shotKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SafeArea(
          child: GroupInfoPanel(
              key: ValueKey('mobile-group-${client.leadName}'),
              client: client,
              group: _group(lead: lead)),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  debugDefaultTargetPlatformOverride = null;
}

void _expectNoRoleCopy() {
  expect(find.text('Lead'), findsNothing);
  expect(find.text('Owner'), findsNothing);
  expect(find.text('Member'), findsNothing);
  expect(find.text('Admin'), findsNothing);
  expect(find.text('Agent'), findsNothing);
  expect(find.text('Leads the group'), findsNothing);
}

void _expectCrownSemantics() {
  expect(_leadTooltip(), findsOneWidget);
  expect(
    find.ancestor(
      of: _leadTooltip(),
      matching: find.byWidgetPredicate((widget) =>
          widget is Semantics && widget.properties.label == 'Group lead'),
    ),
    findsOneWidget,
  );
}

void _expectInlineWithName(WidgetTester tester, String name) {
  final textRect = tester.getRect(find.text(name));
  final crownRect = tester.getRect(_crownBox());
  expect(crownRect.left - textRect.right, closeTo(6, 0.75));
  expect((crownRect.center.dy - textRect.center.dy).abs(), lessThan(3));
}

void _expectOwnerNotCrowned(Type rowType) {
  final ownerRow =
      find.ancestor(of: find.text('You'), matching: find.byType(rowType)).first;
  expect(find.descendant(of: ownerRow, matching: find.byType(GroupLeadCrown)),
      findsNothing);
}

Map<String, double> _rect(Rect rect) => {
      'x': rect.left,
      'y': rect.top,
      'width': rect.width,
      'height': rect.height,
    };

Future<void> _shotAndMeasure(
  WidgetTester tester,
  String name, {
  required String layout,
  required bool light,
  required String leadName,
  required Type rowType,
}) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await tester.runAsync(() async {
    await Directory(dir).create(recursive: true);
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List(), flush: true);
    image.dispose();
  });

  final textRect = tester.getRect(find.text(leadName));
  final crownRect = tester.getRect(_crownBox());
  final leadRow = find
      .ancestor(of: find.text(leadName), matching: find.byType(rowType))
      .first;
  final rowRect = tester.getRect(leadRow);
  final measurements = {
    'capture': '$name.png',
    'layout': layout,
    'theme': light ? 'light' : 'dark',
    'device_pixel_ratio': tester.view.devicePixelRatio,
    'viewport_px': {
      'width': tester.view.physicalSize.width,
      'height': tester.view.physicalSize.height,
    },
    'opaque_background': true,
    'lead_name_rect_px': _rect(textRect),
    'crown_rect_px': _rect(crownRect),
    'member_row_rect_px': _rect(rowRect),
    'spacing_between_name_and_crown_px': crownRect.left - textRect.right,
    'vertical_center_delta_px': crownRect.center.dy - textRect.center.dy,
    'crown_inside_member_row': rowRect.contains(crownRect.center),
    'crown_tooltip': 'Group lead',
    'crown_semantics': 'Group lead',
    'add_member_visible': find.bySemanticsLabel('Add member').evaluate().isNotEmpty,
    'separate_lead_row_visible': find.text('Lead').evaluate().isNotEmpty,
    'role_captions_visible': [
      'Owner',
      'Member',
      'Admin',
      'Agent',
      'Leads the group'
    ].any((text) => find.text(text).evaluate().isNotEmpty),
  };
  File('$dir/$name.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(measurements),
      flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('desktop members use one inline crown and no role copy',
      (tester) async {
    addTearDown(tester.view.reset);
    await _pumpDesktop(tester, client: _Client(), width: 292);

    expect(find.text('Members'), findsOneWidget);
    expect(find.bySemanticsLabel('Add member'), findsOneWidget);
    _expectNoRoleCopy();
    _expectCrownSemantics();
    _expectInlineWithName(tester, _normalLeadName);
    _expectOwnerNotCrowned(GroupPanelMemberRow);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone members use one inline crown and no role copy',
      (tester) async {
    addTearDown(tester.view.reset);
    await _pumpMobile(tester, client: _Client(), width: 360);

    expect(find.bySemanticsLabel('Add member'), findsOneWidget);
    _expectNoRoleCopy();
    _expectCrownSemantics();
    _expectInlineWithName(tester, _normalLeadName);
    _expectOwnerNotCrowned(MkRow);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the human owner is crowned when actually marked as lead',
      (tester) async {
    addTearDown(tester.view.reset);
    await _pumpDesktop(tester, client: _Client(), width: 292, lead: 'human');

    expect(_leadTooltip(), findsOneWidget);
    final ownerRow = find
        .ancestor(
            of: find.text('You'), matching: find.byType(GroupPanelMemberRow))
        .first;
    expect(find.descendant(of: ownerRow, matching: find.byType(GroupLeadCrown)),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the crown scales with member name text', (tester) async {
    addTearDown(tester.view.reset);
    await _pumpMobile(tester, client: _Client(), width: 390, textScale: 2);

    expect(_leadTooltip(), findsOneWidget);
    final crownSize = tester.getSize(_crownBox());
    expect(crownSize.width, closeTo(31, 0.2));
    expect(crownSize.height, closeTo(31, 0.2));
    _expectInlineWithName(tester, _normalLeadName);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long desktop lead names ellipsize without losing the crown',
      (tester) async {
    addTearDown(tester.view.reset);
    await _pumpDesktop(tester,
        client: _Client(leadName: _longLeadName), width: 292);

    expect(_leadTooltip(), findsOneWidget);
    final row = find
        .ancestor(
            of: find.text(_longLeadName),
            matching: find.byType(GroupPanelMemberRow))
        .first;
    final rowRect = tester.getRect(row);
    final crownRect = tester.getRect(_crownBox());
    expect(rowRect.contains(crownRect.center), isTrue);
    expect(crownRect.right, lessThanOrEqualTo(rowRect.right));
    _expectInlineWithName(tester, _longLeadName);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long phone lead names ellipsize without losing the crown',
      (tester) async {
    addTearDown(tester.view.reset);
    await _pumpMobile(tester,
        client: _Client(leadName: _longLeadName), width: 360);

    expect(_leadTooltip(), findsOneWidget);
    final row = find
        .ancestor(of: find.text(_longLeadName), matching: find.byType(MkRow))
        .first;
    final rowRect = tester.getRect(row);
    final crownRect = tester.getRect(_crownBox());
    expect(rowRect.contains(crownRect.center), isTrue);
    expect(crownRect.right, lessThanOrEqualTo(rowRect.right));
    _expectInlineWithName(tester, _longLeadName);
    expect(tester.takeException(), isNull);
  });

  testWidgets('write desktop visual captures and measurements', (tester) async {
    const dir = String.fromEnvironment('SHOT_DIR');
    if (dir.isEmpty) return;
    addTearDown(tester.view.reset);
    for (final light in [false, true]) {
      final suffix = light ? 'light' : 'dark';
      for (final width in [292.0, 420.0]) {
        await _pumpDesktop(tester,
            client: _Client(), width: width, light: light);
        expect(tester.takeException(), isNull);
        await _shotAndMeasure(
          tester,
          'desktop-${width.round()}-$suffix',
          layout: 'desktop',
          light: light,
          leadName: _normalLeadName,
          rowType: GroupPanelMemberRow,
        );
      }
      await _pumpDesktop(tester,
          client: _Client(leadName: _longLeadName), width: 292, light: light);
      expect(tester.takeException(), isNull);
      await _shotAndMeasure(
        tester,
        'desktop-292-long-$suffix',
        layout: 'desktop',
        light: light,
        leadName: _longLeadName,
        rowType: GroupPanelMemberRow,
      );
    }
  });

  testWidgets('write mobile visual captures and measurements', (tester) async {
    const dir = String.fromEnvironment('SHOT_DIR');
    if (dir.isEmpty) return;
    addTearDown(tester.view.reset);
    for (final light in [false, true]) {
      final suffix = light ? 'light' : 'dark';
      for (final width in [360.0, 430.0]) {
        await _pumpMobile(tester,
            client: _Client(), width: width, light: light);
        expect(tester.takeException(), isNull);
        await _shotAndMeasure(
          tester,
          'mobile-${width.round()}-$suffix',
          layout: 'mobile',
          light: light,
          leadName: _normalLeadName,
          rowType: MkRow,
        );
      }
      await _pumpMobile(tester,
          client: _Client(leadName: _longLeadName), width: 360, light: light);
      expect(tester.takeException(), isNull);
      await _shotAndMeasure(
        tester,
        'mobile-360-long-$suffix',
        layout: 'mobile',
        light: light,
        leadName: _longLeadName,
        rowType: MkRow,
      );
    }
  });
}
