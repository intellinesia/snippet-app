import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/wake_fakes.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

class _ProfileClient extends FakeWakeClient {
  final picked = <(String, String)>[];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'active': 'opus',
        'profiles': [
          {'name': 'opus', 'provider': 'anthropic', 'model': 'a', 'active': true},
          {'name': 'sonnet', 'provider': 'anthropic', 'model': 'b'},
        ],
      });

  @override
  Future<void> setSessionModel(String sessionId, String profile) async =>
      picked.add((sessionId, profile));
}

Future<void> _open(WidgetTester tester, String sessionId,
    {DaemonClient? client, Size? desktop, double scale = 1}) async {
  debugDefaultTargetPlatformOverride =
      desktop == null ? TargetPlatform.android : TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) => _Socket();
  addTearDown(() => DaemonClient.wsConnector = null);
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = desktop ?? const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: SessionScreen(
      client: client ?? FakeWakeClient(),
      sessionId: sessionId,
      title: 'Session',
      onMenu: () {},
    ),
  ));
  await _pump(tester);
}

Iterable<ComposerChip> _modelChips(WidgetTester tester) => tester
    .widgetList<ComposerChip>(find.byType(ComposerChip))
    .where((c) => c.icon == 'cpu' || c.icon.startsWith('provider:'));

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  testWidgets('a work session carries the model picker in its tray',
      (tester) async {
    await _open(tester, 'conv-42');
    // Phones keep the pill clean; the model sits in the + tray.
    expect(_modelChips(tester), isEmpty);
    await tester.tap(find.byWidgetPredicate(
        (w) => w is ComposerIconButton && w.tooltip == 'Actions'));
    await _pump(tester);
    expect(find.text('Model'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the desktop composer shows the profile and switches it',
      (tester) async {
    final client = _ProfileClient();
    await _open(tester, 'conv-42',
        client: client, desktop: const Size(1100, 760));
    final chip = find.byType(DeskModelChip);
    expect(find.descendant(of: chip, matching: find.text('opus')),
        findsOneWidget);
    await tester.tap(chip);
    await _pump(tester);
    expect(find.text('Inference profile'), findsOneWidget);
    await tester.tap(find.text('sonnet'));
    await _pump(tester);
    expect(client.picked, [('conv-42', 'sonnet')]);
    await _close(tester);
  });

  testWidgets('the desktop profile chip fits a narrow box at 200% text',
      (tester) async {
    await _open(tester, 'conv-42',
        client: _ProfileClient(), desktop: const Size(420, 760), scale: 2);
    final chip = find.byType(DeskModelChip);
    expect(tester.widget<DeskModelChip>(chip).compact, isTrue);
    expect(tester.takeException(), isNull);
    await tester.tap(chip);
    await _pump(tester);
    expect(find.text('Inference profile'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a desktop desk session composer hides the profile chip',
      (tester) async {
    await _open(tester, 'inbox-snippet',
        client: _ProfileClient(), desktop: const Size(1100, 760));
    expect(find.byType(DeskModelChip), findsNothing);
    await _close(tester);
  });

  testWidgets('a desk session composer hides the model picker', (tester) async {
    await _open(tester, 'inbox-snippet');
    expect(_modelChips(tester), isEmpty);
    await _close(tester);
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
