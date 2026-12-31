// Processes, the file viewer and the editor wear the Settings shell on the
// phone; a picture keeps the full-screen viewer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/editor.dart';
import 'package:snippet/screens/file_preview_parts.dart';
import 'package:snippet/screens/file_viewer.dart';
import 'package:snippet/screens/processes.dart';
import 'package:snippet/theme.dart';

const _code = 'void main() {\n  print(1);\n}\n';

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 't');
  @override
  Future<FileContent> readFile(String path) async => FileContent.fromJson(
      {'path': path, 'content': _code, 'size': _code.length, 'hash': 'h'});
  @override
  Future<List<Map<String, dynamic>>> bgList(String session) async => [
        {'id': 'b1', 'command': 'flutter run', 'pid': 7, 'running': true},
      ];
}

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

Future<void> _open(WidgetTester t, WidgetBuilder page) async {
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(393, 852) * 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute<void>(builder: page)),
              child: const Text('open')),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Processes opens in the shell and back leaves it', (t) async {
    await _open(t, (_) => ProcessesScreen(client: _Client(), sessionId: 's'));
    expect(find.byType(MkSheetPage), findsOneWidget);
    expect(find.text('Processes'), findsOneWidget);
    expect(find.text('flutter run'), findsOneWidget);
    await _back(t);
    expect(find.text('open'), findsOneWidget);
    // The shared job list keeps a short timer of its own after the page.
    await t.pump(const Duration(seconds: 30));
  }, variant: _phone);

  testWidgets('a code file opens in the shell with its actions in the bar',
      (t) async {
    await _open(
        t,
        (_) => FileViewer(
            client: _Client(), path: '/w/lib/main.dart', name: 'main.dart'));
    expect(find.byType(MkSheetPage), findsOneWidget);
    expect(find.byType(PreviewTopBar), findsNothing);
    final title = t.getRect(find.text('main.dart'));
    final more = t.getRect(find.bySemanticsLabel('More').first);
    expect(more.center.dy, closeTo(title.center.dy, 1));
    // The pill sits as a lone round button does: 36 high, on the back
    // button's centre line, 12 in from the right edge.
    final pill = t.getRect(find.byKey(const ValueKey('mk-cluster-glass')));
    final backFace = t.getRect(find
        .descendant(
            of: find.bySemanticsLabel('Back').first,
            matching: find.byType(MkGlass))
        .first);
    expect(pill.height, backFace.height);
    expect(pill.center.dy, closeTo(backFace.center.dy, 0.5));
    expect(pill.right, 393 - 12);
    // Its language and size sit on the code's edge, at the top of the sheet.
    final meta = t.getRect(find.byKey(const ValueKey('file-meta')));
    expect(meta.left, 0);
    await _back(t);
    expect(find.text('open'), findsOneWidget);
  }, variant: _phone);

  testWidgets('a picture keeps the full-screen viewer', (t) async {
    await _open(
        t,
        (_) => FileViewer(
            client: _Client(), path: '/w/shot.png', name: 'shot.png'));
    expect(find.byType(MkSheetPage), findsNothing);
    expect(find.byType(PreviewTopBar), findsOneWidget);
  }, variant: _phone);

  testWidgets('the editor is in the shell and still asks before dropping edits',
      (t) async {
    await _open(
        t,
        (_) => EditorScreen(
            client: _Client(), path: '/w/lib/main.dart', name: 'main.dart'));
    expect(find.byType(MkSheetPage), findsOneWidget);
    expect(find.text('lib'), findsOneWidget, reason: 'its folder on top');
    final title = t.getRect(find.text('main.dart'));
    final save = t.getRect(find.text('Save'));
    expect(save.center.dy, closeTo(title.center.dy, 1));
    // Undo and More share the same pill as the file viewer's, beside Save.
    final pill = t.getRect(find.byKey(const ValueKey('mk-cluster-glass')));
    expect(pill.height, 36);
    expect(pill.right, lessThan(save.left));
    expect(find.bySemanticsLabel('Undo'), findsWidgets);
    // An edit, then back by the system: it asks first.
    final editor = t.widget<CodeEditor>(find.byType(CodeEditor));
    editor.controller!.text = '$_code// more\n';
    await t.pump();
    await _back(t);
    expect(find.text('Discard changes?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.text('main.dart'), findsOneWidget, reason: 'still editing');
    // And by the arrow.
    await t.tap(find.bySemanticsLabel('Back').first);
    await t.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  }, variant: _phone);
}
