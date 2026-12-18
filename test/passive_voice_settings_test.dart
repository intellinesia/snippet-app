import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snippet/api.dart';
import 'package:snippet/app_dialog.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/voice_rooms/passive_capture.dart';
import 'package:snippet/voice_rooms/passive_settings.dart';
import 'package:snippet/widgets.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.example', 'test-token');

  int created = 0;
  int closed = 0;

  @override
  late final VoiceRoomClient voiceRooms = VoiceRoomClient(
    baseUrl: baseUrl,
    token: token,
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (path == '/voice/v1/capabilities') {
        return http.Response(
          jsonEncode({
            'enabled': true,
            'media_ready': false,
            'passive_input_ready': true,
            'passive_proposals_ready': true,
            'gemini_model': 'gemini-live-duplex-1',
            'modes': ['ambient'],
            'providers': ['gemini_live'],
          }),
          200,
        );
      }
      final ending = path == '/voice/v1/rooms/test-room/close';
      if (ending) {
        closed++;
      } else {
        expect(path, '/voice/v1/rooms');
        created++;
      }
      return http.Response(
        jsonEncode({
          'id': 'test-room',
          'mode': 'ambient',
          'provider': 'gemini_live',
          'state': ending ? 'closed' : 'open',
          'speech_mode': 'passive',
          'target_agent': 'lead',
          'media_ready': false,
        }),
        200,
      );
    }),
  );
}

class _AudioSocket implements PassiveAudioSocket {
  _AudioSocket() {
    _events = StreamController<Object?>(
      onListen: () => _events.add('{"type":"ready"}'),
    );
  }

  late final StreamController<Object?> _events;
  int closes = 0;

  @override
  Stream<Object?> get events => _events.stream;

  @override
  Future<void> send(Uint8List frame) async {}

  @override
  Future<void> close() async {
    closes++;
    unawaited(_events.close());
  }
}

class _Mic implements PassiveMicrophone {
  final _audio = StreamController<Uint8List>.broadcast();
  int starts = 0;
  int closes = 0;

  @override
  Future<void> interruptStart() async {}

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<Stream<Uint8List>> start() async {
    starts++;
    return _audio.stream;
  }

  @override
  Future<void> close() async {
    closes++;
    await _audio.close();
  }
}

void main() {
  testWidgets(
    'mic permission needs fresh consent and covering the route stops capture',
    (tester) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final daemon = _Daemon();
        final mic = _Mic();
        final socket = _AudioSocket();
        final nav = GlobalKey<NavigatorState>();
        var permissionGranted = false;
        var permissionRequests = 0;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: buildAppTheme(),
            home: Scaffold(
              body: PassiveVoiceSettings(
                client: daemon,
                permission: (request) async {
                  if (request) {
                    permissionRequests++;
                    tester.binding.handleAppLifecycleStateChanged(
                      AppLifecycleState.inactive,
                    );
                    tester.binding.handleAppLifecycleStateChanged(
                      AppLifecycleState.resumed,
                    );
                    permissionGranted = true;
                  }
                  return permissionGranted;
                },
                captureFactory: (client) => PassiveCaptureController(
                  rooms: client.voiceRooms,
                  connect: (_) async => socket,
                  microphone: () => mic,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(daemon.created, 0);
        expect(mic.starts, 0);

        final startButtons = find.widgetWithText(Btn, 'Start listening');
        await tester.tap(startButtons);
        await tester.pumpAndSettle();
        expect(
          find.text('Start passive microphone streaming?'),
          findsOneWidget,
        );
        expect(daemon.created, 0);
        expect(mic.starts, 0);

        await tester.tap(
          find.widgetWithText(AppDialogButton, 'Start listening'),
        );
        await tester.pumpAndSettle();
        expect(permissionRequests, 1);
        expect(daemon.created, 0);
        expect(mic.starts, 0);

        await tester.tap(startButtons);
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(AppDialogButton, 'Start listening'),
        );
        await tester.pumpAndSettle();
        expect(permissionRequests, 1);
        expect(daemon.created, 1);
        expect(mic.starts, 1);
        expect(find.textContaining('Mic on.'), findsOneWidget);
        expect(find.widgetWithText(Btn, 'Stop listening'), findsOneWidget);

        expect(find.text('No suggestions yet'), findsOneWidget);
        expect(find.textContaining('Gemini connected'), findsNothing);
        const note = 'Bring the sketch to the Friday review.';
        socket._events.add('{"type":"provider_ready"}');
        socket._events.add(jsonEncode({'type': 'proposal', 'note': note}));
        socket._events.add(
          '{"type":"transcript","text":"unredacted room speech"}',
        );
        await tester.pumpAndSettle();
        expect(find.text(note), findsOneWidget);
        expect(find.textContaining('Gemini connected'), findsOneWidget);
        expect(find.text('No suggestions yet'), findsNothing);
        expect(find.text('unredacted room speech'), findsNothing);

        final settings = find.byType(PassiveVoiceSettings, skipOffstage: false);
        final before = tester.element(settings);
        unawaited(
          nav.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Another page')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Another page'), findsOneWidget);
        expect(tester.element(settings), same(before));
        expect(mic.closes, 1);
        expect(socket.closes, 1);
        expect(daemon.closed, 1);

        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(startButtons, findsOneWidget);
        expect(find.text(note), findsNothing);
        expect(find.text('Note preview'), findsNothing);
        expect(mic.starts, 1);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    },
  );
}
