import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agents_sidebar_panel.dart';
import 'package:snippet/screens/desktop_shell.dart';
import 'package:snippet/screens/sidebar_mode.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Desktop audit r2 M4: at 700 px the tab body sat on the chrome tone
  // (surface2), the same fill as the light sent bubble.
  for (final light in [true, false]) {
    testWidgets('M4 narrow tab body sits on the reading panel (light: $light)',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(700, 900);
        addTearDown(tester.view.reset);

        final client = DaemonClient('https://daemon.invalid', 'test');
        Color? bubble;
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: AppColors.windowChrome,
            body: MainPaneView(
              client: client,
              tabs: [
                ShellTab.session(
                  client: client,
                  instanceUrl: 'https://daemon.invalid',
                  sessionId: 's1',
                  title: 'Session',
                ),
              ],
              activeIndex: 0,
              pageController: PageController(),
              onPageChanged: (_) {},
              tabBodyBuilder: (_, __, ___) => Align(
                alignment: Alignment.topRight,
                child: ChatBubble(
                  mine: true,
                  child: Builder(builder: (c) {
                    bubble = ChatBubbleFill.of(c);
                    return const Text('Draft notes for build 412.',
                        key: Key('sent'));
                  }),
                ),
              ),
              welcomeView: const SizedBox(),
              recentPlaceholder: const SizedBox(),
            ),
          ),
        ));
        await tester.pump();

        final behind = tester
            .widgetList<ColoredBox>(find.ancestor(
                of: find.byKey(const Key('sent')),
                matching: find.byType(ColoredBox)))
            .map((b) => b.color)
            .firstWhere((c) => c.a == 1);
        expect(behind, AppColors.panelFill);
        expect(bubble, isNotNull);
        // The wide layout's separation (light: E6E6E1 on FAFAF8, 1.20:1).
        expect(_contrast(bubble!, behind), greaterThan(1.15));
        if (light) expect(behind, isNot(AppColors.windowChrome));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // Desktop audit r2 M5: the overlay sidebar must close on every navigation
  // out of it, and on Escape.
  testWidgets('M5 narrow overlay sidebar closes on navigate and on Escape',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    DaemonClient.wsConnector =
        (uri, {connectTimeout, pingInterval}) => _Socket();
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"Local","url":"http://127.0.0.1:9090","token":"tok"}]',
    });
    sidebarAgentsFirst.value = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: buildAppTheme(), home: const DesktopShell()));
    await _pump(tester);

    final drawerHost = find.byWidgetPredicate(
        (w) => w is Scaffold && w.drawer != null,
        skipOffstage: false);
    ScaffoldState host() => tester.state<ScaffoldState>(drawerHost);
    Future<void> open() async {
      host().openDrawer();
      await _pump(tester);
      expect(host().isDrawerOpen, isTrue);
    }

    // Escape.
    await open();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pump(tester);
    expect(host().isDrawerOpen, isFalse);

    // An agent row opens the agent's tab and reveals it.
    await open();
    tester
            .widget<AgentsSidebarPanel>(
                find.byWidgetPredicate((w) => w is AgentsSidebarPanel))
            .onOpenAgent!(
        CoordinationAgent.fromJson(
            {'id': 'scout', 'display_name': 'Scout', 'handle': 'scout'}));
    await _pump(tester);
    expect(host().isDrawerOpen, isFalse);

    // Each footer place: Home, Tasks, Artifacts, Sessions.
    for (final tip in ['Home', 'Tasks', 'Artifacts', 'Sessions']) {
      await open();
      await tester.tap(find.byTooltip(tip).last);
      await _pump(tester);
      expect(host().isDrawerOpen, isFalse, reason: tip);
    }

    // Settings opens as a modal without leaving the drawer behind it.
    await open();
    await tester.tap(find
        .byWidgetPredicate(
            (w) => w is Tooltip && (w.message ?? '').startsWith('Settings'))
        .last);
    await _pump(tester);
    expect(host().isDrawerOpen, isFalse);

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
  _Sink(this._inner);
  final StreamSink<dynamic> _inner;
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) => _inner.close();
  @override
  Future get done => _inner.done;
}
