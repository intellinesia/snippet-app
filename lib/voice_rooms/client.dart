import 'dart:convert';

import 'package:http/http.dart' as http;

/// Session modes share a control plane but have different room membership.
enum VoiceRoomMode { direct, group, ambient }

enum VoiceRoomProvider {
  geminiLive('gemini_live'),
  gptLive('gpt_live');

  const VoiceRoomProvider(this.wireName);

  final String wireName;
}

enum VoiceRoomState { open, closed }

/// Controls whether an agent may speak, independently of the room topology.
enum VoiceRoomSpeechMode { passive, active }

/// A missing flag or a daemon without this API must never activate the mic.
class VoiceRoomCapabilities {
  VoiceRoomCapabilities.fromJson(Map<String, Object?> json)
    : enabled = json['enabled'] == true,
      mediaReady = json['media_ready'] == true,
      passiveInputReady = json['passive_input_ready'] == true,
      passiveProposalsReady = json['passive_proposals_ready'] == true,
      needsKey = json['passive_input_reason'] == 'needs_key',
      known = true,
      geminiModel = _optionalString(json, 'gemini_model'),
      modes = Set.unmodifiable(
        VoiceRoomMode.values.where(
          (mode) => _wireNames(json['modes']).contains(mode.name),
        ),
      ),
      providers = Set.unmodifiable(
        VoiceRoomProvider.values.where(
          (provider) =>
              _wireNames(json['providers']).contains(provider.wireName),
        ),
      );

  const VoiceRoomCapabilities.unavailable()
    : enabled = false,
      mediaReady = false,
      passiveInputReady = false,
      passiveProposalsReady = false,
      needsKey = false,
      known = false,
      geminiModel = null,
      modes = const {},
      providers = const {};

  final bool enabled;
  final bool mediaReady;
  final bool passiveInputReady;
  final bool passiveProposalsReady;

  /// Listening was turned on for this machine, but no Gemini key was found.
  final bool needsKey;

  /// False for a service from before voice rooms.
  final bool known;
  final String? geminiModel;
  static const geminiDuplexModel = 'gemini-live-duplex-1';
  final Set<VoiceRoomMode> modes;
  final Set<VoiceRoomProvider> providers;

  bool get supportsPassiveInput =>
      enabled &&
      passiveInputReady &&
      modes.contains(VoiceRoomMode.ambient) &&
      providers.contains(VoiceRoomProvider.geminiLive) &&
      geminiModel == geminiDuplexModel;

  /// This is permission to attempt media setup, not to open the microphone.
  /// A caller still needs an open room, authenticated media, and user consent.
  bool supportsMedia(VoiceRoomMode mode, VoiceRoomProvider provider) =>
      enabled &&
      mediaReady &&
      modes.contains(mode) &&
      providers.contains(provider) &&
      (provider != VoiceRoomProvider.geminiLive ||
          geminiModel == geminiDuplexModel);
}

Set<String> _wireNames(Object? value) =>
    value is List ? value.whereType<String>().toSet() : const {};

class VoiceRoomRequest {
  VoiceRoomRequest.direct({
    required this.provider,
    required String targetAgent,
    this.speechMode,
  }) : mode = VoiceRoomMode.direct,
       targetAgent = _requiredTarget(targetAgent, 'targetAgent'),
       groupId = null;

  VoiceRoomRequest.group({
    required this.provider,
    required String groupId,
    this.speechMode,
  }) : mode = VoiceRoomMode.group,
       groupId = _requiredTarget(groupId, 'groupId'),
       targetAgent = null;

  VoiceRoomRequest.ambient({
    required this.provider,
    required String targetAgent,
    this.speechMode,
  }) : mode = VoiceRoomMode.ambient,
       targetAgent = _requiredTarget(targetAgent, 'targetAgent'),
       groupId = null;

  final VoiceRoomMode mode;
  final VoiceRoomProvider provider;
  final String? targetAgent;
  final String? groupId;

  /// If omitted, the daemon defaults to passive for Ambient, active otherwise.
  final VoiceRoomSpeechMode? speechMode;

  Map<String, String> toJson() => {
    'mode': mode.name,
    'provider': provider.wireName,
    if (targetAgent != null) 'target_agent': targetAgent!,
    if (groupId != null) 'group_id': groupId!,
    if (speechMode != null) 'speech_mode': speechMode!.name,
  };
}

String _requiredTarget(String value, String name) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError('A nonempty $name is required.');
  }
  return trimmed;
}

