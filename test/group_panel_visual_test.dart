import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/group_mute.dart';
import 'package:snippet/presence.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifact_placeholder.dart';
import 'package:snippet/theme.dart';

import 'support/wake_fakes.dart';

const _ids = [
  'acra',
  'duke',
  'miner',
  'scribe',
  'pilot',
  'relay',
  'sage',
  'echo',
];

const _names = {
  'acra': 'Acra | Harness Architect',
  'duke': 'Duke | Lear Engineer',
  'miner': 'Miner',
  'scribe': 'Scribe',
  'pilot': 'Pilot',
  'relay': 'Relay',
  'sage': 'Sage',
  'echo': 'Echo',
};

class _Client extends FakeWakeClient {
  // Presence listeners must not dial the invalid daemon websocket in tests.
  final PresenceStore _presence =
      PresenceStore(Stream<DeviceEventFrame>.empty());

  @override
  PresenceStore get presence => _presence;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        for (final id in _ids)
          CoordinationAgent.fromJson({'id': id, 'display_name': _names[id]}),
      ];
}

GroupSummary _group({
  int agents = 2,
  bool noLead = false,
  String title = 'Harness Improvements and a deliberately long group title',
}) {
  final ids = _ids.take(agents).toList();
  return GroupSummary.fromJson({
    'id': 'group:visual',
    'title': title,
    'members': [
      {'kind': 'human', 'id': 'local'},
      for (final id in ids) {'kind': 'agent', 'id': id},
    ],
    'lead': noLead || ids.isEmpty ? '' : ids.first,
    'created_at': '2026-11-12T00:00:00Z',
  });
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    await Directory(dir).create(recursive: true);
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pumpPanel(
  WidgetTester t, {
  required bool light,
  required double width,
  required GroupSummary group,
  bool hoverRemove = false,
  bool muted = false,
  double height = 720,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, height);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  mutedGroups.value = const {};
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('shot'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Container(
        color: AppColors.panelBg,
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: GroupInfoPanel(
            key: ValueKey(
                'panel-${group.members.length}-${group.lead}-$muted-$width'),
            client: _Client(),
            group: group,
            docked: true,
            onOpenTasks: () {},
            onClose: () {},
          ),
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
  if (muted) {
    mutedGroups.value = {'group:visual'};
    await t.pump();
  }
  if (hoverRemove) {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse
        .moveTo(t.getCenter(find.text('Acra | Harness Architect').first));
    await t.pump();
  }
}

Future<void> _pumpArtifactStrip(WidgetTester t, {required bool light}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(292, 180);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('shot'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Container(
        color: AppColors.panelBg,
        padding: const EdgeInsets.all(18),
        alignment: Alignment.centerLeft,
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ArtifactPlaceholder(
                kind: 'file', name: 'app-release.apk', width: 64),
            SizedBox(width: 18),
            SizedBox(
              width: 64,
              height: 52.2,
              child: ArtifactPlaceholder(
                  kind: 'file', name: 'app-release.apk', width: 64),
            ),
            SizedBox(width: 18),
            ArtifactPlaceholder(kind: 'collection', width: 64),
          ],
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final light in [true, false]) {
    final suffix = light ? 'light' : 'dark';

    testWidgets('group panel widths $suffix', (tester) async {
      addTearDown(tester.view.reset);
      for (final width in [292.0, 420.0]) {
        await _pumpPanel(tester, light: light, width: width, group: _group());
        expect(find.text('Members'), findsOneWidget);
        expect(find.text('Delete group'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _shot(tester, 'group-panel-${width.round()}-$suffix');
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('group panel states $suffix', (tester) async {
      addTearDown(tester.view.reset);
      final cases = <(String, GroupSummary, bool)>[
        ('one-member', _group(agents: 0), false),
        ('many-members', _group(agents: 7), false),
        ('no-lead', _group(noLead: true), false),
        ('muted-on', _group(), true),
      ];
      for (final (name, group, muted) in cases) {
        await _pumpPanel(
          tester,
          light: light,
          width: 292,
          group: group,
          muted: muted,
          height: name == 'many-members' ? 1000 : 720,
        );
        expect(tester.takeException(), isNull);
        await _shot(tester, 'group-panel-$name-$suffix');
      }
      mutedGroups.value = const {};
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('group panel hover remove $suffix', (tester) async {
      addTearDown(tester.view.reset);
      await _pumpPanel(
        tester,
        light: light,
        width: 292,
        group: _group(),
      );
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await _shot(tester, 'group-panel-focus-remove-$suffix');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
          tester.getCenter(find.text('Acra | Harness Architect').first));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _shot(tester, 'group-panel-hover-remove-$suffix');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('artifact placeholders $suffix', (tester) async {
      addTearDown(tester.view.reset);
      await _pumpArtifactStrip(tester, light: light);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'artifact-placeholders-$suffix');
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
