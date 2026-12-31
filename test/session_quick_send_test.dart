import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  test('sends one frame to the resolved machine and session', () async {
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"Local","url":"http://127.0.0.1:9090","token":"tok"},{"name":"Other","url":"http://127.0.0.1:9091","token":"other"}]',
    });
    final ch = _Channel();
    Uri? seen;
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      seen = uri;
      Timer(const Duration(milliseconds: 20), () => ch.incoming.add('{"wire":"snapshot"}'));
      return ch;
    };
    addTearDown(() => DaemonClient.wsConnector = null);

    final ok = await quickSendForPayload(
      {'url': 'http://127.0.0.1:9091', 'session': 's-1'},
      const QuickAnswer('Run it'),
    );

    expect(ok, isTrue);
    expect(seen!.port, 9091);
    expect(seen!.queryParameters['session'], 's-1');
    final frame = jsonDecode(ch.sent.single as String) as Map;
    expect(frame['kind'], 'answer');
    expect(frame['value'], 'Run it');
    expect(frame['nonce'], isNotEmpty);
    expect(ch.closed, isTrue);
  });

  test('a refusal after the ping answer is heard, with its reason', () async {
    SharedPreferences.setMockInitialValues({});
    final ch = _Channel();
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      Timer(const Duration(milliseconds: 20), () {
        final nonce = (jsonDecode(ch.sent.single as String) as Map)['nonce'];
        for (final frame in [
          {'wire': 'snapshot'},
          {'wire': 'refused', 'nonce': 'another', 'error': 'not this'},
          {'wire': 'hb'},
        ]) {
          ch.incoming.add(jsonEncode(frame));
        }
        Timer(
            const Duration(milliseconds: 50),
            () => ch.incoming.add(jsonEncode({
                  'wire': 'refused',
                  'input': 'user_message',
                  'nonce': nonce,
                  'error': 'the workspace is gone',
                })));
      });
      return ch;
    };
    addTearDown(() => DaemonClient.wsConnector = null);
    final heard = <String>[];
    expect(
        await quickSend(
          client: DaemonClient('http://127.0.0.1:9090', 'tok'),
          session: 's-1',
          action: const QuickReply('Hello'),
          onRefused: heard.add,
        ),
        isFalse);
    expect(heard, ['The workspace is gone.']);
    expect(ch.closed, isTrue);
  });

  test('unknown machine sends nothing', () async {
    SharedPreferences.setMockInitialValues({
      'instances':
          '[{"name":"A","url":"http://a","token":"t"},{"name":"B","url":"http://b","token":"t"}]',
    });
    final ok = await quickSendForPayload(
        {'url': 'http://c', 'session': 's'}, const QuickApprove());
    expect(ok, isFalse);
  });

  test('includes optional via field when set on QuickAction', () async {
    SharedPreferences.setMockInitialValues({});
    final ch = _Channel();
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      Timer(const Duration(milliseconds: 10),
          () => ch.incoming.add('{"wire":"snapshot"}'));
      return ch;
    };
    addTearDown(() => DaemonClient.wsConnector = null);

    final ok = await quickSend(
      client: DaemonClient('http://127.0.0.1:9090', 'tok'),
      session: 's-1',
      action: const QuickApprove(via: 'desk'),
    );
    expect(ok, isTrue);
    final frame = jsonDecode(ch.sent.single as String) as Map;
    expect(frame['kind'], 'approve');
    expect(frame['via'], 'desk');
  });

  test('a decision only reaches the request it was made for', () async {
    HttpOverrides.global = null;
    Object? now;
    final service = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => service.close(force: true));
    service.listen((request) {
      request.response
        ..write(jsonEncode([
          {'id': 's', if (now != null) 'attention': now}
        ]))
        ..close();
    });
    final url = 'http://127.0.0.1:${service.port}';
    SharedPreferences.setMockInitialValues({
      'instances': '[{"name":"A","url":"$url","token":"t"}]',
    });
    addTearDown(() => DaemonClient.wsConnector = null);
    Future<(bool, _Channel)> send(QuickAction action) async {
      final ch = _Channel();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      final ok = await quickSendForPayload({
        'url': url,
        'session': 's',
        'attention': {'type': 'approval', 'id': '4:old'},
      }, action);
      return (ok, ch);
    }

    for (final (attention, sent) in [
      ({'type': 'approval', 'id': '4:old'}, true),
      ({'type': 'approval'}, true),
      ({'type': 'approval', 'id': '9:new'}, false),
      ({'type': 'question', 'id': '9:new'}, false),
      (null, false),
    ]) {
      now = attention;
      for (final action in const [QuickApprove(), QuickDeny()]) {
        final (ok, ch) = await send(action);
        expect(ok, sent, reason: '$attention');
        expect(ch.sent, hasLength(sent ? 1 : 0), reason: '$attention');
        if (sent) {
          expect(jsonDecode(ch.sent.single as String)['request_id'], '4:old');
        }
      }
    }
    // A reply belongs to the session, not to the request.
    final (ok, ch) = await send(const QuickReply('hi'));
    expect(ok, isTrue);
    expect(jsonDecode(ch.sent.single as String), isNot(contains('request_id')));
  });
}

class _Channel extends StreamChannelMixin implements WebSocketChannel {
  final incoming = StreamController<dynamic>.broadcast();
  final sent = <dynamic>[];
  bool closed = false;
  @override
  Stream get stream => incoming.stream;
  @override
  late final WebSocketSink sink = _Sink(this);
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
  _Sink(this.ch);
  final _Channel ch;
  @override
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') ch.sent.add(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async => ch.closed = true;
  @override
  Future get done => Future.value();
}
