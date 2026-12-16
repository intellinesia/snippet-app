import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/chat/run_head.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_phone_list.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('icon-alignment-shot')));
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void _measure(String name, List<String> lines) {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  File('$dir/$name.txt').writeAsStringSync('${lines.join('\n')}\n');
}

TaskItem _task(String id, TaskStatus status) => TaskItem.fromJson({
      'id': id,
      'title': 'Alignment fixture $id',
      'status': status.wire,
      'priority': 2,
      'created_by_kind': 'agent',
      'created_by_id': 'lead',
      'session_id': 's1',
      'updated_at': DateTime.now()
          .subtract(const Duration(minutes: 4))
          .toUtc()
          .toIso8601String(),
    });

Widget _taskRows() {
  final statuses = [
    TaskStatus.inProgress,
    TaskStatus.inReview,
    TaskStatus.todo,
    TaskStatus.done,
    TaskStatus.failed,
    TaskStatus.cancelled,
  ];
  return SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(top: 18),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(children: [
          for (var i = 0; i < statuses.length; i++)
            PhoneTaskCard(
              key: ValueKey('capture-task-${statuses[i].wire}'),
              task: _task('t-${statuses[i].wire}', statuses[i]),
              owner: null,
              onTap: () {},
              last: i == statuses.length - 1,
            ),
        ]),
      ),
    ),
  );
}

Widget _listAndMenuRows() {
  final plain = appMenuItem<String>(value: 'plain', label: 'Copy text');
  final marked = appMenuItem<String>(
      value: 'marked', label: 'Open thread', icon: 'external-link');
  return SafeArea(
    child: SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 18),
        MkGroup(children: const [
          MkGroupRow(
              key: ValueKey('group-tiled'),
              label: 'Tinted icon row',
              icon: 'check'),
          MkGroupRow(
              key: ValueKey('group-bare'),
              label: 'Bare icon row',
              icon: 'check',
              bareIcon: true),
        ]),
        const SizedBox(height: 22),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(children: [
            marked.child!,
            plain.child!,
          ]),
        ),
        const SizedBox(height: 24),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: const [
              ReceiptTicks(
                  key: ValueKey('receipt-sending'),
                  delivered: false,
                  sending: true),
              SizedBox(height: 8),
              ReceiptTicks(key: ValueKey('receipt-sent'), delivered: false),
              SizedBox(height: 8),
              ReceiptTicks(key: ValueKey('receipt-delivered'), delivered: true),
            ]),
          ),
        ),
      ]),
    ),
  );
}

Future<void> _pumpScene(WidgetTester tester, Widget scene, bool light) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await tester.pumpWidget(RepaintBoundary(
    key: const ValueKey('icon-alignment-shot'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Scaffold(backgroundColor: AppColors.bg, body: scene),
    ),
  ));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final light in [false, true]) {
    final suffix = light ? 'light' : 'dark';
    testWidgets('mobile task status icon alignment capture $suffix',
        (tester) async {
      addTearDown(tester.view.reset);
      await _pumpScene(tester, _taskRows(), light);
      final lines = <String>[];
      double? firstCentre;
      for (final status in [
        TaskStatus.inProgress,
        TaskStatus.inReview,
        TaskStatus.todo,
        TaskStatus.done,
        TaskStatus.failed,
        TaskStatus.cancelled,
      ]) {
        final row = find.byKey(ValueKey('capture-task-${status.wire}'));
        final mark = tester.getRect(find.descendant(
            of: row, matching: find.byType(MkStateMark)));
        final title = tester.getRect(find.descendant(
            of: row,
            matching: find.textContaining('Alignment fixture t-')));
        firstCentre ??= mark.center.dx;
        expect(mark.size, const Size(22, 22));
        expect(mark.center.dx, closeTo(firstCentre, 0.01));
        lines.add(
            '${status.wire}: mark=${mark.left.toStringAsFixed(1)}..${mark.right.toStringAsFixed(1)} centre=${mark.center.dx.toStringAsFixed(1)} titleX=${title.left.toStringAsFixed(1)} gap=${(title.left - mark.right).toStringAsFixed(1)}');
      }
      _measure('task-status-geometry-$suffix', lines);
      await _shot(tester, 'task-status-rows-$suffix');
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile list menu and receipt icon alignment capture $suffix',
        (tester) async {
      addTearDown(tester.view.reset);
      await _pumpScene(tester, _listAndMenuRows(), light);
      // 'check' is a Quiet v4 glyph: an SvgPicture inside the AppIcon box.
      final tiled = tester.getRect(find.descendant(
          of: find.byKey(const ValueKey('group-tiled')),
          matching: find.byType(SvgPicture)));
      final bare = tester.getRect(find.descendant(
          of: find.byKey(const ValueKey('group-bare')),
          matching: find.byType(SvgPicture)));
      expect(bare.center.dx, closeTo(tiled.center.dx, 0.01));
      final menuIcon = tester.getCenter(find.byType(AppIcon).last);
      final receiptRects = [
        for (final key in ['receipt-sending', 'receipt-sent', 'receipt-delivered'])
          tester.getRect(find.byKey(ValueKey(key))),
      ];
      for (final rect in receiptRects) {
        expect(rect.size, const Size(14, 14));
        expect(rect.right, closeTo(receiptRects.first.right, 0.01));
      }
      _measure('list-menu-receipt-geometry-$suffix', [
        'group tiled icon centre=${tiled.center.dx.toStringAsFixed(1)}',
        'group bare icon centre=${bare.center.dx.toStringAsFixed(1)}',
        'menu explicit icon centre=${menuIcon.dx.toStringAsFixed(1)} labelX=64.0',
        for (var i = 0; i < receiptRects.length; i++)
          'receipt[$i]=${receiptRects[i].left.toStringAsFixed(1)}..${receiptRects[i].right.toStringAsFixed(1)} centre=${receiptRects[i].center.dx.toStringAsFixed(1)}',
      ]);
      await _shot(tester, 'list-menu-receipt-rows-$suffix');
      expect(tester.takeException(), isNull);
    });
  }
}
