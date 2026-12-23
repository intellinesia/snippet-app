import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/command_palette.dart';

void main() {
  final ran = <String>[];
  PaletteItem item(String title, {bool risky = false}) => PaletteItem(
      id: title,
      kind: PaletteKind.session,
      icon: 'x',
      title: title,
      risky: risky,
      run: () => ran.add(title));

  Future<void> open(WidgetTester t, List<PaletteItem> items,
      {List<String> recent = const []}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1300, 900);
    addTearDown(t.view.reset);
    ran.clear();
    SharedPreferences.setMockInitialValues({'palette.recent': recent});
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => showCommandPalette(c, items: items),
                child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  final stop = item('Stop the run', risky: true);
  final files = item('Browse files');

  testWidgets('Enter on opening never runs a risky command', (t) async {
    // An older build could have stored Stop as recent.
    await open(t, [stop, files], recent: ['Stop the run']);
    expect(find.text('Recent'), findsNothing);
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Browse files']);

    await open(t, [stop]);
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
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('Stop the run')));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.enter);
    expect(ran, ['Browse files']);

    await open(t, [stop, files]);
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
    expect(find.text("Files couldn't load"), findsOneWidget);

    down = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text("Files couldn't load"), findsNothing);
    expect(find.text('export.dart'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
