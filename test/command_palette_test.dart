import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/command_palette.dart';
import 'package:snippet/desk/desk_lines.dart';

void main() {
  final ran = <String>[];
  PaletteItem item(String title,
          {bool risky = false,
          PaletteKind kind = PaletteKind.session,
          int? action}) =>
      PaletteItem(
          id: kind == PaletteKind.session ? title : '${kind.name}:$title',
          kind: kind,
          icon: 'x',
          title: title,
          risky: risky,
          action: action,
          starter: action != null,
          run: () => ran.add(title));

  Future<void> open(WidgetTester t, List<PaletteItem> items,
      {List<String> recent = const [],
      List<PaletteSource> sources = const []}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1300, 900);
    addTearDown(t.view.reset);
    ran.clear();
    SharedPreferences.setMockInitialValues({'palette.recent': recent});
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () =>
                    showCommandPalette(c, items: items, sources: sources),
                child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  final stop = item('Stop the run', risky: true);
  final files = item('Browse files', action: 0);

  /// The title of the row the bar marks.
  String marked(WidgetTester t) => t
      .widgetList<DeskLine>(find.byType(DeskLine))
      .where((l) => l.active)
      .map((l) => l.title)
      .join('|');

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byType(TextField), text);
    await t.pumpAndSettle();
  }

  testWidgets('Enter on opening never runs a risky command', (t) async {
    // An older build could have stored Stop as recent.
    await open(t, [stop, files], recent: ['Stop the run']);
    expect(find.text('Recent'), findsNothing);
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Browse files']);

    await open(t, [stop]);
    await type(t, '>');
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, isEmpty);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Stop the run']);
    final saved = await SharedPreferences.getInstance();
    expect(saved.getStringList('palette.recent') ?? [], isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('typing a risky command selects it', (t) async {
    await open(t, [stop, files]);
    await t.enterText(find.byType(TextField), 'stop');
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Stop the run']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a lone filter sign or a cleared box counts as empty',
      (t) async {
    for (final text in ['>', '> ', '']) {
      await open(t, [stop, files]);
      await t.enterText(find.byType(TextField), 'stop');
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), text);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.enter);
      expect(ran, ['Browse files'], reason: '"$text"');
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a pointer over a risky row does not aim Enter at it',
      (t) async {
    await open(t, [stop, files]);
    await type(t, '>');
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('Stop the run')));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Browse files']);

    await open(t, [stop, files]);
    await type(t, '>');
    await t.tap(find.text('Stop the run'));
    await t.pumpAndSettle();
    expect(ran, ['Stop the run']);
    await mouse.removePointer();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a source that fails to load says so and can be retried',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1300, 900);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    var down = true;
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => showCommandPalette(c, items: [
                      files
                    ], sources: [
                      PaletteSource(
                          PaletteKind.file,
                          () async => down
                              ? throw Exception('offline')
                              : [
                                  PaletteItem(
                                      id: 'f',
                                      kind: PaletteKind.file,
                                      icon: 'file',
                                      title: 'export.dart',
                                      run: () {})
                                ]),
                    ]),
                child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'export');
    await t.pumpAndSettle();
    expect(find.text("Files could not load"), findsOneWidget);

    down = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text("Files could not load"), findsNothing);
    expect(find.text('export.dart'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  final alpha = item('Export tests', kind: PaletteKind.tab);
  final beta = item('Fix the CSV export', kind: PaletteKind.chat);
  PaletteItem file(String name) => item(name, kind: PaletteKind.file);

  testWidgets('late files never move what Enter opens', (t) async {
    final late = Completer<List<PaletteItem>>();
    await open(t, [alpha, beta],
        sources: [PaletteSource(PaletteKind.file, () => late.future)]);
    await type(t, 'export');
    expect(marked(t), 'Export tests');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Files, searching'), findsOneWidget);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(marked(t), 'Fix the CSV export');

    late.complete([file('export'), file('export.dart')]);
    await t.pumpAndSettle();
    expect(find.text('Files, searching'), findsNothing);
    expect(find.text('export.dart'), findsOneWidget);
    expect(marked(t), 'Fix the CSV export');
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Fix the CSV export']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an exact command comes first', (t) async {
    final changes = item('Changes', action: 1);
    await open(t, [item('Changes', kind: PaletteKind.chat), changes]);
    await type(t, 'changes');
    final lines = t.widgetList<DeskLine>(find.byType(DeskLine)).toList();
    expect(lines.first.detail, 'Command');
    expect(lines.first.active, isTrue);
    expect(find.text('Enter  Run'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Tab changes scope, and an empty one searches everything',
      (t) async {
    await open(t, [alpha, files]);
    await type(t, 'export');
    for (var i = 0; i < 3; i++) {
      await press(t, LogicalKeyboardKey.tab);
    }
    expect(find.text('No matches for “export”'), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, isEmpty);
    expect(marked(t), 'Export tests');
    expect(find.widgetWithText(TextField, 'export'), findsOneWidget);

    // A prefix gives way to the scope chosen over it.
    await type(t, '/ export');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(t, LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'export'), findsOneWidget);
    expect(find.text('No matches for “export”'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Enter retries the source the bar is on', (t) async {
    var tries = 0;
    await open(t, [alpha], sources: [
      PaletteSource(PaletteKind.file, () async {
        if (tries++ == 0) throw Exception('offline');
        return [file('export.dart')];
      })
    ]);
    await type(t, 'export');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(find.text('Enter  Retry'), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, isEmpty);
    expect(find.text('export.dart'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a narrow window fits search at 200%', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await open(t, [alpha, beta, files]);
    t.view.physicalSize = const Size(520, 500);
    await type(t, 'export');
    expect(t.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
