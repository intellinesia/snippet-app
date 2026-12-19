import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snippet/voice_rooms/client.dart';

VoiceRoomClient _client(Future<http.Response> Function(http.Request) handle) =>
    VoiceRoomClient(
      baseUrl: 'https://daemon.example/old?other=value#fragment',
      token: 'machine + token',
      httpClient: MockClient(handle),
    );

Map<String, Object?> _room({
  String id = 'room-1',
  String mode = 'direct',
  String provider = 'gemini_live',
  String state = 'open',
  bool? mediaReady = false,
  String? speechMode = 'active',
}) => {
  'id': id,
  'mode': mode,
  'provider': provider,
  'state': state,
  if (mediaReady != null) 'media_ready': mediaReady,
  if (speechMode != null) 'speech_mode': speechMode,
};

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

VoiceRoomCapabilities _flags({
  bool ready = true,
  bool enabled = true,
  String? geminiModel = 'gemini-live-duplex-1',
}) => VoiceRoomCapabilities.fromJson({
  'enabled': enabled,
  'media_ready': ready,
  'modes': ['direct', 'group', 'ambient', 'future_mode'],
  'providers': ['gemini_live', 'gpt_live', 'future_provider'],
  if (geminiModel != null) 'gemini_model': geminiModel,
});

void main() {
  test(
    'negotiates capabilities using the daemon token and no redirects',
    () async {
      final api = _client((request) async {
        expect(request.method, 'GET');
        expect(request.url.host, 'daemon.example');
        expect(request.url.path, '/voice/v1/capabilities');
        expect(request.url.queryParameters, {'token': 'machine + token'});
        expect(request.url.fragment, '');
        expect(request.followRedirects, isFalse);
        return _json({
          'enabled': true,
          'media_ready': false,
          'modes': ['direct', 'group', 'ambient', 'unknown_mode'],
          'providers': ['gemini_live', 'unknown_provider'],
          'gemini_model': 'gemini-live-duplex-1',
        });
      });
      final caps = await api.capabilities();
      expect(caps.enabled, isTrue);
      expect(caps.mediaReady, isFalse);
      expect(caps.modes, VoiceRoomMode.values.toSet());
      expect(caps.providers, {VoiceRoomProvider.geminiLive});
      expect(caps.geminiModel, 'gemini-live-duplex-1');
      expect(
        caps.supportsMedia(VoiceRoomMode.direct, VoiceRoomProvider.gptLive),
        isFalse,
      );
    },
  );

  test('older servers are unavailable rather than enabling media', () async {
    for (final code in [404, 501]) {
      final caps = await _client((_) async => http.Response('', code))
          .capabilities();
      expect(caps.enabled, isFalse);
      expect(caps.mediaReady, isFalse);
    }
  });

  test(
    'create serializes exactly one explicit target for all three modes',
    () async {
      final requests = [
        VoiceRoomRequest.direct(
          provider: VoiceRoomProvider.geminiLive,
          targetAgent: ' Lead ',
        ),
        VoiceRoomRequest.group(
          provider: VoiceRoomProvider.gptLive,
          groupId: 'group:dbfbec89-bdce-4fb5-9529-f7fd58d7ca5b',
          speechMode: VoiceRoomSpeechMode.passive,
        ),
        VoiceRoomRequest.ambient(
          provider: VoiceRoomProvider.gptLive,
          targetAgent: 'Reviewer',
          speechMode: VoiceRoomSpeechMode.active,
        ),
      ];
      final bodies = [
        {'mode': 'direct', 'provider': 'gemini_live', 'target_agent': 'Lead'},
        {
          'mode': 'group',
          'provider': 'gpt_live',
          'group_id': 'group:dbfbec89-bdce-4fb5-9529-f7fd58d7ca5b',
          'speech_mode': 'passive',
        },
        {
          'mode': 'ambient',
          'provider': 'gpt_live',
          'target_agent': 'Reviewer',
          'speech_mode': 'active',
        },
      ];
      var index = 0;
      final api = _client((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/voice/v1/rooms');
        expect(request.headers['content-type'], startsWith('application/json'));
        expect(jsonDecode(request.body), bodies[index]);
        return _json({..._room(), ...bodies[index]}, 201);
      });

      for (final request in requests) {
        final room = await api.open(request);
        expect(room.mode, request.mode);
        expect(room.provider, request.provider);
        expect(room.groupId, request.groupId);
        expect(room.targetAgent, request.targetAgent);
        expect(
          room.speechMode,
          request.speechMode ?? VoiceRoomSpeechMode.active,
        );
        expect(room.canAttemptMedia(_flags()), isFalse);
        index++;
      }
    },
  );

  test('rejects a missing target before issuing a request', () {
    expect(
      () => VoiceRoomRequest.direct(
        provider: VoiceRoomProvider.gptLive,
        targetAgent: '  ',
      ),
      throwsArgumentError,
    );
    expect(
      () => VoiceRoomRequest.group(
        provider: VoiceRoomProvider.gptLive,
        groupId: '',
      ),
      throwsArgumentError,
    );
    expect(
      () => VoiceRoomRequest.ambient(
        provider: VoiceRoomProvider.gptLive,
        targetAgent: '',
      ),
      throwsArgumentError,
    );
  });

  test('get and close keep the opaque room ID in one URL segment', () async {
    const id = 'room / 2?x#y';
    final api = _client((request) async {
      expect(request.url.queryParameters, {'token': 'machine + token'});
      final segments = ['voice', 'v1', 'rooms', id];
      final closing = request.method == 'POST';
      expect(
        request.url.pathSegments,
        closing ? [...segments, 'close'] : segments,
      );
      return _json(_room(id: id, state: closing ? 'closed' : 'open'));
    });
    expect((await api.get(id)).state, VoiceRoomState.open);
    expect((await api.close(id)).state, VoiceRoomState.closed);
    await expectLater(api.get('..'), throwsArgumentError);
  });

  test('media requires both flags, valid protocol, and an open room', () {
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true)).canAttemptMedia(_flags()),
      isTrue,
    );
    expect(
      VoiceRoom.fromJson(_room(state: 'closed', mediaReady: true))
          .canAttemptMedia(_flags()),
      isFalse,
    );
    expect(
      VoiceRoom.fromJson(_room(mediaReady: null)).canAttemptMedia(_flags()),
      isFalse,
    );
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true))
          .canAttemptMedia(_flags(ready: false)),
      isFalse,
    );
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true))
          .canAttemptMedia(_flags(enabled: false)),
      isFalse,
    );
    expect(
      () => VoiceRoom.fromJson(_room(state: 'unknown')),
      throwsFormatException,
    );
  });

  test('playback requires an open, media-ready, explicitly active room', () {
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true)).canPlaySpeech(_flags()),
      isTrue,
    );
    for (final mode in ['passive', null, 'future_mode']) {
      final room = VoiceRoom.fromJson(
        _room(mediaReady: true, speechMode: mode),
      );
      expect(room.canAttemptMedia(_flags()), isTrue);
      expect(room.canPlaySpeech(_flags()), isFalse);
    }
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true, state: 'closed'))
          .canPlaySpeech(_flags()),
      isFalse,
    );
    expect(VoiceRoom.fromJson(_room()).canPlaySpeech(_flags()), isFalse);
    expect(
      VoiceRoom.fromJson(_room(mediaReady: true))
          .canPlaySpeech(_flags(ready: false)),
      isFalse,
    );
  });

  test('Gemini media only attempts the advertised Duplex 1 model', () {
    final room = VoiceRoom.fromJson(_room(mediaReady: true));
    expect(room.canAttemptMedia(_flags(geminiModel: null)), isFalse);
    expect(
      room.canAttemptMedia(_flags(geminiModel: 'gemini-3.8-live')),
      isFalse,
    );
    expect(room.canAttemptMedia(_flags()), isTrue);
  });

  test(
    'auth and transport errors do not expose response contents or token',
    () async {
      final denied = _client(
        (_) async => http.Response('details incl. machine + token', 401),
      );
      await expectLater(
        denied.capabilities(),
        throwsA(
          isA<VoiceRoomHttpError>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.toString(), 'text', isNot(contains('token'))),
        ),
      );
      final failed = _client(
        (request) async => throw http.ClientException('offline', request.url),
      );
      await expectLater(
        failed.capabilities(),
        throwsA(
          isA<VoiceRoomTransportError>().having(
            (e) => e.toString(),
            'text',
            isNot(contains('token')),
          ),
        ),
      );
    },
  );
}
