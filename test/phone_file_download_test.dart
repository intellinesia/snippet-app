// A file the phone can't preview: Download comes first, shows how far it
// has got and how it ended; Open in… says when no app can take the file;
// a sent file opens straight in the viewer from its tile.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_filex/open_filex.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/item_reader.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/file_preview_parts.dart';
import 'package:snippet/screens/file_viewer.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show Btn, BtnVariant;

const _size = 52 * 1024 * 1024;

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 't');
  final read = <String>[];
  @override
  Future<FileContent> readFile(String path) async {
    read.add(path);
    return FileContent.fromJson(
        {'path': path, 'content': '', 'size': _size, 'binary': true});
  }

  @override
  Future<MessageItemContent> readMessageItem(String ownerId, String itemId,
          {bool bytes = true}) async =>
      MessageItemContent(const [], 'application/vnd.android.package-archive',
          path: '/srv/uploads/$itemId');

  @override
  Future<File> downloadToFile(String path, File output,
      {void Function(int received, int? total)? onProgress,
      bool Function()? isCancelled}) async {
    onProgress?.call(1, 2);
    await output.writeAsBytes([1, 2]);
    onProgress?.call(2, 2);
    return output;
  }
}

final _phone = TargetPlatformVariant.only(TargetPlatform.android);

Future<void> _show(WidgetTester t, Widget home) async {
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(393, 852) * 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: buildAppTheme(), home: home));
  await t.pump();
  await t.pump();
}

Widget _viewer(_Client c, [String name = 'app-release.apk']) =>
    FileViewer(client: c, path: '/w/$name', name: name);

void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('file-download');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tmp.path);
  });
  tearDown(() {
    viewerDownload = downloadRemoteFileWithCancel;
    openFileIn = OpenFilex.open;
  });

  testWidgets('Download is the first, filled action on a file with no preview',
      (t) async {
    await _show(t, _viewer(_Client()));
    expect(find.text('APK · 52.0 MB'), findsOneWidget);
    expect(find.text('To install it, download it and open it from Files.'),
        findsOneWidget);
    final labels = [
      for (final b in t.widgetList<Btn>(find.byType(Btn))) b.label,
    ];
    expect(labels, ['Download', 'Open in…', 'Share']);
    expect(t.widget<Btn>(find.byType(Btn).first).variant, BtnVariant.primary);
    // All three on the phone's width, none cut off.
    for (final b in find.byType(Btn).evaluate()) {
      final r = t.getRect(find.byWidget(b.widget));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(393));
    }
  }, variant: _phone);

  testWidgets('a download shows how far it has got, can be stopped and says '
      'how it ended', (t) async {
    final steps = StreamController<double?>();
    final done = Completer<String?>();
    bool Function()? stopped;
    viewerDownload = (context, client,
        {required path, required name, onProgress, isCancelled}) {
      stopped = isCancelled;
      steps.stream.listen(onProgress);
      return done.future;
    };
    await _show(t, _viewer(_Client()));
    final title = t.getRect(find.text('APK · 52.0 MB'));
    await t.tap(find.text('Download'));
    await t.pump();
    expect(find.text('Downloading…'), findsOneWidget);
    // Nothing on the card moves when the download starts.
    expect(t.getRect(find.text('APK · 52.0 MB')), title);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    steps.add(.42);
    await t.pump();
    expect(find.text('Downloading · 42%'), findsOneWidget);
    expect(find.text('Download'), findsNothing);
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(stopped!(), isTrue);
    done.complete('Saved app-release.apk');
    await t.pump();
    expect(find.text('Saved app-release.apk'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    await steps.close();
  }, variant: _phone);

  testWidgets('a stopped download goes back to the card as it was',
      (t) async {
    viewerDownload = (context, client,
            {required path, required name, onProgress, isCancelled}) async =>
        'Download cancelled.';
    await _show(t, _viewer(_Client()));
    await t.tap(find.text('Download'));
    await t.pump();
    expect(find.text('To install it, download it and open it from Files.'),
        findsOneWidget);
  }, variant: _phone);

  testWidgets('Open in… says when no app on the phone takes the file',
      (t) async {
    final opened = <String>[];
    openFileIn = (path) async {
      opened.add(path);
      return OpenResult(type: ResultType.noAppToOpen, message: 'none');
    };
    await _show(t, _viewer(_Client(), 'Android APK without session icon'));
    await t.tap(find.text('Open in…'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(opened, hasLength(1));
    expect(
        find.text(
            'No app on this phone opens this file. Download it to keep it.'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  }, variant: _phone);

  test('every way opening can fail has words', () {
    for (final r in ResultType.values) {
      expect(openInProblem(r) == null, r == ResultType.done);
    }
  });

  testWidgets('a sent file opens straight in the viewer from its tile',
      (t) async {
    final c = _Client();
    final items = MessageItems(client: c, ownerId: 'm1', meta: [
      {
        'id': 'apk',
        'ref': 'upload:a1',
        'title': 'Android APK without session icon',
        'size': _size,
        'attach': true
      },
    ]);
    await _show(t,
        Scaffold(body: MessageItemTiles(items: items, filesShown: false)));
    await t.tap(find.text('Android APK without session icon'));
    await t.pumpAndSettle();
    // One tap: the viewer, with Download on it, and no sheet before it.
    expect(find.byType(FileViewer), findsOneWidget);
    expect(c.read, ['/srv/uploads/apk']);
    expect(find.text('Download'), findsOneWidget);
  }, variant: _phone);
}
