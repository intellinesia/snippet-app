import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_frame.dart';
import 'package:snippet/desk/desk_layout.dart';
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountShell(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => _Socket();
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"Local","url":"http://127.0.0.1:9090","token":"tok"}]',
      ...prefs,
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: const DesktopShell()));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> unmountShell(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    tester.view.reset();
    DaemonClient.wsConnector = null;
    debugDefaultTargetPlatformOverride = null;
  }

  double listWidth(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('desk-list-column'))).width;

  Future<double?> saved(WidgetTester tester) async {
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    return prefs!.getDouble(kDeskListWidthPref);
  }

  test('the list keeps its width when wide and shrinks for the reader', () {
    expect(deskListWidth(1440, null), 412);
    expect(deskListWidth(1240, 480), 480);
    expect(deskListWidth(1240, 900), kDeskListMaxWidth);
    expect(deskListWidth(kDeskNarrow, null), kDeskListMinWidth);
    var last = 0.0;
    for (var w = kDeskNarrow; w <= 1440; w += 4) {
      final list = deskListWidth(w, null);
      expect(list, greaterThanOrEqualTo(last), reason: '$w');
      expect(w - kDeskRailWidth - list - kDeskReaderGap - kDeskReaderInset,
          greaterThanOrEqualTo(kDeskReaderMinWidth),
          reason: '$w');
      last = list;
    }
  });

  testWidgets('a docked list always leaves the reader its width',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (scale, narrowest) in [(1.0, 924.0), (2.0, 968.0)]) {
      for (var w = 880.0; w <= 1440; w += 4) {
        tester.view.physicalSize = Size(w, 700);
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: DeskFrame(
              nav: (_, shape) => Text(shape.docked ? 'docked' : 'hidden'),
              reader: const SizedBox.expand(),
              onCloseList: () {},
            ),
          ),
        ));
        final docked = w >= narrowest;
        expect(find.text(docked ? 'docked' : 'hidden'), findsOneWidget,
            reason: '$w at $scale');
        expect(tester.getSize(find.byKey(const ValueKey('shell-panes'))).width,
            greaterThanOrEqualTo(kDeskReaderMinWidth),
            reason: '$w at $scale');
      }
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('a dragged width comes back the same in that window', () {
    for (final w in [1100.0, 1300.0]) {
      expect(deskListWidth(w, deskListChoice(w, 330)), 330);
    }
  });

  testWidgets('reads the saved list width at startup and clamps it',
      (tester) async {
    for (final (stored, shown) in [
      (350.0, 350.0),
      (700.0, kDeskListMaxWidth),
      (120.0, kDeskListMinWidth),
    ]) {
      await mountShell(tester, prefs: {kDeskListWidthPref: stored});
      expect(listWidth(tester), shown);
      await unmountShell(tester);
    }
  });

  testWidgets('a width saved before the strip changed gains 12, once',
      (tester) async {
    await mountShell(tester, prefs: {kDeskListWidthOldPref: 350.0});
    expect(listWidth(tester), 362);
    expect(await saved(tester), 362);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.containsKey(kDeskListWidthOldPref), isFalse);
    await unmountShell(tester);
  });

  testWidgets(
      'the handle drags the list within its limits, saves, and resets on double-click',
      (tester) async {
    await mountShell(tester);
    final handle = find.byKey(const ValueKey('sidebar-resize-handle'));

    await tester.drag(handle, const Offset(200, 0));
    await tester.pump();
    expect(listWidth(tester), kDeskListMaxWidth);
    expect(await saved(tester), kDeskListMaxWidth);

    await tester.drag(handle, const Offset(-300, 0));
    await tester.pump();
    expect(listWidth(tester), kDeskListMinWidth);
    expect(await saved(tester), kDeskListMinWidth);

    final centre = tester.getCenter(handle);
    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(centre);
    await tester.pump(const Duration(milliseconds: 300));
    expect(listWidth(tester), kDeskListWidth);
    expect(await saved(tester), isNull);

    await unmountShell(tester);
  });
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  final _controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => _controller.stream;
  @override
  late final WebSocketSink sink = _Sink(_controller.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  final StreamSink _sink;
  _Sink(this._sink);
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();
  @override
  Future get done => _sink.done;
}
