import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/agent_character.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/create_agent_phone.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/wake_fakes.dart';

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
  Future addStream(Stream stream) => _inner.addStream(stream);
  @override
  Future close([int? closeCode, String? closeReason]) => _inner.close();
  @override
  Future get done => _inner.done;
}

ServerConfig _config() => ServerConfig.fromJson({
      'active': 'opus',
      'profiles': [
        {'name': 'opus', 'provider': 'anthropic', 'model': 'a', 'active': true},
        {'name': 'sonnet', 'provider': 'anthropic', 'model': 'b'},
      ],
    });

class _ModelClient extends FakeWakeClient {
  bool reject = false;
  final picked = <String>[];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async => _config();

  @override
  Future<void> setSessionModel(String sessionId, String profile) async {
    picked.add(profile);
    if (reject) throw Exception('nope');
  }
}

class _ConfigClient extends DaemonClient {
  _ConfigClient() : super('http://127.0.0.1:9', 'tok');
  bool fail = true;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async {
    if (fail) throw Exception('offline');
    return _config();
  }
}

Future<void> _settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
}

void _phone(WidgetTester t) {
  resetToastsForTest();
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  addTearDown(t.view.reset);
}

Future<void> _openModels(WidgetTester t) async {
  await t.tap(find.byWidgetPredicate(
      (w) => w is ComposerIconButton && w.tooltip == 'Actions'));
  await _settle(t);
  await t.tap(find.text('Model'));
  await _settle(t);
}

Future<void> _session(WidgetTester t, DaemonClient client) async {
  _phone(t);
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) => _Socket();
  addTearDown(() => DaemonClient.wsConnector = null);
  SharedPreferences.setMockInitialValues({});
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
        client: client, sessionId: 'conv-9', title: 'Session', onMenu: () {}),
  ));
  await _settle(t);
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(seconds: 10));
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  testWidgets('a followed profile can be pinned, and a refusal is not shown '
      'as pinned', (t) async {
    final client = _ModelClient()..reject = true;
    await _session(t, client);
    await _openModels(t);
    expect(find.text('Following the default model'), findsOneWidget);
    await t.tap(find.text('opus').last);
    await _settle(t);
    expect(client.picked, ['opus']);
    expect(find.text('Retry'), findsOneWidget);
    await _openModels(t);
    expect(find.text('Following the default model'), findsOneWidget);
    expect(find.text('Pinned to opus'), findsNothing);
    await _close(t);
  });

  testWidgets('create agent tells a failed load from no profiles, and can go '
      'back to Default', (t) async {
    _phone(t);
    await CharacterRoster.load();
    final client = _ConfigClient();
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(), home: PhoneCreateAgentPage(client: client)));
    await _settle(t);
    expect(find.text("Couldn't load profiles. Tap to retry"), findsOneWidget);
    client.fail = false;
    final row = find.text('Inference profile');
    await t.tap(row);
    await _settle(t);
    await t.tap(row);
    await _settle(t);
    await t.tap(find.text('Sonnet'));
    await _settle(t);
    expect(find.text('Default'), findsNothing);
    await t.tap(row);
    await _settle(t);
    await t.tap(find.text('Default'));
    await _settle(t);
    expect(find.text('Default'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a refused camera pick offers Settings', (t) async {
    _phone(t);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => guardedPick<void>(
                        context,
                        () async => throw PlatformException(
                            code: 'camera_access_denied')),
                    child: const Text('pick'))))));
    await t.tap(find.text('pick'));
    await _settle(t);
    expect(find.text('Settings'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });
}
