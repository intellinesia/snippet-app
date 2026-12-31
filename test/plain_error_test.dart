import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snippet/api.dart';
import 'package:snippet/error_text.dart';
import 'package:snippet/models.dart';
import 'package:snippet/plain_error.dart';
import 'package:snippet/scrubbed_client.dart';
import 'package:snippet/screens/create_agent_form.dart';
import 'package:snippet/screens/voice_screen.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/widgets.dart';

class _Mystery {
  @override
  String toString() => 'mystery backend payload token=abc123';
}

class _Refusing extends DaemonClient {
  _Refusing() : super('http://127.0.0.1:9', 'tok');
  @override
  Future<String?> buildCoordinationAgent(String prompt,
          {String? nickname, String? character}) async =>
      throw _Mystery();
}

class _Unreadable extends DaemonClient {
  _Unreadable(this.thrown) : super('http://127.0.0.1:9', 'tok');
  final Object thrown;
  @override
  Future<ServerConfig> getConfig({bool force = false}) async => throw thrown;
}

void main() {
  test('an error says what failed and what to do', () {
    for (final (raw, plain) in [
      (
        'Failed to list tasks (HTTP 500): {"trace":1}',
        "Couldn't load tasks. Try again."
      ),
      (
        'Failed to rename (HTTP 409): that name is taken',
        "Couldn't rename. That name is taken."
      ),
      ('Failed to rename (HTTP 404): {}', "Couldn't rename. Try again."),
      (
        'ClientException with SocketException: refused, uri=http://h/x?token=abc',
        "Couldn't reach this machine. Check the connection and try again."
      ),
      (
        'Could not save pin: TimeoutException after 0:00:20',
        "Couldn't save pin. Check the connection and try again."
      ),
      ('Exception: model not found', 'Model not found.'),
      (
        'HttpException: Connection closed, uri = http://h/x?token=abc',
        "Couldn't reach this machine. Check the connection and try again."
      ),
      ('HttpException: HTTP 404', 'Something went wrong. Try again.'),
      (
        'Could not play preview: PlatformException(x, y, null, null)',
        "Couldn't play preview. Try again."
      ),
      ('Changed since you looked.', 'Changed since you looked.'),
    ]) {
      expect(plainErrorText(raw), plain);
    }
  });

  test('only words written for people are shown as they were thrown', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const unknown = 'Something went wrong. Try again.';
    for (final (thrown, shown) in <(Object, String)>[
      (_Mystery(), unknown),
      (StateError('No element'), unknown),
      ('{"error":"nope"}', unknown),
      ('That is not a valid link.', 'That is not a valid link.'),
      (SaidError('Remove an attachment.'), 'Remove an attachment.'),
      (const DownloadCancelled(), 'Download cancelled.'),
      (Exception('model not found'), 'Model not found.'),
    ]) {
      expect(plainErrorText(thrownText(thrown)), shown);
    }
    expect(plainErrorText("Couldn't save: ${thrownText(_Mystery())}"),
        "Couldn't save. Try again.");
    expect(plainErrorText("Couldn't save: ${thrownText(Exception('no room'))}"),
        "Couldn't save. No room.");
  });

  const leaks = [
    'HttpException: Connection closed, uri = http://h/x?token=abc123',
    'ClientException: refused, uri=http://h/x?token=abc123&a=1',
    'WebSocketException: http://h/x?a=1&token=abc123# was not upgraded',
    'Something new: https://sam:abc123@h/x',
    'Something new: Authorization: Bearer abc123',
    'Something new: {"token": "abc123"}',
    'Something new: x%3Ftoken%3Dabc123%26a',
  ];

  test('no error text carries a credential, whatever its kind', () {
    for (final raw in leaks) {
      expect(redactToken(raw), isNot(contains('abc123')));
      expect(plainErrorText(raw), isNot(contains('abc123')));
    }
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('nothing on screen carries a credential on ${platform.name}',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      for (final raw in leaks) {
        late BuildContext page;
        await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Builder(builder: (context) {
              page = context;
              return SingleChildScrollView(
                child: Column(children: [
                  SettingsFailed("Couldn't load", error: raw, onRetry: () {}),
                  EmptyState(title: "Couldn't load", body: raw),
                  ErrorText(raw),
                ]),
              );
            }),
          ),
        ));
        toast(page, raw, danger: true);
        await t.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('abc123', findRichText: true), findsNothing,
            reason: raw);
        await t.pump(const Duration(seconds: 9));
        resetToastsForTest();
      }
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a phone says what failed, not what was thrown', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const raw = 'Failed to rename (HTTP 500): {"trace":1}';
    late BuildContext page;
    await t.pumpWidget(MaterialApp(
      home: Material(
        child: Builder(builder: (context) {
          page = context;
          return const ErrorText(raw);
        }),
      ),
    ));
    toast(page, "Couldn't delete a session: ${thrownText(_Mystery())}");
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text("Couldn't rename. Try again."), findsOneWidget);
    expect(find.text("Couldn't delete a session. Try again."), findsOneWidget);
    expect(find.textContaining('mystery'), findsNothing);
    await t.pump(const Duration(seconds: 9));
    resetToastsForTest();
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a form error can be copied, without the token', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await t.pumpWidget(const MaterialApp(
        home: Material(
            child: ErrorText(
                'HttpException: closed, uri = http://h/x?token=abc123'))));
    expect(
        find.text(
            "Couldn't reach this machine. Check the connection and try again."),
        findsOneWidget);
    await t.tap(find.text('Copy details'));
    expect(copied, contains('http://h/x'));
    expect(copied, isNot(contains('abc123')));

    await t.pumpWidget(const MaterialApp(
        home: Material(child: ErrorText('Give the agent a name.'))));
    expect(find.text('Copy details'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the new agent form has words for an error it does not know',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    t.view.physicalSize = const Size(1000, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: CreateAgentForm(
                client: _Refusing(),
                initialPrompt: 'A writer that keeps the guides current.'))));
    await t.tap(find.text('Build agent'));
    await t.pump();
    expect(find.text('Something went wrong. Try again.'), findsOneWidget);
    expect(find.text('Copy details'), findsOneWidget);
    expect(find.textContaining('mystery'), findsNothing);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('settings never show data or a page as the reason', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    for (final thrown in <Object>[
      '{"mystery": "payload"}',
      'mystery\n  at line 3',
      'mystery ' * 40,
      _Mystery(),
    ]) {
      await t.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: Column(children: [
            SettingsFailed("Couldn't load", error: thrown, onRetry: () {}),
            VoiceScreen(client: _Unreadable(thrown), embedded: true),
          ]),
        ),
      ));
      await t.pump();
      expect(find.text('Try again.'), findsNWidgets(2), reason: '$thrown');
      expect(find.text('Copy details'), findsNWidgets(2));
      expect(find.textContaining('mystery'), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  test('a network error loses the token where it is caught', () async {
    final uri = Uri.parse('http://h/x?token=abc123');
    for (final thrown in [
      http.ClientException('refused $uri', uri),
      HttpException('closed', uri: uri),
      SocketException('refused $uri'),
    ]) {
      final sending = ScrubbedClient(MockClient((_) => throw thrown)).get(uri);
      await expectLater(
          sending, throwsA(predicate((e) => !'$e'.contains('abc123'))));
      final broken = ScrubbedClient(MockClient.streaming((_, __) async =>
          http.StreamedResponse(Stream.error(thrown), 200)));
      await expectLater(broken.get(uri),
          throwsA(predicate((e) => !'$e'.contains('abc123'))));
    }
  });
}