class VoiceRoom {
  VoiceRoom.fromJson(Map<String, Object?> json)
    : id = _requiredString(json, 'id'),
      mode = _parseEnum(VoiceRoomMode.values, json['mode'], (v) => v.name),
      provider = _parseEnum(
        VoiceRoomProvider.values,
        json['provider'],
        (v) => v.wireName,
      ),
      state = _parseEnum(VoiceRoomState.values, json['state'], (v) => v.name),
      targetAgent = _optionalString(json, 'target_agent'),
      groupId = _optionalString(json, 'group_id'),
      speechMode = _parseSpeechMode(json['speech_mode']),
      mediaReady = json['media_ready'] == true;

  final String id;
  final VoiceRoomMode mode;
  final VoiceRoomProvider provider;
  final VoiceRoomState state;
  final String? targetAgent;
  final String? groupId;

  /// Null for a legacy/malformed reply; never assume speaking is enabled.
  final VoiceRoomSpeechMode? speechMode;
  final bool mediaReady;

  bool canAttemptMedia(VoiceRoomCapabilities capabilities) =>
      state == VoiceRoomState.open &&
      mediaReady &&
      capabilities.supportsMedia(mode, provider);

  /// A room-level precondition; playback still needs a fresh floor grant.
  bool canPlaySpeech(VoiceRoomCapabilities capabilities) =>
      speechMode == VoiceRoomSpeechMode.active && canAttemptMedia(capabilities);
}

VoiceRoomSpeechMode? _parseSpeechMode(Object? value) => switch (value) {
  'passive' => VoiceRoomSpeechMode.passive,
  'active' => VoiceRoomSpeechMode.active,
  _ => null,
};

T _parseEnum<T>(List<T> values, Object? raw, String Function(T) wireName) {
  for (final value in values) {
    if (wireName(value) == raw) return value;
  }
  throw const FormatException('Unsupported voice room value.');
}

String _requiredString(Map<String, Object?> json, String key) =>
    _optionalString(json, key) ??
    (throw const FormatException('Missing voice room field.'));

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String && value.trim().isNotEmpty) return value;
  return null;
}

/// Intentionally excludes URL, token, and any raw daemon response body.
class VoiceRoomHttpError implements Exception {
  const VoiceRoomHttpError(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'Voice room request failed (HTTP $statusCode).';
}

class VoiceRoomTransportError implements Exception {
  const VoiceRoomTransportError();

  @override
  String toString() => 'Could not reach the voice room service.';
}

/// Metadata-only client. This class cannot capture, transmit, or play audio.
class VoiceRoomClient {
  VoiceRoomClient({
    required String baseUrl,
    required String token,
    required http.Client httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _base = Uri.parse(baseUrl),
       _token = token,
       _http = httpClient;

  final Uri _base;
  final String _token;
  final http.Client _http;
  final Duration timeout;

  Uri _uri(List<String> path) => _base.replace(
    pathSegments: ['voice', 'v1', ...path],
    queryParameters: {'token': _token},
    fragment: '',
  );

  Future<http.Response> _request(
    String method,
    Uri uri, {
    Map<String, String>? body,
  }) async {
    try {
      final request = http.Request(method, uri)..followRedirects = false;
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      Future<http.Response> send() async =>
          http.Response.fromStream(await _http.send(request));
      return await send().timeout(timeout);
    } on Exception {
      // Client and timeout errors can carry the authenticated request URL.
      throw const VoiceRoomTransportError();
    }
  }

  Future<VoiceRoomCapabilities> capabilities() async {
    final response = await _request('GET', _uri(['capabilities']));
    if (response.statusCode == 404 || response.statusCode == 501) {
      return const VoiceRoomCapabilities.unavailable();
    }
    return VoiceRoomCapabilities.fromJson(_object(response));
  }

  Future<VoiceRoom> open(VoiceRoomRequest request) async => VoiceRoom.fromJson(
    _object(await _request('POST', _uri(['rooms']), body: request.toJson())),
  );

  Future<VoiceRoom> get(String roomId) async => VoiceRoom.fromJson(
    _object(await _request('GET', _uri(['rooms', _safeId(roomId)]))),
  );

  Future<VoiceRoom> close(String roomId) async => VoiceRoom.fromJson(
    _object(await _request('POST', _uri(['rooms', _safeId(roomId), 'close']))),
  );

  static String _safeId(String id) {
    if (id.isEmpty || id == '.' || id == '..' || id.trim() != id) {
      throw ArgumentError('Invalid voice room identifier.');
    }
    return id;
  }

  static Map<String, Object?> _object(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VoiceRoomHttpError(response.statusCode);
    }
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map<String, Object?>) return data;
    } on FormatException {
      // Do not include response bodies in errors or diagnostic logs.
    }
    throw const FormatException('Invalid voice room response.');
  }
}
