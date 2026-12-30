import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_view_mode.dart';
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('toggling the sidebar keeps the open panes mounted',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => _Socket();
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"Local","url":"http://127.0.0.1:9090","token":"tok"}]',
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: const DesktopShell()));
    await _pump(tester);

    Future<void> toggle() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    final list = find.byKey(const ValueKey('desk-list-column')).hitTestable();
    final rail = find.byKey(const ValueKey('desk-rail-column')).hitTestable();
    final before = tester.state(find.byType(ShellSplitView));
    expect(list, findsOneWidget);

    await toggle();
    await _pump(tester);
    expect(list, findsNothing);
    expect(rail, findsOneWidget);
    expect(tester.state(find.byType(ShellSplitView)), same(before));

    await toggle();
    await _pump(tester);
    expect(list, findsOneWidget);
    expect(tester.state(find.byType(ShellSplitView)), same(before));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    DaemonClient.wsConnector = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'the rail holds the tools and opens agents beside the list',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => _Socket();
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"Local","url":"http://127.0.0.1:9090","token":"tok"}]',
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: const DesktopShell()));
    await _pump(tester);

    Rect box(String key) => tester.getRect(find.byKey(ValueKey(key)));
    // The section's name and New on top, then search under them.
    expect(box('desk-search'), const Rect.fromLTWH(68, 56, 386, 36));
    expect(box('desk-new').right, 454);
    expect(box('desk-list-title').bottom, lessThan(box('desk-search').top));
    final before = tester.state(find.byType(ShellSplitView));
    for (final tool in [
      'tasks', 'prs', 'artifacts', 'wakes', 'terminal', 'settings', //
    ]) {
      expect(find.byKey(ValueKey('desk-tool-$tool')).hitTestable(),
          findsOneWidget, reason: tool);
    }
    expect(tester.state(find.byType(ShellSplitView)), same(before));

    // A row opens the agent beside the chat, not the phone route.
    tester.widget<Sidebar>(find.byType(Sidebar)).onOpenAgent!(
        CoordinationAgent.fromJson(
            {'id': 'scout', 'display_name': 'Scout', 'handle': 'scout'}));
    await _pump(tester);
    expect(openAgentTab.value, 'scout');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    DaemonClient.wsConnector = null;
    debugDefaultTargetPlatformOverride = null;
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
