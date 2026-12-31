import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:web_socket_channel/io.dart' as ws_io;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'attention_state.dart';
import 'plain_error.dart';
import 'vault_rules.dart';
import 'response_cache.dart';
import 'scrubbed_client.dart';
import 'presence.dart';
import 'swr.dart';
import 'mochi.dart';
import 'models.dart';
import 'wake_models.dart';
import 'open_threads/open_thread.dart';
import 'chat/attachment_model.dart';
import 'chat/message_items.dart';
import 'chat/unsend.dart';
import 'github_models.dart';
import 'reach_models.dart';
export 'chat/attachment_model.dart';
export 'reach_models.dart';
export 'chat/unsend.dart' show UnsendFailure, UnsendResult;
export 'theme_models.dart';

/// Redacted status only. Classifier credentials are never read back.
class ClassifierSettingsStatus {
  const ClassifierSettingsStatus({
    required this.jevKeySet,
    required this.geminiKeySet,
  });

  factory ClassifierSettingsStatus.fromJson(Map<String, dynamic> json) =>
      ClassifierSettingsStatus(
        jevKeySet: json['jev_key_set'] as bool,
        geminiKeySet: json['gemini_key_set'] as bool,
      );

  final bool jevKeySet;
  final bool geminiKeySet;
}

class DownloadCancelled implements Exception, PlainlySaid {
  const DownloadCancelled();

  @override
  String toString() => 'Download cancelled.';
}

/// Thrown by [DaemonClient.answerAgentQuestion] when the daemon reports the
/// session is no longer waiting for the answer (HTTP 409).
class QuestionAnswerConflict implements Exception, PlainlySaid {
  const QuestionAnswerConflict(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The daemon predates `/references/resolve`.
class ReferenceResolverUnsupported implements Exception {
  const ReferenceResolverUnsupported();

  @override
  String toString() => 'Reference resolver unsupported by this daemon.';
}

/// One result of `/references/resolve`. [status] is `ok`, `unavailable`
/// (missing or not visible, deliberately indistinguishable) or `invalid`.
class ResolvedRef {
  const ResolvedRef({
    required this.ref,
    required this.status,
    this.kind,
    this.canonical,
    this.title,
    this.archived = false,
    this.target,
    this.errorCode,
  });

  factory ResolvedRef.fromJson(Map<String, dynamic> j) {
    String? str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    final target = j['target'], error = j['error'];
    return ResolvedRef(
      ref: '${j['ref'] ?? ''}',
      status: str(j['status']) ?? 'invalid',
      kind: str(j['kind']),
      canonical: str(j['canonical']),
      title: str(j['title'])?.trim(),
      archived: j['archived'] == true,
      target: target is Map ? target.cast<String, dynamic>() : null,
      errorCode: error is Map ? str(error['code']) : null,
    );
  }

  final String ref;
  final String status;
  final String? kind;
  final String? canonical;
  final String? title;
  final bool archived;
  final Map<String, dynamic>? target;

  /// `malformed_ref`, `unsupported_scheme`, `not_found` or `internal`.
  final String? errorCode;

  bool get ok => status == 'ok';
}

class TaskVerdictConflict implements Exception, PlainlySaid {
  const TaskVerdictConflict(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Talks to one snippet `serve` daemon. The token is passed as a `?token=` query
/// param on every request (matching the daemon's auth) and the session id (a
/// path with a `/`) is URL-encoded automatically by [Uri].
/// Last-seen session rows, so a session opens with its real header at once.
final Map<String, SessionInfo> knownSessions = {};

/// The asynchronous task id in a `POST /agents/build` 202 response.
String? agentBuildTaskId(String responseBody) {
  try {
    final body = jsonDecode(responseBody);
    if (body is Map) {
      final task = body['task_id'], build = body['build_id'];
      final id = task is String ? task : (build is String ? build : null);
      final trimmed = id?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    }
  } catch (_) {}
  return null;
}

/// Decodes a canvas snapshot; bodies over 512 KB go to a background isolate.
Future<Map<String, dynamic>> decodeCanvasBody(String body) async {
  final d = body.length > 512 * 1024
      ? await compute(_decodeJson, body)
      : jsonDecode(body);
  return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
}

Object? _decodeJson(String body) => jsonDecode(body);

class DaemonClient {
  @visibleForTesting
  static WebSocketChannel Function(Uri uri,
      {Duration? connectTimeout, Duration? pingInterval})? wsConnector;

  static WebSocketChannel _connectWs(Uri uri,
      {Duration? connectTimeout, Duration? pingInterval}) {
    final connector = wsConnector;
    if (connector != null) {
      return connector(uri,
          connectTimeout: connectTimeout, pingInterval: pingInterval);
    }
    final channel = ws_io.IOWebSocketChannel.connect(
      uri,
      connectTimeout: connectTimeout,
      pingInterval: pingInterval,
    );
    channel.ready.catchError((Object _) {});
    return channel;
  }

  final String baseUrl; // e.g. https://abc.trycloudflare.com
  final String token;

  ServerConfig? _configCache;
  Future<ServerConfig>? _configInFlight;
  List<String>? _vaultCache;
  Future<List<String>>? _vaultInFlight;
  List<RecurringJob>? _recurringCache;
  Future<List<RecurringJob>>? _recurringInFlight;
  int _configGeneration = 0;
  int _vaultGeneration = 0;
  int _recurringGeneration = 0;

  DaemonClient(this.baseUrl, this.token);

  Uri _uri(String path, [Map<String, String>? extra]) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      path: path,
      queryParameters: {'token': token, ...?extra},
    );
  }

  Map<String, String> get _json => {'content-type': 'application/json'};

  static final http.Client _http = ScrubbedClient(IOClient(HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 30)));
  static const _timeout = Duration(seconds: 30);
  static const _long = Duration(minutes: 5);

  Future<http.Response> _get(Uri uri,
          {Map<String, String>? headers, Duration timeout = _timeout}) =>
      _http.get(uri, headers: headers).timeout(timeout);

  Future<http.Response> _post(Uri uri,
          {Map<String, String>? headers,
          Object? body,
          Duration timeout = _timeout}) =>
      _http.post(uri, headers: headers, body: body).timeout(timeout);

  Future<http.Response> _put(Uri uri,
          {Map<String, String>? headers,
          Object? body,
          Duration timeout = _timeout}) =>
      _http.put(uri, headers: headers, body: body).timeout(timeout);

  Future<http.Response> _patch(Uri uri,
          {Map<String, String>? headers,
          Object? body,
          Duration timeout = _timeout}) =>
      _http.patch(uri, headers: headers, body: body).timeout(timeout);

  Future<http.Response> _delete(Uri uri,
          {Map<String, String>? headers,
          Object? body,
          Duration timeout = _timeout}) =>
      _http.delete(uri, headers: headers, body: body).timeout(timeout);

  /// A link's preview as the machine keeps it (fetched there once). Null
  /// when the machine has no preview route yet.
  Future<Map<String, dynamic>?> linkPreview(String url) async {
    final r = await _get(_uri('/link-preview', {'url': url}),
        timeout: const Duration(seconds: 25));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw _err('load link preview', r);
    final j = jsonDecode(r.body);
    return j is Map<String, dynamic> ? j : null;
  }

  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async {
    try {
      final r = await _get(_uri('/health'), timeout: timeout);
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async {
    final q = <String, String>{};
    if (folder != null) q['folder'] = folder;
    if (limit != null) q['limit'] = '$limit';
    final r =
        await _get(_uri('/sessions', q.isEmpty ? null : q), timeout: _long);
    if (r.statusCode != 200) throw _err('list sessions', r);
    if (folder == null && limit == 60) {
      _remember('sessions-home', r.body,
          persistAfter: const Duration(seconds: 5));
    }
    final list = jsonDecode(r.body) as List;
    final out = list
        .map((e) => SessionInfo.fromJson(e as Map<String, dynamic>))
        .toList();
    for (final s in out) {
      knownSessions[s.id] = s;
    }
    return out;
  }

  List<SessionInfo>? cachedHomeSessions() {
    final out = _recall(
        'sessions-home',
        (j) => (j as List)
            .map((e) => SessionInfo.fromJson(e as Map<String, dynamic>))
            .toList());
    if (out != null) {
      for (final s in out) {
        knownSessions[s.id] = s;
      }
    }
    return out;
  }

  Future<FsListing> fs(String? path) async {
    final r = await _get(_uri('/fs', path == null ? null : {'path': path}));
    if (r.statusCode != 200) throw _err('list folders', r);
    return FsListing.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<List<String>> fsFiles(String root) async {
    final r = await _get(_uri('/fs/files', {'path': root}));
    if (r.statusCode != 200) throw _err('list files', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return [for (final f in (j['files'] as List? ?? const [])) '$f'];
  }

  Future<FileContent> readFile(String path) async {
    final r = await _get(_uri('/fs/file', {'path': path}));
    if (r.statusCode != 200) throw _err('read file', r);
    return FileContent.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Opens one item of a message. Access is checked again on every read.
  // TODO(service): sessions, approvals and canvas comments have no reader yet.
  Future<MessageItemContent> readMessageItem(String ownerId, String itemId,
      {MessageItemSurface surface = MessageItemSurface.message}) async {
    if (surface != MessageItemSurface.message || ownerId.isEmpty) {
      throw UnsupportedError('No item reader for ${surface.name}');
    }
    final r = await _get(_uri('/coordination/messages/'
        '${Uri.encodeComponent(ownerId)}/items/${Uri.encodeComponent(itemId)}'));
    if (r.statusCode == 404) throw const MessageItemGone();
    if (r.statusCode != 200) throw _err('open item', r);
    final json = jsonDecode(r.body) as Map<String, dynamic>;
    if (json['md'] case final String words) {
      return MessageItemContent(utf8.encode(words), 'text/markdown');
    }
    if (json['file'] case {'path': final String path, 'mime': final String mime}) {
      return MessageItemContent(await downloadFile(path), mime);
    }
    throw UnsupportedError('No text or file in item $itemId');
  }

  /// Uploads a file for a message. [ref] is the service's own name for it; a
  /// path is never one.
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    final json = await _upload(bytes, name: name, onProgress: onProgress);
    final ref = json['ref'];
    if (ref is! String || !isUploadRef(ref)) {
      throw SaidError('Update Snippet on this machine to send files.');
    }
    return (path: json['path'] as String, ref: ref);
  }

  /// The current message attachments are uploaded before send; audio is
  /// transcribed by the daemon after the message arrives.
  /// Upload [bytes]. With [dir] set, saves into that directory under [name]
  /// (file-explorer upload); otherwise a temp path (chat attachment).
  /// [onProgress] receives the share handed to the network, 0 to 1.
  Future<String> uploadFile(List<int> bytes,
          {String? name,
          String? dir,
          void Function(double sent)? onProgress}) async =>
      (await _upload(bytes,
          name: name, dir: dir, onProgress: onProgress))['path'] as String;

  Future<Map<String, dynamic>> _upload(List<int> bytes,
      {String? name,
      String? dir,
      void Function(double sent)? onProgress}) async {
    final body = <String, dynamic>{};
    if (name != null && name.isNotEmpty) body['name'] = name;
    if (dir != null && dir.isNotEmpty) body['dir'] = dir;
    // Encoding a voice note or photo on the UI isolate stalls frames on a phone.
    String encode() =>
        jsonEncode({...body, 'data_base64': base64Encode(bytes)});
    final payload =
        bytes.length > 256 * 1024 ? await Isolate.run(encode) : encode();
    final r = onProgress == null
        ? await _post(_uri('/fs/upload'),
            headers: _json, body: payload, timeout: _long)
        : await _postCounted(
                _uri('/fs/upload'), utf8.encode(payload), onProgress)
            .timeout(_long);
    if (r.statusCode != 200) throw _err('upload', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<http.Response> _postCounted(
      Uri uri, List<int> body, void Function(double sent) onProgress) async {
    const step = 64 * 1024;
    Stream<List<int>> chunks() async* {
      for (var at = 0; at < body.length; at += step) {
        final end = min(at + step, body.length);
        yield body.sublist(at, end);
        // Resumed only once the socket took the chunk.
        onProgress(end / body.length);
      }
    }

    final request = http.StreamedRequest('POST', uri)
      ..headers.addAll(_json)
      ..contentLength = body.length;
    final response = _http.send(request);
    unawaited(request.sink
        .addStream(chunks())
        .whenComplete(request.sink.close)
        .catchError((Object _) {}));
    return http.Response.fromStream(await response);
  }

  /// POST /sessions. `workspace` decides where a new session works.
  Future<String> openSession(String folder,
      {required WorkspaceMode workspace,
      bool resume = true,
      String? profile,
      bool newConversation = false}) async {
    final body = <String, dynamic>{
      'folder': folder,
      'resume': resume,
      'workspace': workspace.wire,
    };
    if (newConversation) body['new_conversation'] = true;
    if (profile != null && profile.isNotEmpty) body['profile'] = profile;
    final r = await _post(_uri('/sessions'),
        headers: _json, body: jsonEncode(body), timeout: _long);
    if (r.statusCode != 200) throw _err('open session', r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['id'] as String;
  }

  /// GET /git/worktrees — the repository `folder` belongs to and its
  /// worktrees, for offering where a new session works.
  Future<RepoWorktrees> worktrees(String folder) async {
    final r = await _get(_uri('/git/worktrees', {'folder': folder}));
    if (r.statusCode != 200) throw _err('list worktrees', r);
    return RepoWorktrees.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// [inventory] asks for the list of the session's terminals. The service
  /// sends it only on request: older apps read it as a terminal of its own.
  WebSocketChannel attach(String sessionId,
      {bool packed = false,
      bool inventory = false,
      int? resumeFrom,
      int? resumeAt}) {
    final base = Uri.parse(baseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final uri = base.replace(
      scheme: wsScheme,
      path: '/attach',
      queryParameters: {
        'session': sessionId,
        'token': token,
        'compact': '1',
        'stream_delta': '1',
        if (packed) 'enc': 'zstream',
        if (inventory) 'term_inventory': '1',
        if (resumeFrom != null && resumeAt != null) ...{
          'from': '$resumeFrom',
          'at': '$resumeAt',
        },
      },
    );
    return _connectWs(
      uri,
      connectTimeout: const Duration(seconds: 10),
      pingInterval: const Duration(seconds: 20),
    );
  }

  /// Daemon-wide interactive shells: NOT tied to any session.
  ///
  /// A shell belongs to the machine, so switching or closing a session must not
  /// kill it. `/attach` cannot serve this — it requires a live session — so the
  /// daemon exposes the same `wire: term` frames over `/shells`.
  WebSocketChannel attachShells() {
    final base = Uri.parse(baseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final uri = base.replace(
      scheme: wsScheme,
      path: '/shells',
      queryParameters: {'token': token},
    );
    return _connectWs(
      uri,
      connectTimeout: const Duration(seconds: 10),
      pingInterval: const Duration(seconds: 20),
    );
  }

  Future<Map<String, dynamic>> notificationsPage(
      {required int sinceCreatedAt,
      required int sinceEventId,
      int limit = 500}) async {
    final r = await _get(_uri('/notifications', {
      'since_created_at': '$sinceCreatedAt',
      'since_event_id': '$sinceEventId',
      'limit': '${limit.clamp(1, 500)}'
    }));
    if (r.statusCode != 200) throw _err('load notifications', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// GET /ambient/call: `{"state":"idle"}` or the current call.
  Future<Map<String, dynamic>> ambientCall() async {
    final r = await _get(_uri('/ambient/call'));
    if (r.statusCode != 200) throw _err('reach ambient listening', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// POST /ambient/call/{id}/track|ignore|stop. Returns the HTTP status so the
  /// caller can treat 404/409 (already resolved) as a dismissal.
  Future<int> ambientCallAction(String callId, String action) async {
    final r = await _post(
        _uri('/ambient/call/${Uri.encodeComponent(callId)}/$action'));
    return r.statusCode;
  }

  /// Device-wide `/events` firehose (status + terminal bells). Independent of
  /// the notification watcher so the session list can update live even when
  /// OS banners are off.
  late final DeviceEventHub deviceEvents = DeviceEventHub(events);
  late final PresenceStore presence = PresenceStore(deviceEvents.stream);
  final SwrCache swr = SwrCache();

  WebSocketChannel events() {
    final base = Uri.parse(baseUrl);
    final uri = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/events',
      queryParameters: {'token': token},
    );
    return _connectWs(
      uri,
      connectTimeout: const Duration(seconds: 10),
      pingInterval: const Duration(seconds: 45),
    );
  }

  // ---- model configuration (shared with the TUI's config.toml) ----

  Future<UsageSummary> getUsage({DateTime? since}) async {
    final r = await _get(_uri('/usage', {
      if (since != null) 'since': '${since.millisecondsSinceEpoch ~/ 1000}',
    }));
    if (r.statusCode != 200) throw _err('load usage', r);
    return UsageSummary.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<ServerConfig> getConfig({bool force = false}) async {
    if (!force && _configCache != null) return _configCache!;
    if (!force && _configInFlight != null) return _configInFlight!;
    final pending = () async {
      final generation = _configGeneration;
      final r = await _get(_uri('/config'));
      if (r.statusCode != 200) throw _err('load config', r);
      final cfg =
          ServerConfig.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
      if (generation == _configGeneration) _configCache = cfg;
      return cfg;
    }();
    _configInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_configInFlight, pending)) _configInFlight = null;
    }
  }

  void invalidateConfig() {
    _configGeneration++;
    _configCache = null;
    _configInFlight = null;
  }

  void _invalidateRecurring() {
    _recurringGeneration++;
    _recurringCache = null;
    _recurringInFlight = null;
  }

  Future<String> putProfile({
    String? name,
    required String provider,
    String? baseUrl,
    required String model,
    String? apiKey,
    String? reasoningEffort,
    bool? supportsImages,
    int? contextWindow,
    int? compactAtPct,
    bool? stream,
    bool? xSearch,
    bool setActive = false,
  }) async {
    final body = <String, dynamic>{
      'provider': provider,
      'model': model,
      'set_active': setActive,
    };
    if (name != null && name.isNotEmpty) body['name'] = name;
    if (baseUrl != null && baseUrl.isNotEmpty) body['base_url'] = baseUrl;
    if (apiKey != null && apiKey.isNotEmpty) body['api_key'] = apiKey;
    // '' is meaningful: the daemon clears the effort on an explicit empty
    // string and keeps the current value when the field is omitted.
    if (reasoningEffort != null) {
      body['reasoning_effort'] = reasoningEffort;
    }
    if (supportsImages != null) body['supports_images'] = supportsImages;
    if (compactAtPct != null && compactAtPct >= 10 && compactAtPct <= 100) {
      body['compact_at_pct'] = compactAtPct;
    }
    if (contextWindow != null && contextWindow > 0) {
      body['context_window'] = contextWindow;
    }
    if (stream != null) body['stream'] = stream;
    if (xSearch != null) body['x_search'] = xSearch;
    final r = await _put(_uri('/config/profile'),
        headers: _json, body: jsonEncode(body));
    if (r.statusCode != 200) throw _err('save profile', r);
    invalidateConfig();
    return (jsonDecode(r.body) as Map<String, dynamic>)['name'] as String;
  }

  /// Live model catalog from the provider's own models API (the key stays on
  /// the daemon). For a saved profile pass [name]; for an editor draft pass
  /// provider/baseUrl/apiKey — a stored key is used when [apiKey] is empty.
  Future<List<CatalogModel>> providerModels(
      {String? name, String? provider, String? baseUrl, String? apiKey}) async {
    final body = <String, dynamic>{};
    if (name != null && name.isNotEmpty) body['name'] = name;
    if (provider != null && provider.isNotEmpty) body['provider'] = provider;
    if (baseUrl != null && baseUrl.isNotEmpty) body['base_url'] = baseUrl;
    if (apiKey != null && apiKey.isNotEmpty) body['api_key'] = apiKey;
    final r = await _post(_uri('/provider/models'),
        headers: _json, body: jsonEncode(body), timeout: _long);
    if (r.statusCode != 200) throw _err('list models', r);
    return ((jsonDecode(r.body) as Map<String, dynamic>)['models'] as List? ??
            const [])
        .map((e) => CatalogModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Vault: names only ever come back; values only ever go up.
  Future<List<String>> vaultList() async {
    if (_vaultCache != null) return [..._vaultCache!];
    if (_vaultInFlight != null) return _vaultInFlight!;
    final pending = () async {
      final generation = _vaultGeneration;
      final r = await _get(_uri('/vault'));
      if (r.statusCode != 200) throw _err('load secrets', r);
      final value =
          ((jsonDecode(r.body) as Map<String, dynamic>)['names'] as List? ??
                  const [])
              .cast<String>();
      if (generation == _vaultGeneration) _vaultCache = value;
      return [...value];
    }();
    _vaultInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_vaultInFlight, pending)) _vaultInFlight = null;
    }
  }

  /// API keys may only travel to an HTTPS or literal loopback HTTP origin.
  bool get canWriteClassifierKeys {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    return uri.scheme == 'https' ||
        (uri.scheme == 'http' &&
            const {'localhost', '127.0.0.1', '::1'}.contains(uri.host));
  }

  Future<http.Response> _writeSensitiveSetting(
      String method, String route, Map<String, dynamic> patch) async {
    if (!canWriteClassifierKeys) {
      throw SaidError(
          'Use HTTPS or a local connection to change sensitive settings');
    }
    final request = http.Request(method, _uri(route))
      ..followRedirects = false
      ..headers.addAll(_json)
      ..body = jsonEncode(patch);
    final response = await _http.send(request).timeout(_timeout);
    return http.Response.fromStream(response).timeout(_timeout);
  }

  /// An older daemon may have only the Jev setting in Ambient Voice.
  Future<ClassifierSettingsStatus?> classifierSettings() async {
    final r = await _get(_uri('/settings/classifier'));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) {
      throw SaidError('Could not load classifier settings');
    }
    return ClassifierSettingsStatus.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<ClassifierSettingsStatus> saveClassifierSettings({
    String? jevApiKey,
    String? geminiApiKey,
  }) async {
    final r = await _writeSensitiveSetting('PUT', '/settings/classifier', {
      if (jevApiKey != null) 'jev_api_key': jevApiKey,
      if (geminiApiKey != null) 'gemini_api_key': geminiApiKey,
    });
    if (r.statusCode != 200) {
      throw SaidError('Could not save classifier settings');
    }
    return ClassifierSettingsStatus.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// A legacy daemon has no rule endpoint. Its ordinary Vault remains usable.
  Future<VaultRuleDocument?> vaultRules(String name) async {
    final request = http.Request('GET', _uri('/vault/rules', {'name': name}))
      ..followRedirects = false;
    final response = await _http.send(request).timeout(_timeout);
    final r = await http.Response.fromStream(response).timeout(_timeout);
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw SaidError('Vault rules unavailable');
    return VaultRuleDocument.fromJson(
        name, jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Atomically save text and the exact authorization. Explicit null returns
  /// the secret to manual approval even when the rules have not changed.
  Future<VaultRuleDocument> saveVaultPolicy(
    String name,
    String revision,
    List<String> rules,
    VaultRuleEvaluation? evaluation, {
    bool shareContext = false,
  }) async {
    if (token.trim().isEmpty ||
        (evaluation != null &&
            (!shareContext ||
                rules.isEmpty ||
                !liveVaultProviders.containsKey(evaluation.provider) ||
                !validVaultHttpsUrl(evaluation.url)))) {
      throw SaidError('A paired connection and explicit consent are required');
    }
    final r = await _writeSensitiveSetting('PUT', '/vault/rules', {
      'name': name,
      'revision': revision,
      'rules': rules,
      'evaluation': evaluation == null ? null : {
        'provider': evaluation.provider,
        'url': evaluation.url,
        'share_context': true,
      },
    });
    if (r.statusCode == 409) throw const VaultRuleConflict();
    if (r.statusCode == 400) throw const VaultRuleRejected();
    if (r.statusCode != 200) throw SaidError('Could not save Vault rules');
    final saved = VaultRuleDocument.fromJson(
        name, jsonDecode(r.body) as Map<String, dynamic>);
    if (!saved.policySupported ||
        saved.revision == revision ||
        saved.live != null ||
        saved.evaluation?.provider != evaluation?.provider ||
        saved.evaluation?.url != evaluation?.url ||
        !listEquals(saved.rules, rules)) {
      throw StateError('Unconfirmed Vault rule save');
    }
    return saved;
  }

  /// A missing endpoint means unsupported, not disabled.
  Future<VaultLiveControl?> vaultLiveControl() async {
    final request = http.Request('GET', _uri('/vault/live-approvals'))
      ..followRedirects = false;
    final streamed = await _http.send(request).timeout(_timeout);
    final r = await http.Response.fromStream(streamed).timeout(_timeout);
    if (r.statusCode == 404 || r.statusCode == 405) return null;
    if (r.statusCode != 200) {
      throw SaidError('Vault live approvals unavailable');
    }
    return VaultLiveControl.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<VaultLiveControl> setVaultLiveControl(
      String revision, bool enabled) async {
    if (token.trim().isEmpty) {
      throw SaidError('A paired connection is required');
    }
    final r = await _writeSensitiveSetting('PUT', '/vault/live-approvals', {
      'revision': revision,
      'enabled': enabled,
    });
    if (r.statusCode == 409) throw const VaultRuleConflict();
    if (r.statusCode != 200) {
      throw SaidError('Could not change Vault live approvals');
    }
    final result =
        VaultLiveControl.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    if (result.enabled != enabled) {
      throw StateError('Unconfirmed Vault live approvals');
    }
    return result;
  }

  /// Revoke an existing GitHub grant without resubmitting stored rule text.
  /// The new editor cannot create or expand a legacy grant.
  Future<VaultRuleDocument> revokeLegacyVaultScope(
      String name, String revision) async {
    if (token.trim().isEmpty) {
      throw SaidError('A paired connection is required');
    }
    final r = await _writeSensitiveSetting('PUT', '/vault/rules/live', {
      'name': name,
      'revision': revision,
      'live': null,
    });
    if (r.statusCode == 409) throw const VaultRuleConflict();
    if (r.statusCode != 200) throw SaidError('Could not revoke live approval');
    final saved = VaultRuleDocument.fromJson(
        name, jsonDecode(r.body) as Map<String, dynamic>);
    if (saved.revision == revision ||
        saved.live != null ||
        saved.evaluation != null) {
      throw StateError('Unconfirmed Vault revocation');
    }
    return saved;
  }

  Future<void> vaultSet(String name, String value) async {
    final r = await _put(_uri('/vault'),
        headers: _json, body: jsonEncode({'name': name, 'value': value}));
    if (r.statusCode != 200) throw _err('save the secret', r);
    _invalidateVault();
  }

  Future<void> vaultDelete(String name) async {
    final r = await _delete(_uri('/vault', {'name': name}));
    if (r.statusCode != 200) throw _err('delete the secret', r);
    _invalidateVault();
  }

  void _invalidateVault() {
    _vaultGeneration++;
    _vaultCache = null;
    _vaultInFlight = null;
  }

  /// Begin xAI (Grok/X subscription) device-code sign-in. Returns the user code
  /// and verification URL to show; the daemon polls for approval in the background.
  Future<({String userCode, String verificationUri})> xaiLoginBegin() async {
    final r = await _post(_uri('/xai/login'), headers: _json, timeout: _long);
    if (r.statusCode != 200) throw _err('sign in to xAI', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return (
      userCode: j['user_code'] as String,
      verificationUri: j['verification_uri'] as String
    );
  }

  Future<bool> xaiSignedIn() async {
    final r = await _get(_uri('/xai/status'));
    if (r.statusCode != 200) return false;
    return (jsonDecode(r.body) as Map<String, dynamic>)['signed_in'] == true;
  }

  Future<void> xaiLogout() async {
    await _post(_uri('/xai/logout'), headers: _json);
  }

  /// ChatGPT Plus/Pro/Team device-code sign-in — same shape as xAI.
  Future<({String userCode, String verificationUri})>
      chatgptLoginBegin() async {
    final r =
        await _post(_uri('/chatgpt/login'), headers: _json, timeout: _long);
    if (r.statusCode != 200) throw _err('sign in to ChatGPT', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return (
      userCode: j['user_code'] as String,
      verificationUri: j['verification_uri'] as String
    );
  }

  Future<bool> chatgptSignedIn() async {
    final r = await _get(_uri('/chatgpt/status'));
    if (r.statusCode != 200) return false;
    return (jsonDecode(r.body) as Map<String, dynamic>)['signed_in'] == true;
  }

  Future<Map<String, dynamic>> reasoningSpec(
      String provider, String model) async {
    final r =
        await _get(_uri('/reasoning', {'provider': provider, 'model': model}));
    if (r.statusCode != 200) {
      throw Exception(
          r.body.isEmpty ? 'HTTP ${r.statusCode}' : errorDetail(r.body));
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> cliAgentStatus(String provider) async {
    final r = await _get(_uri('/cli-agent/status', {'provider': provider}));
    if (r.statusCode != 200) {
      throw Exception(
          r.body.isEmpty ? 'HTTP ${r.statusCode}' : errorDetail(r.body));
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<void> chatgptLogout() async {
    await _post(_uri('/chatgpt/logout'), headers: _json);
  }

  Future<void> setRouting(String route, List<String> profiles) async {
    final r = await _post(_uri('/config/routing'),
        headers: _json,
        body: jsonEncode({'route': route, 'profiles': profiles}));
    if (r.statusCode != 200) throw _err('set routing', r);
    invalidateConfig();
  }

  Future<void> resolveLimit(String session, String action,
      {String? profile}) async {
    final r = await _post(_uri('/session/limit'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'action': action,
          if (profile != null) 'profile': profile,
        }));
    if (r.statusCode != 200) throw _err('resolve limit', r);
  }

  Future<void> setManualApproval(bool on) async {
    final r = await _post(_uri('/config/manual_approval'),
        headers: _json, body: jsonEncode({'on': on}));
    if (r.statusCode != 200) throw _err('set approvals', r);
    invalidateConfig();
  }

  Future<VoiceSettings> setVoice({
    bool? enabled,
    int? maxSeconds,
  }) async {
    final r = await _post(_uri('/config/voice'),
        headers: _json,
        body: jsonEncode({
          if (enabled != null) 'enabled': enabled,
          if (maxSeconds != null) 'max_seconds': maxSeconds,
        }));
    if (r.statusCode != 200) {
      throw r.statusCode == 400
          ? errorDetail(r.body)
          : _err('save voice settings', r);
    }
    invalidateConfig();
    return VoiceSettings.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<List<AmbientEvent>> ambientEvents(
      {int limit = 50, String? query}) async {
    final r = await _get(_uri('/ambient/events', {
      'limit': '$limit',
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    }));
    if (r.statusCode != 200) throw _err('load ambient events', r);
    final json = jsonDecode(r.body) as Map<String, dynamic>;
    return ((json['events'] as List?) ?? [])
        .map((e) => AmbientEvent.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<AmbientSettings> getAmbientSettings() async {
    final r = await _get(_uri('/ambient/settings'));
    if (r.statusCode != 200) throw _err('load ambient settings', r);
    return AmbientSettings.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<AmbientSettings> enrollVoiceprint({
    Uint8List? audioBytes,
    String? label,
    bool fromRecent = false,
  }) async {
    final r = await _post(
      _uri('/ambient/voiceprints'),
      headers: _json,
      body: jsonEncode({
        if (audioBytes != null) 'audio_base64': base64Encode(audioBytes),
        if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
        if (fromRecent) 'from_recent': true,
      }),
    );
    if (r.statusCode != 200) throw _err('enroll voiceprint', r);
    return AmbientSettings.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<AmbientSettings> deleteVoiceprint({String? id}) async {
    final r = await _delete(_uri('/ambient/voiceprints', {
      if (id != null && id.trim().isNotEmpty) 'id': id.trim(),
    }));
    if (r.statusCode != 200) throw _err('delete voiceprint', r);
    return AmbientSettings.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<AmbientSettings> setAmbientSettings({
    bool? enabled,
    String? mode,
    String? watcher,
    bool? watcherChatContext,
    bool? watcherJevEnabled,
    String? typesafeKey,
    int? conversationTimeoutSecs,
    List<String>? wakePhrases,
    String? assemblyaiKey,
    String? deepgramKey,
    String? rimeKey,
    String? ttsProvider,
    String? rimeModel,
    String? rimeVoice,
    String? deepgramHost,
    String? ttsVoice,
    int? ttsSpeed,
    String? stt,
  }) async {
    final patch = <String, dynamic>{
      if (enabled != null) 'enabled': enabled,
      if (mode != null) 'mode': mode,
      if (watcher != null) 'watcher': watcher,
      if (watcherChatContext != null)
        'watcher_chat_context': watcherChatContext,
      if (watcherJevEnabled != null) 'watcher_jev_enabled': watcherJevEnabled,
      if (typesafeKey != null) 'typesafe_api_key': typesafeKey,
      if (conversationTimeoutSecs != null)
        'conversation_timeout_secs': conversationTimeoutSecs,
      if (wakePhrases != null) 'wake_phrases': wakePhrases,
      if (assemblyaiKey != null) 'assemblyai_api_key': assemblyaiKey,
      if (deepgramKey != null) 'deepgram_api_key': deepgramKey,
      if (rimeKey != null) 'rime_api_key': rimeKey,
      if (ttsProvider != null) 'tts_provider': ttsProvider,
      if (rimeModel != null) 'rime_model': rimeModel,
      if (rimeVoice != null) 'rime_voice': rimeVoice,
      if (deepgramHost != null) 'deepgram_host': deepgramHost,
      if (ttsVoice != null) 'tts_voice': ttsVoice,
      if (ttsSpeed != null) 'tts_speed': ttsSpeed,
      if (stt != null) 'stt': stt,
    };
    final r = typesafeKey != null
        ? await _writeSensitiveSetting('POST', '/ambient/settings', patch)
        : await _post(_uri('/ambient/settings'),
            headers: _json, body: jsonEncode(patch));
    if (r.statusCode != 200) {
      if (typesafeKey != null) throw SaidError('Could not save the Jev key');
      throw r.statusCode == 400
          ? errorDetail(r.body)
          : _err('save ambient settings', r);
    }
    return AmbientSettings.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<bool> claimAmbientLease(String device, String label) async {
    final r = await _post(_uri('/ambient/lease'),
        headers: _json,
        body: jsonEncode({'device': device, 'label': label, 'claim': true}));
    if (r.statusCode != 200) throw _err('claim ambient listening', r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['held'] == true;
  }

  /// GET /ambient/recording; null when the daemon predates the endpoint.
  Future<RecordingPolicy?> getRecording() async {
    final r = await _get(_uri('/ambient/recording'));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw _err('load recording policy', r);
    return RecordingPolicy.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<RecordingPolicy> setRecording({
    int? retentionDays,
    int? snoozeMinutes,
    String? removeRule,
    String? removeWindow,
  }) async {
    final r = await _post(_uri('/ambient/recording'),
        headers: _json,
        body: jsonEncode({
          if (retentionDays != null) 'retention_days': retentionDays,
          if (snoozeMinutes != null) 'snooze_minutes': snoozeMinutes,
          if (removeRule != null) 'remove_rule': removeRule,
          if (removeWindow != null) 'remove_window': removeWindow,
        }));
    if (r.statusCode != 200) throw _err('save recording policy', r);
    return RecordingPolicy.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// [mode] is 'delete' or 'redact'.
  Future<void> deleteRecording(String id, String mode) async {
    final r = await _post(_uri('/ambient/recordings/delete'),
        headers: _json, body: jsonEncode({'id': id, 'mode': mode}));
    if (r.statusCode != 200) throw _err('$mode recording', r);
  }

  Future<Map<String, List<Account>>> getAccounts() async {
    final r = await _get(_uri('/accounts'));
    if (r.statusCode != 200) throw _err('load accounts', r);
    final json = jsonDecode(r.body) as Map<String, dynamic>;
    return {
      for (final provider in ['chatgpt', 'xai', 'claude-code', 'devin'])
        provider: ((json[provider] as List?) ?? [])
            .map((a) => Account.fromJson((a as Map).cast<String, dynamic>()))
            .toList()
    };
  }

  Future<Map<String, dynamic>> addAccount(String provider,
          {String? label, String? token}) =>
      _accountPost('add', {
        'provider': provider,
        if (label != null && label.isNotEmpty) 'label': label,
        if (token != null) 'token': token
      });

  Future<Map<String, dynamic>> completeAccount(
          String provider, String id, String code,
          {String? label}) =>
      _accountPost('complete', {
        'provider': provider,
        'id': id,
        'code': code,
        if (label != null && label.isNotEmpty) 'label': label
      });

  Future<Map<String, dynamic>> removeAccount(String provider, String id) =>
      _accountPost('remove', {'provider': provider, 'id': id});

  Future<Map<String, dynamic>> updateAccount(String provider,
          {List<String>? order,
          String? id,
          String? label,
          bool primary = false}) =>
      _accountPost(
          'update',
          {
            if (order != null) 'order': order,
            if (primary) 'primary': true,
            if (id != null) 'id': id,
            if (label != null) 'label': label
          },
          provider: provider);

  Future<Map<String, dynamic>> _accountPost(
      String action, Map<String, dynamic> body,
      {String? provider}) async {
    final r = await _post(_uri('/accounts/$action'),
        headers: _json,
        body: jsonEncode({if (provider != null) 'provider': provider, ...body}),
        timeout: _long);
    if (r.statusCode != 200) {
      throw r.statusCode == 400
          ? errorDetail(r.body)
          : _err('$action account', r);
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<bool> setWebSearchKey(String apiKey) async {
    final r = await _post(_uri('/config/web_search'),
        headers: _json, body: jsonEncode({'api_key': apiKey}));
    if (r.statusCode != 200) throw _err('save web search key', r);
    invalidateConfig();
    return (jsonDecode(r.body) as Map<String, dynamic>)['key_set'] == true;
  }

  Future<void> setKeepTaskProfile(bool on) async {
    final r = await _post(_uri('/config/keep_task_profile'),
        headers: _json, body: jsonEncode({'on': on}));
    if (r.statusCode != 200) throw _err('set keep task profile', r);
    invalidateConfig();
  }

  Future<void> deleteProfile(String name) async {
    final r = await _delete(_uri('/config/profile', {'name': name}));
    if (r.statusCode != 200) throw _err('delete profile', r);
    invalidateConfig();
  }

  Future<void> setSessionModel(String sessionId, String profile) async {
    final r = await _post(_uri('/session/model'),
        headers: _json,
        body: jsonEncode({'session': sessionId, 'profile': profile}));
    if (r.statusCode != 200) throw _err('switch model', r);
  }

  Future<void> rewind(String sessionId, String checkpoint) async {
    final r = await _post(_uri('/session/rewind'),
        headers: _json,
        body: jsonEncode({'session': sessionId, 'checkpoint': checkpoint}));
    if (r.statusCode != 200) throw _err('rewind', r);
  }

  /// Branch a NEW conversation at [checkpoint] and/or [eventIndex].
  /// Returns `{id, title, event_end, message_end}`. Source session is untouched.
  Future<Map<String, dynamic>> forkSession(
    String sessionId, {
    String? checkpoint,
    int? eventIndex,
    String? title,
  }) async {
    final body = <String, dynamic>{
      'session': sessionId,
      if (checkpoint != null && checkpoint.isNotEmpty) 'checkpoint': checkpoint,
      if (eventIndex != null) 'event_index': eventIndex,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
    };
    final r = await _post(_uri('/session/fork'),
        headers: _json, body: jsonEncode(body), timeout: _long);
    if (r.statusCode != 200) throw _err('fork session', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<void> deleteSession(String sessionId) async {
    final r = await _post(_uri('/session/delete'),
        headers: _json, body: jsonEncode({'session': sessionId}));
    if (r.statusCode != 200) throw _err('delete session', r);
  }

  Future<void> settleSession(String sessionId) async {
    final r = await _post(_uri('/session/settle'),
        headers: _json, body: jsonEncode({'session': sessionId}));
    if (r.statusCode != 200) throw _err('settle session', r);
  }

  Future<void> unsettleSession(String sessionId) async {
    final r = await _post(_uri('/session/unsettle'),
        headers: _json, body: jsonEncode({'session': sessionId}));
    if (r.statusCode != 200) throw _err('wake session', r);
  }

  /// POST /session/handoff — pass the session to [toAgent]. Returns
  /// `{session, from, to, pending}`; `pending` means it applies at turn end.
  Future<Map<String, dynamic>> handOffSession(String session, String toAgent,
          {String? note}) =>
      handOffSessionWithItems(session, toAgent, note: note);

  // TODO(service): confirm `meta` on this route.
  Future<Map<String, dynamic>> handOffSessionWithItems(
      String session, String toAgent,
      {String? note, List<MessageAttachment> attachments = const []}) async {
    final r = await _post(_uri('/session/handoff'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'to_agent': toAgent,
          if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          if (attachments.isNotEmpty)
            'meta': [for (final a in attachments) a.toSend()],
        }),
        timeout: _long);
    if (r.statusCode != 200) throw _err('hand off session', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// POST /session/seen — the user has this session open.
  Future<void> sessionSeen(String session) async {
    final r = await _post(_uri('/session/seen'),
        headers: _json, body: jsonEncode({'session': session}));
    if (r.statusCode != 200) throw _err('mark session seen', r);
  }

  /// Whether the session's prompt cache has lapsed; `null` when unknown.
  Future<Map<String, dynamic>?> sessionCache(String sessionId) async {
    try {
      final r = await _get(_uri('/session/cache', {'id': sessionId}),
          timeout: const Duration(seconds: 3));
      if (r.statusCode != 200) return null;
      return jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> setKeepAwake(String sessionId, bool on) async {
    final r = await _post(_uri('/session/keep_awake'),
        headers: _json, body: jsonEncode({'session': sessionId, 'on': on}));
    if (r.statusCode != 200) throw _err('update keep awake', r);
  }

  /// Persist how a cold session resumes: 'ask', 'lean' or 'full'.
  Future<void> setResumeMode(String sessionId, String mode) async {
    final r = await _post(_uri('/session/resume_mode'),
        headers: _json, body: jsonEncode({'session': sessionId, 'mode': mode}));
    if (r.statusCode != 200) throw _err('update resume mode', r);
  }

  Future<void> renameSession(String sessionId, String title) async {
    final r = await _post(_uri('/session/rename'),
        headers: _json,
        body: jsonEncode({'session': sessionId, 'title': title}));
    if (r.statusCode != 200) throw _err('rename session', r);
  }

  Future<Map<String, dynamic>> exec(String sessionId, String command) async {
    final r = await _post(_uri('/session/exec'),
        headers: _json,
        body: jsonEncode({'session': sessionId, 'command': command}),
        timeout: _long);
    if (r.statusCode != 200) throw _err('run command', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// Atomic write with optimistic concurrency. Returns the daemon's JSON:
  /// {ok, hash, size} on success, or {ok:false, conflict:true, error} (HTTP 409)
  /// when the file changed on disk since [prevHash] was read.
  Future<Map<String, dynamic>> writeFile(String path, String content,
      {String? prevHash}) async {
    final body = <String, dynamic>{
      'path': path,
      'content': content,
      if (prevHash != null) 'prev_hash': prevHash,
    };
    final r =
        await _post(_uri('/fs/write'), headers: _json, body: jsonEncode(body));
    if (r.statusCode == 200 || r.statusCode == 409) {
      return jsonDecode(r.body) as Map<String, dynamic>;
    }
    throw _err('save file', r);
  }

  /// Create a new directory at [path]. Throws on conflict/error.
  Future<void> mkdir(String path) async {
    final r = await _post(_uri('/fs/mkdir'),
        headers: _json, body: jsonEncode({'path': path}));
    if (r.statusCode != 200) throw _err('create folder', r);
  }

  /// Delete a file or directory (directories are removed recursively).
  Future<void> deletePath(String path) async {
    final r = await _post(_uri('/fs/delete'),
        headers: _json, body: jsonEncode({'path': path}));
    if (r.statusCode != 200) throw _err('delete', r);
  }

  /// Rename or move [from] to [to]. Never overwrites; throws if [to] exists.
  Future<void> renamePath(String from, String to) async {
    final r = await _post(_uri('/fs/rename'),
        headers: _json, body: jsonEncode({'from': from, 'to': to}));
    if (r.statusCode != 200) throw _err('rename', r);
  }

  /// Download a file's raw bytes (any type, up to the daemon's cap).
  /// Absolute URL (with the auth token) for streaming or displaying a file —
  /// used by Image.network and the video player. The daemon serves a real
  /// content-type and honors Range requests, so media streams/seeks.
  String fileUrl(String path) =>
      _uri('/fs/download', {'path': path}).toString();

  /// The image at [path] on this daemon, for thumbnails and the image viewer.
  ImageProvider imageProvider(String path) =>
      TimedNetworkImage(fileUrl(path), _imageBytes);

  /// The image behind a signed artifact link.
  ImageProvider artifactImage(String signedPath) =>
      TimedNetworkImage(artifactUri(signedPath).toString(), _imageBytes);

  Future<Uint8List> _imageBytes(Uri uri) async {
    final r = await _get(uri, timeout: const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception(_err('load image', r));
    return r.bodyBytes;
  }

  /// Stream a file to [output] without buffering the whole response in memory.
  /// [onProgress] receives bytes received and the optional content length.
  /// A dropped connection resumes from the last byte with a Range request,
  /// a few times with backoff, before the download fails.
  Future<File> downloadToFile(
    String path,
    File output, {
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final uri = _uri('/fs/download', {'path': path});
    await output.parent.create(recursive: true);
    var sink = output.openWrite();
    var received = 0;
    int? total;
    var failures = 0;
    void checkCancel() {
      if (isCancelled?.call() ?? false) throw const DownloadCancelled();
    }

    try {
      while (true) {
        final before = received;
        try {
          // Compression drops Content-Length, and without it there is no progress.
          final request = http.Request('GET', uri)
            ..headers['Accept-Encoding'] = 'identity';
          if (received > 0) request.headers['Range'] = 'bytes=$received-';
          final response = await _http.send(request).timeout(_long);
          checkCancel();
          if (response.statusCode == 200 && received > 0) {
            // The server ignored the range; start the file again.
            await sink.close();
            sink = output.openWrite();
            received = 0;
          } else if (response.statusCode != 200 && response.statusCode != 206) {
            final body = await response.stream.bytesToString();
            throw _DownloadRefused(
                'Failed to download (HTTP ${response.statusCode})${body.isNotEmpty ? ': $body' : ''}');
          }
          total = response.statusCode == 206
              ? _rangeTotal(response.headers['content-range']) ?? total
              : response.contentLength;
          await for (final chunk in response.stream.timeout(_long)) {
            checkCancel();
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, total);
          }
          await sink.flush();
          final expected = total;
          if (expected != null && received < expected) {
            throw http.ClientException(
                'Connection closed before the download finished', uri);
          }
          return output;
        } on DownloadCancelled {
          rethrow;
        } on _DownloadRefused {
          rethrow;
        } catch (_) {
          if (received > before) failures = 0;
          if (++failures > 5) rethrow;
          await Future<void>.delayed(Duration(seconds: 1 << (failures - 1)));
          checkCancel();
        }
      }
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await output.exists()) await output.delete();
      } catch (_) {}
      rethrow;
    } finally {
      try {
        await sink.close();
      } catch (_) {}
    }
  }

  static int? _rangeTotal(String? header) {
    final slash = header?.lastIndexOf('/') ?? -1;
    return slash < 0 ? null : int.tryParse(header!.substring(slash + 1));
  }

  Future<Uint8List> downloadFile(String path) async {
    final r = await _get(_uri('/fs/download', {'path': path}));
    if (r.statusCode != 200) throw _err('download', r);
    return r.bodyBytes;
  }

  // ---- git (server-side, scoped to a session's workspace) ----

  Future<Map<String, dynamic>> _gitPost(
      String op, Map<String, dynamic> body) async {
    final r = await _post(_uri('/git/$op'),
        headers: _json, body: jsonEncode(body), timeout: _long);
    if (r.statusCode != 200) throw _err('git $op', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _gitGet(
      String op, Map<String, String> query) async {
    final r = await _get(_uri('/git/$op', query), timeout: _long);
    if (r.statusCode != 200) throw _err('git $op', r);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<GitStatus> gitStatus(String session) async =>
      GitStatus.fromJson(await _gitGet('status', {'session': session}));

  Future<String> gitDiff(String session,
      {String? file, bool staged = false, bool untracked = false}) async {
    final d = await _gitGet('diff', {
      'session': session,
      if (file != null) 'file': file,
      'staged': '$staged',
      'untracked': '$untracked',
    });
    return d['patch'] as String? ?? '';
  }

  /// GET /session/turn-diff: one file's changes over a turn, between the
  /// snapshots its turn_changes event names.
  Future<String> turnDiff(String session,
      {required String from,
      required String to,
      required String path,
      String? old}) async {
    final r = await _get(_uri('/session/turn-diff', {
      'session': session,
      'from': from,
      'to': to,
      'path': path,
      if (old != null && old.isNotEmpty) 'old': old,
    }));
    if (r.statusCode == 404) {
      throw 'The computer no longer keeps these changes. Open the file to see it as it is now.';
    }
    if (r.statusCode != 200) throw errorDetail(r.body);
    return (jsonDecode(r.body) as Map<String, dynamic>)['diff'] as String? ??
        '';
  }

  /// Recent commits on the current branch, newest first.
  Future<List<GitCommit>> gitLog(String session, {int limit = 30}) async {
    final d = await _gitGet('log', {'session': session, 'limit': '$limit'});
    return [
      for (final c in (d['commits'] as List?) ?? const [])
        GitCommit.fromJson(c as Map<String, dynamic>),
    ];
  }

  /// Current branch, local names, and remote-tracking names (`origin/foo`).
  Future<({String current, List<String> local, List<String> remotes})>
      gitBranches(String session) async {
    final d = await _gitGet('branches', {'session': session});
    List<String> names(dynamic raw) =>
        ((raw as List?) ?? const []).map((e) => e.toString()).toList();
    return (
      current: d['current'] as String? ?? '',
      local: names(d['branches']),
      remotes: names(d['remotes']),
    );
  }

  Future<Map<String, dynamic>> gitStage(String session,
          {List<String>? paths, bool all = false}) =>
      _gitPost('stage',
          {'session': session, if (paths != null) 'paths': paths, 'all': all});

  Future<Map<String, dynamic>> gitUnstage(String session,
          {List<String>? paths}) =>
      _gitPost(
          'unstage', {'session': session, if (paths != null) 'paths': paths});

  Future<Map<String, dynamic>> gitCommit(String session, String message,
          {bool amend = false}) =>
      _gitPost(
          'commit', {'session': session, 'message': message, 'amend': amend});

  Future<Map<String, dynamic>> gitCheckout(String session, String target,
          {bool create = false}) =>
      _gitPost(
          'checkout', {'session': session, 'target': target, 'create': create});

  Future<LaneInfo> sessionLane(String session, String id) async {
    final r = await _get(_uri('/session/lane', {'session': session, 'id': id}));
    if (r.statusCode != 200) throw _err('load the lane', r);
    return LaneInfo.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<void> cancelLane(String session, String lane) async {
    final r = await _post(_uri('/session/lane/cancel'),
        headers: _json, body: jsonEncode({'session': session, 'lane': lane}));
    if (r.statusCode != 200) throw _err('stop lane', r);
  }

  Future<String> retryLane(String session, String lane) async {
    final r = await _post(_uri('/session/lane/retry'),
        headers: _json, body: jsonEncode({'session': session, 'lane': lane}));
    if (r.statusCode != 200) throw _err('retry lane', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return j['id'] as String? ?? '';
  }

  Future<List<Map<String, dynamic>>> bgList(String session) async {
    final r = await _get(_uri('/bg', {'session': session}));
    if (r.statusCode != 200) throw _err('list processes', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final procs = (j['processes'] as List?) ?? const [];
    return procs.map((e) => (e as Map).cast<String, dynamic>()).toList();
  }

  Future<void> bgKill(String session, String id) async {
    final r = await _post(_uri('/bg/kill'),
        headers: _json, body: jsonEncode({'session': session, 'id': id}));
    if (r.statusCode != 200) throw _err('stop process', r);
  }

  Future<String> bgLog(String session, String id, {int tail = 300}) async {
    final r = await _get(
        _uri('/bg/log', {'session': session, 'id': id, 'tail': '$tail'}));
    if (r.statusCode != 200) throw _err('read log', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return j['log'] as String? ?? '';
  }

  Future<Map<String, dynamic>> gitPush(String session) =>
      _gitPost('push', {'session': session});

  Future<Map<String, dynamic>> gitPull(String session) =>
      _gitPost('pull', {'session': session});

  Future<Map<String, dynamic>> gitStash(String session, String op) =>
      _gitPost('stash', {'session': session, 'op': op});

  Future<Map<String, dynamic>> gitInit(String session) =>
      _gitPost('init', {'session': session});

  // ---- Lead ----

  /// GET /lead/autonomy: whether Lead is autonomous, its rhythm
  /// and quiet hours, and when it last and next checks in.
  /// GET /github/status — whether pull request review is available here, or
  /// null when the daemon couldn't be asked (so the caller can retry rather
  /// than treat a hiccup as "not on GitHub").
  Future<GithubStatus?> githubStatus(String session) async {
    try {
      final r = await _get(_uri('/github/status', {'session': session}));
      if (r.statusCode != 200) return null;
      return GithubStatus.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  String _ghError(http.Response r) => errorDetail(r.body);

  /// GET /github/prs — open, mine, review or closed.
  Future<({List<PrSummary> prs, String? next})> githubPrPage(
      String session, String filter,
      {String? cursor, int? limit}) async {
    final r = await _get(_uri('/github/prs', {
      'session': session,
      'filter': filter,
      if (cursor != null) 'cursor': cursor,
      if (limit != null) 'limit': '$limit',
    }));
    if (r.statusCode != 200) throw _ghError(r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return (
      prs: (j['prs'] as List)
          .map((e) => PrSummary.fromJson(e as Map<String, dynamic>))
          .toList(),
      next: j['next_cursor'] as String?,
    );
  }

  /// Whether this daemon has `/github/prs/batch`: null until asked, false
  /// for an older daemon, which keeps the list on one call per folder.
  bool? hasPrBatch;

  /// POST /github/prs/batch: every folder's repo and rows in one request.
  /// Null when the daemon is older and has no such route.
  Future<List<PrBatchEntry>?> githubPrBatch(
      List<String> sessions, String filter) async {
    if (hasPrBatch == false) return null;
    final r = await _post(_uri('/github/prs/batch'),
        headers: _json,
        body: jsonEncode({'sessions': sessions, 'filter': filter}),
        timeout: const Duration(seconds: 50));
    if (r.statusCode == 404 || r.statusCode == 405) {
      hasPrBatch = false;
      return null;
    }
    if (r.statusCode != 200) throw _ghError(r);
    final j = jsonDecode(r.body);
    if (j is! Map || j['repos'] is! List) {
      hasPrBatch = false;
      return null;
    }
    hasPrBatch = true;
    return [
      for (final e in j['repos'] as List)
        PrBatchEntry.fromJson(e as Map<String, dynamic>)
    ];
  }

  Future<List<PrSummary>> githubPrs(String session, String filter) async =>
      (await githubPrPage(session, filter, limit: 60)).prs;

  Future<PrDetail> githubPr(String session, int number) async {
    final r = await _get(
        _uri('/github/pr', {'session': session, 'number': '$number'}));
    if (r.statusCode != 200) throw _ghError(r);
    return PrDetail.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<String> githubPrDiff(String session, int number) async {
    final r = await _get(
        _uri('/github/pr/diff', {'session': session, 'number': '$number'}));
    if (r.statusCode != 200) throw _ghError(r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['diff'] as String? ??
        '';
  }

  /// POST /github/pr/review — APPROVE, REQUEST_CHANGES or COMMENT.
  Future<void> submitPrReview(String session, int number,
      {required String event,
      required String body,
      required List<PendingComment> comments}) async {
    final r = await _post(_uri('/github/pr/review'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'number': number,
          'event': event,
          'body': body,
          'comments': [for (final c in comments) c.toJson()],
        }));
    if (r.statusCode != 200) throw _ghError(r);
  }

  Future<void> replyToThread(
      String session, int number, int commentId, String body) async {
    final r = await _post(_uri('/github/pr/reply'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'number': number,
          'comment_id': commentId,
          'body': body,
        }));
    if (r.statusCode != 200) throw _ghError(r);
  }

  Future<void> resolveThread(
      String session, String threadId, bool resolved) async {
    final r = await _post(_uri('/github/pr/thread'),
        headers: _json,
        body: jsonEncode(
            {'session': session, 'thread_id': threadId, 'resolved': resolved}));
    if (r.statusCode != 200) throw _ghError(r);
  }

  Future<String> githubCommitDiff(String session, String sha) async {
    final r = await _get(
        _uri('/github/commit/diff', {'session': session, 'sha': sha}));
    if (r.statusCode != 200) throw _ghError(r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['diff'] as String? ??
        '';
  }

  Future<String> createPr(String session, {String? title, String? body}) async {
    final r = await _post(_uri('/github/pr/create'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          if (title != null) 'title': title,
          if (body != null) 'body': body,
        }),
        timeout: _long);
    if (r.statusCode != 200) throw _ghError(r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['url'] as String? ?? '';
  }

  Future<Map<String, dynamic>> gitDiscard(String session) =>
      _gitPost('discard', {'session': session});

  Future<Map<String, ({int files, int add, int del})>> checkpointStats(
      String session, List<String> ids) async {
    final r = await _post(_uri('/session/checkpoint-stats'),
        headers: _json, body: jsonEncode({'session': session, 'ids': ids}));
    if (r.statusCode != 200) throw _err('load checkpoint stats', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    int n(dynamic v) => (v as num?)?.toInt() ?? 0;
    return {
      for (final e in j.entries)
        e.key: (
          files: n((e.value as Map)['files']),
          add: n((e.value as Map)['add']),
          del: n((e.value as Map)['del'])
        )
    };
  }

  Future<void> editMemoryEntry(String key, String matching,
      {String? entry, String? file}) async {
    final r = await _post(_uri('/memory/entry'),
        headers: _json,
        body: jsonEncode({
          'key': key,
          'matching': matching,
          if (entry != null) 'entry': entry,
          if (file != null) 'file': file,
        }));
    if (r.statusCode != 200) throw _err('edit memory', r);
  }

  Future<void> commentOnPr(String session, int number, String body) async {
    final r = await _post(_uri('/github/pr/comment'),
        headers: _json,
        body: jsonEncode({'session': session, 'number': number, 'body': body}));
    if (r.statusCode != 200) throw _ghError(r);
  }

  /// POST /github/pr/merge. [auto] queues the merge until requirements are
  /// met; [admin] merges past them; [head] refuses if new commits landed.
  Future<void> mergePr(String session, int number,
      {String method = 'merge',
      String? subject,
      String? body,
      String? head,
      bool auto = false,
      bool disableAuto = false,
      bool admin = false,
      bool deleteBranch = false,
      String? branch}) async {
    final r = await _post(_uri('/github/pr/merge'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'number': number,
          'method': method,
          if (subject != null) 'subject': subject,
          if (body != null) 'body': body,
          if (head != null) 'head': head,
          'auto': auto,
          'disable_auto': disableAuto,
          'admin': admin,
          'delete_branch': deleteBranch,
          if (branch != null) 'branch': branch,
        }),
        timeout: _long);
    if (r.statusCode != 200) throw _ghError(r);
  }

  /// POST /github/pr/state — ready, draft, close, reopen, update or
  /// update_rebase.
  Future<void> prState(String session, int number, String action) async {
    final r = await _post(_uri('/github/pr/state'),
        headers: _json,
        body: jsonEncode(
            {'session': session, 'number': number, 'action': action}));
    if (r.statusCode != 200) throw _ghError(r);
  }

  /// GET /artifacts — a session's artifacts, each version with a signed link.
  Future<List<ArtifactInfo>> artifacts(String session) async {
    final r = await _get(_uri('/artifacts', {'session': session}));
    if (r.statusCode != 200) throw _err('list artifacts', r);
    return ((jsonDecode(r.body) as Map<String, dynamic>)['artifacts'] as List)
        .map((e) => ArtifactInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// GET /artifacts (no session) — documents and canvases in one list, newest
  /// first, each as a card.
  Future<List<Map<String, dynamic>>> getArtifactCards() async {
    final r = await _get(_uri('/artifacts'));
    if (r.statusCode != 200) {
      throw CanvasHttpException(r.statusCode, _err('list artifacts', r));
    }
    final d = jsonDecode(r.body);
    final list = d is Map ? d['artifacts'] : null;
    return [
      if (list is List)
        for (final e in list)
          if (e is Map) e.cast<String, dynamic>(),
    ];
  }

  /// Most refs one `POST /references/resolve` accepts.
  static const maxResolveBatch = 100;

  /// POST /references/resolve — one result per ref, in input order. Throws
  /// [ReferenceResolverUnsupported] on daemons without the route.
  Future<List<ResolvedRef>> resolveReferences(List<String> refs) async {
    if (refs.isEmpty) return const [];
    if (refs.length > maxResolveBatch) {
      throw ArgumentError('at most $maxResolveBatch refs per batch');
    }
    final r = await _post(_uri('/references/resolve'),
        headers: _json, body: jsonEncode({'refs': refs}));
    if (r.statusCode == 404 || r.statusCode == 405) {
      throw const ReferenceResolverUnsupported();
    }
    if (r.statusCode != 200) throw _err('resolve references', r);
    final d = jsonDecode(r.body);
    final list = d is Map ? d['results'] : null;
    if (list is! List || list.length != refs.length) {
      throw const FormatException('references/resolve: result count mismatch');
    }
    return [
      for (final e in list)
        e is Map
            ? ResolvedRef.fromJson(e.cast<String, dynamic>())
            : throw const FormatException('references/resolve: bad result'),
    ];
  }

  /// GET /references/resolve?ref= — one ref.
  Future<ResolvedRef> resolveReference(String ref) async {
    final r = await _get(_uri('/references/resolve', {'ref': ref}));
    if (r.statusCode == 404 || r.statusCode == 405) {
      throw const ReferenceResolverUnsupported();
    }
    if (r.statusCode != 200) throw _err('resolve reference', r);
    final d = jsonDecode(r.body);
    if (d is! Map) throw const FormatException('references/resolve: bad body');
    return ResolvedRef.fromJson(d.cast<String, dynamic>());
  }

  /// GET /artifacts/resolve?id= — the card for an `artifact:` link; null when
  /// it no longer exists.
  Future<Map<String, dynamic>?> resolveArtifactCard(String ref) async {
    final r = await _get(_uri('/artifacts/resolve', {'id': ref}));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) {
      throw CanvasHttpException(r.statusCode, _err('resolve artifact', r));
    }
    final d = jsonDecode(r.body);
    final card = d is Map ? d['card'] : null;
    return card is Map ? card.cast<String, dynamic>() : null;
  }

  /// POST /artifacts/zip — zip one version of an artifact; returns the zip's
  /// path for [downloadToFile].
  Future<String> zipArtifact(String session, String id, {int? version}) async {
    final r = await _post(_uri('/artifacts/zip'),
        headers: _json,
        body: jsonEncode({
          'session': session,
          'id': id,
          if (version != null) 'version': version,
        }),
        timeout: _long);
    if (r.statusCode != 200) throw _err('zip artifact', r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['path'] as String;
  }

  /// POST /zip — zip files or folders on the daemon; returns the zip's path.
  Future<String> zipFiles(String name, List<String> paths) async {
    final r = await _post(_uri('/zip'),
        headers: _json,
        body: jsonEncode({'name': name, 'paths': paths}),
        timeout: _long);
    if (r.statusCode != 200) throw _err('zip files', r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['path'] as String;
  }

  /// An absolute URL for a signed artifact link from [artifacts].
  Uri artifactUri(String signedPath) =>
      Uri.parse(baseUrl).replace(path: signedPath);

  /// The bytes behind a signed artifact link, for on-device PDF pages.
  Future<Uint8List> artifactBytes(String signedPath) async {
    final r = await _get(artifactUri(signedPath), timeout: _long);
    if (r.statusCode != 200) throw _err('read artifact', r);
    return r.bodyBytes;
  }

  /// The text behind a signed artifact link, for Source views and native
  /// renderers.
  Future<String> artifactText(String signedPath) async {
    final r = await _get(artifactUri(signedPath));
    if (r.statusCode != 200) throw _err('read artifact', r);
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  /// GET /canvas/link?ref=<canvas:...> — resolve canvas card metadata.
  Future<Map<String, dynamic>> canvasLink(String ref) async {
    final r = await _get(_uri('/canvas/link', {'ref': ref}));
    if (r.statusCode != 200) {
      throw CanvasHttpException(r.statusCode, _err('load canvas link', r));
    }
    final decoded = jsonDecode(r.body);
    if (decoded is! Map) {
      throw const CanvasHttpException(502, 'Invalid canvas link response');
    }
    return decoded.cast<String, dynamic>();
  }

  /// GET /canvas/frames/{id}/layout.json — element bounding boxes in logical px.
  Future<Map<String, dynamic>?> canvasFrameLayout(
    String frameId, {
    String? canvasId,
    int? rev,
  }) async {
    final extra = <String, String>{
      if (canvasId != null && canvasId.isNotEmpty) 'canvas_id': canvasId,
      if (rev != null) 'rev': '$rev',
    };
    final r = await _get(
      _uri(
        '/canvas/frames/${Uri.encodeComponent(frameId)}/layout.json',
        extra.isEmpty ? null : extra,
      ),
    );
    if (r.statusCode == 404 || r.statusCode == 410) return null;
    if (r.statusCode != 200) {
      throw CanvasHttpException(r.statusCode, _err('load canvas layout', r));
    }
    final decoded = jsonDecode(r.body);
    if (decoded is! Map) return null;
    return decoded.cast<String, dynamic>();
  }

  /// Resolves a canvas thumbnail path or URL against [baseUrl], rejecting
  /// cross-origin URLs and attaching [token] when not already signed.
  Uri canvasAssetUri(String thumbUrl, {int? rev}) {
    final base = Uri.parse(baseUrl);
    final resolved = base.resolve(thumbUrl);
    final sameOrigin = resolved.scheme == base.scheme &&
        resolved.host == base.host &&
        resolved.port == base.port;
    if (!sameOrigin) {
      throw const FormatException('Canvas asset URL must match daemon origin');
    }
    final params = Map<String, String>.from(resolved.queryParameters);
    if (!params.containsKey('token') &&
        !params.containsKey('sig') &&
        token.isNotEmpty) {
      params['token'] = token;
    }
    if (rev != null) {
      params['rev'] = '$rev';
    }
    return resolved.replace(queryParameters: params.isEmpty ? null : params);
  }

  /// Authenticated PNG thumbnail loader for canvas cards, reusing the same
  /// [TimedNetworkImage] pipeline as [artifactImage].
  ImageProvider canvasImage(String thumbUrl, {int? rev}) => TimedNetworkImage(
      canvasAssetUri(thumbUrl, rev: rev).toString(), _imageBytes);

  /// GET /memory/scopes — every memory repo on the machine.
  Future<List<MemoryScope>> memoryScopes() async {
    final r = await _get(_uri('/memory/scopes'));
    if (r.statusCode != 200) throw _err('list memory', r);
    _remember('memory-scopes', r.body);
    return (jsonDecode(r.body) as List)
        .map((e) => MemoryScope.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  List<MemoryScope>? cachedMemoryScopes() => _recall(
      'memory-scopes',
      (j) => (j as List)
          .map((e) => MemoryScope.fromJson(e as Map<String, dynamic>))
          .toList());

  /// GET /memory/file — one file of a memory repo, plus the repo's file list.
  Future<({String content, List<String> files})> memoryFile(String key,
      {String path = 'MEMORY.md'}) async {
    final r = await _get(_uri('/memory/file', {'key': key, 'path': path}));
    if (r.statusCode != 200) throw _err('read memory', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return (
      content: j['content'] as String? ?? '',
      files: ((j['files'] as List?) ?? const []).whereType<String>().toList(),
    );
  }

  /// GET /memory/history — newest commits of a memory repo.
  Future<List<MemoryCommit>> memoryHistory(String key, {int limit = 50}) async {
    final r =
        await _get(_uri('/memory/history', {'key': key, 'limit': '$limit'}));
    if (r.statusCode != 200) throw _err('load memory history', r);
    return (jsonDecode(r.body) as List)
        .map((e) => MemoryCommit.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> leadAutonomy() async {
    final r = await _get(_uri('/lead/autonomy'));
    if (r.statusCode != 200) throw _err('get Lead autonomy', r);
    _remember('lead-autonomy', r.body);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// POST /lead/autonomy: change any of on / round_minutes / quiet hours.
  Future<Map<String, dynamic>> leadSetAutonomy(
      Map<String, dynamic> changes) async {
    final r = await _post(_uri('/lead/autonomy'),
        headers: _json,
        body: jsonEncode({
          ...changes,
          'utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
        }));
    if (r.statusCode != 200) throw _err('set Lead autonomy', r);
    _remember('lead-autonomy', r.body);
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  /// POST /lead/open: open the dedicated Lead session.
  Future<String> leadOpen({String? profile}) async {
    final body = <String, dynamic>{};
    if (profile != null && profile.isNotEmpty) body['profile'] = profile;
    final r = await _post(_uri('/lead/open'),
        headers: _json, body: jsonEncode(body), timeout: _long);
    if (r.statusCode != 200) throw _err('open Lead', r);
    return (jsonDecode(r.body) as Map<String, dynamic>)['id'] as String;
  }

  /// GET /lead/overview: dashboard summary.
  Future<LeadOverview> leadOverview() async {
    final r = await _get(_uri('/lead/overview'));
    if (r.statusCode != 200) throw _err('load the Lead overview', r);
    _remember('lead-overview', r.body);
    return LeadOverview.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  void _remember(String name, String body,
          {Duration persistAfter = Duration.zero}) =>
      ResponseCache.instance
          .put('$baseUrl|$name', body, persistAfter: persistAfter);

  T? _recall<T>(String name, T Function(dynamic json) parse) {
    final body = ResponseCache.instance.get('$baseUrl|$name');
    if (body == null) return null;
    try {
      return parse(jsonDecode(body));
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? cachedLeadAutonomy() =>
      _recall('lead-autonomy', (j) => j as Map<String, dynamic>);

  List<CoordinationAgent>? cachedCoordinationAgents() => _recall(
      'agents',
      (j) => (j as List)
          .map((e) => CoordinationAgent.fromJson(e as Map<String, dynamic>))
          .toList());

  // ---- Coordination agents ----

  /// GET /agents — list specialized agent identities.
  Future<void> deleteAgent(String id) async {
    final r = await _delete(_uri('/agents/${Uri.encodeComponent(id)}'));
    if (r.statusCode != 200) {
      throw r.body.trim().isEmpty
          ? 'Couldn\'t delete agent (${r.statusCode})'
          : r.body.trim();
    }
  }

  Future<List<CoordinationAgent>> coordinationAgents() async {
    final r = await _get(_uri('/agents'));
    if (r.statusCode != 200) throw _err('list coordination agents', r);
    _remember('agents', r.body);
    final list = jsonDecode(r.body) as List;
    final agents = list
        .map((e) => CoordinationAgent.fromJson(e as Map<String, dynamic>))
        .toList();
    rememberAgentCharacters(agents.map((a) => (a.id, a.character)));
    phoneNeedsYou.value = agents.fold<int>(0, (n, a) => n + a.needsYouCount);
    return agents;
  }

  /// POST /agents/{id}/character: the agent's character ("01".."36"), or null for the default.
  Future<void> setAgentCharacter(String agentId, String? character) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/character'),
        headers: _json,
        body: jsonEncode({'character': character}));
    if (r.statusCode != 200) throw _err('set agent character', r);
    setRememberedAgentCharacter(agentId, character);
  }

  /// POST /agents/{id}/nickname — a short name shown instead of the name, or null to clear it.
  /// GET /agents/{id}/reach: which channels a message kind tries, in order.
  Future<AgentReach> agentReach(String agentId) async {
    final r = await _get(_uri('/agents/${Uri.encodeComponent(agentId)}/reach'));
    if (r.statusCode != 200) throw _err('load reach policy', r);
    return AgentReach.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// PUT /agents/{id}/reach with a partial `policy` and/or `channels`.
  Future<AgentReach> setAgentReach(String agentId,
      {Map<String, List<String>>? policy,
      Map<String, Map<String, bool>>? channels}) async {
    final r = await _put(_uri('/agents/${Uri.encodeComponent(agentId)}/reach'),
        headers: _json,
        body: jsonEncode({
          if (policy != null) 'policy': policy,
          if (channels != null) 'channels': channels,
        }));
    if (r.statusCode != 200) throw _err('save reach policy', r);
    return AgentReach.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /ambient/tuning: the listening device's attention profile.
  Future<AmbientTuning> ambientTuning() async {
    final r = await _get(_uri('/ambient/tuning'));
    if (r.statusCode != 200) throw _err('load attention profile', r);
    return AmbientTuning.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /ambient/tuning: pick a profile, standing or for [minutes].
  Future<AmbientTuning> setAmbientTuning(String profile, {int? minutes}) async {
    final r = await _post(_uri('/ambient/tuning'),
        headers: _json,
        body: jsonEncode(
            {'profile': profile, if (minutes != null) 'minutes': minutes}));
    if (r.statusCode != 200) throw _err('set attention profile', r);
    return AmbientTuning.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<void> setAgentNickname(String agentId, String? nickname) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/nickname'),
        headers: _json,
        body: jsonEncode({'nickname': nickname}));
    if (r.statusCode != 200) throw _err('set agent nickname', r);
  }

  /// POST /agents/{id}/profile — the profile the agent works on, or null to use
  /// whatever model the session it takes is already on.
  Future<void> setAgentProfile(String agentId, String? profile) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/profile'),
        headers: _json,
        body: jsonEncode({'profile': profile}));
    if (r.statusCode != 200) throw _err('set agent model', r);
  }

  /// POST /agents/{id}/desk-profile — keep the agent's desk on its own
  /// profile apart from its tasks, or null to share [setAgentProfile]'s again.
  Future<void> setAgentDeskProfile(String agentId, String? profile) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/desk-profile'),
        headers: _json,
        body: jsonEncode({'profile': profile}));
    if (r.statusCode != 200) throw _err('set desk model', r);
  }

  /// POST /agents/{id}/context — the agent's context ceiling before compaction.
  /// Null clears it back to the model's own window; the daemon refuses less
  /// than 16000.
  Future<void> setAgentContext(String agentId, int? maxContextTokens) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/context'),
        headers: _json,
        body: jsonEncode({
          'max_context_tokens':
              (maxContextTokens ?? 0) <= 0 ? null : maxContextTokens
        }));
    if (r.statusCode != 200) throw _err('set context length', r);
  }

  /// GET /agents/{id}/now: live agent snapshot, or null when unsupported.
  Future<AgentNow?> agentNow(String agentId) async {
    final r = await _get(_uri('/agents/${Uri.encodeComponent(agentId)}/now'));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw _err('load agent status', r);
    return AgentNow.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /agents/{id}/sessions/{sessionId}/release: free a held seat.
  Future<void> releaseAgentSeat(String agentId, String sessionId) async {
    final r = await _post(_uri(
        '/agents/${Uri.encodeComponent(agentId)}/sessions/${Uri.encodeComponent(sessionId)}/release'));
    if (r.statusCode != 200 && r.statusCode != 204) {
      throw _err('release session', r);
    }
  }

  /// POST /agents/{id}/status: pause or resume an agent (`active` | `paused`).
  Future<void> setAgentStatus(String agentId, String status) async {
    final r = await _post(
        _uri('/agents/${Uri.encodeComponent(agentId)}/status'),
        headers: _json,
        body: jsonEncode({'status': status}));
    if (r.statusCode != 200) throw _err('update agent status', r);
  }

  /// GET /wakes — every wake (schedules, one-offs, watches) and the limits.
  Future<WakeBook> wakeBook({String? owner, String? kind}) async {
    final r = await _get(_uri('/wakes', {
      if (owner != null && owner.isNotEmpty) 'owner': owner,
      if (kind != null) 'kind': kind,
    }));
    if (r.statusCode != 200) throw _err('list wakes', r);
    return WakeBook.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// The agents' wake policies with the daemon's limits.
  Future<WakeList> wakes() async {
    final r = await _get(_uri('/wakes', {'kind': 'every'}));
    if (r.statusCode != 200) throw _err('list wakes', r);
    return WakeList.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  Future<WakeSchedule?> _findWake(String owner, String? name) async {
    final book = await wakeBook(owner: owner, kind: 'every');
    for (final w in book.every) {
      if (w.owner == owner && w.name == name) return w;
    }
    return null;
  }

  /// The owner's wake called [name] (null for its default wake), or null.
  Future<WakeSchedule?> wake(String owner, {String? name}) =>
      _findWake(owner, name);

  /// Creates the owner's wake, or changes the keys in [body] on the one it has
  /// (POST /wakes, or PATCH /wakes/{id}); see [wakeBody].
  Future<WakeSchedule> setWake(String owner, Map<String, dynamic> body) async {
    final existing = await _findWake(owner, body['name'] as String?);
    final http.Response r;
    if (existing == null) {
      r = await _post(_uri('/wakes'),
          headers: _json, body: jsonEncode({'owner': owner, ...body}));
    } else {
      r = await _patch(_uri('/wakes/${Uri.encodeComponent(existing.id)}'),
          headers: _json, body: jsonEncode(body));
    }
    if (r.statusCode != 200) throw _err('save wake', r);
    _invalidateRecurring();
    return WakeSchedule.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// PATCH /wakes/{id}: pause, resume or edit a schedule; a watch takes only
  /// `enabled`.
  Future<void> patchWake(String id, Map<String, dynamic> body) async {
    final r = await _patch(_uri('/wakes/${Uri.encodeComponent(id)}'),
        headers: _json, body: jsonEncode(body));
    if (r.statusCode != 200) throw _err('update wake', r);
    _invalidateRecurring();
  }

  /// DELETE /wakes/{id}: removes a schedule or watch, cancels a one-off.
  Future<void> deleteWake(String id) async {
    final r = await _delete(_uri('/wakes/${Uri.encodeComponent(id)}'));
    if (r.statusCode != 200 && r.statusCode != 404) {
      throw _err('delete wake', r);
    }
    _invalidateRecurring();
  }

  /// Deletes the owner's wake called [name] (null for its default wake).
  Future<void> clearWake(String owner, {String? name}) async {
    final w = await _findWake(owner, name);
    if (w != null) await deleteWake(w.id);
  }

  /// GET /wakes/runs — recent wake runs, newest first.
  Future<List<WakeRun>> wakeRuns({String? owner, int limit = 10}) async {
    final r = await _get(_uri('/wakes/runs', {
      if (owner != null && owner.isNotEmpty) 'owner': owner,
      'limit': '$limit',
    }));
    if (r.statusCode != 200) throw _err('list wake runs', r);
    final body = jsonDecode(r.body) as Map<String, dynamic>;
    return [
      for (final e in (body['runs'] as List?) ?? const [])
        if (e is Map<String, dynamic>) WakeRun.fromJson(e)
    ];
  }

  /// The agent's watches: GET /wakes?kind=watch&owner=.
  Future<List<AgentWatch>> agentWatches(String agentId) async =>
      (await wakeBook(owner: agentId, kind: 'watch')).watches;

  /// Pauses or resumes a watch (PATCH /wakes/{id}).
  Future<AgentWatch> setAgentWatchEnabled(
      String agentId, String watchId, bool enabled) async {
    final r = await _patch(_uri('/wakes/${Uri.encodeComponent(watchId)}'),
        headers: _json, body: jsonEncode({'enabled': enabled}));
    if (r.statusCode != 200) throw _err('update agent watch', r);
    return AgentWatch.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// DELETE /wakes/{id}.
  Future<void> deleteAgentWatch(String agentId, String watchId) =>
      deleteWake(watchId);

  /// GET /wakes/{id}/runs: a watch's recent events.
  Future<List<AgentWatchEvent>> agentWatchEvents(String agentId, String watchId,
      {int limit = 20}) async {
    final r = await _get(_uri(
        '/wakes/${Uri.encodeComponent(watchId)}/runs', {'limit': '$limit'}));
    if (r.statusCode != 200) throw _err('list agent watch events', r);
    final body = jsonDecode(r.body) as Map<String, dynamic>;
    return [
      for (final e in (body['events'] as List?) ?? const [])
        if (e is Map<String, dynamic>) AgentWatchEvent.fromJson(e)
    ];
  }

  /// GET /wakes/{id}/script.
  Future<String> agentWatchScript(String agentId, String watchId) async {
    final r = await _get(_uri('/wakes/${Uri.encodeComponent(watchId)}/script'));
    if (r.statusCode != 200) throw _err('read agent watch script', r);
    final body = jsonDecode(r.body) as Map<String, dynamic>;
    return body['script'] as String? ?? '';
  }

  /// The board with paging, and the dispatches still waiting for a report.
  /// [outstanding] narrows to those dispatches.
  /// [group] is `task` or `folder`: one row per group, newest activity first.
  Future<BoardPage> agentBoardPage(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    bool outstanding = false,
    int limit = 50,
    String? group,
    String? correlationId,
    String? workspace,
  }) async {
    final query = <String, String>{
      'limit': '$limit',
      if (group != null) 'group': group,
      if (correlationId != null) 'correlation_id': correlationId,
      if (workspace != null) 'workspace': workspace,
      if (contains != null && contains.isNotEmpty) 'contains': contains,
      if (kind != null && kind.isNotEmpty) 'kind': kind,
      if (before != null) 'before': '$before',
      if (outstanding) 'outstanding': 'true',
    };
    final r = await _get(
        _uri('/agents/${Uri.encodeComponent(agentId)}/board', query));
    if (r.statusCode != 200) throw _err('load agent board', r);
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return BoardPage(
      ((j['entries'] as List?) ?? const [])
          .map((e) => BoardEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      ((j['awaiting'] as List?) ?? const []).map((e) => '$e').toList(),
    );
  }

  /// One task's running log across everyone who worked on it, newest first.
  Future<List<BoardEntry>> taskLog(String taskId, {int limit = 50}) async {
    final r = await _get(_uri(
        '/coordination/tasks/${Uri.encodeComponent(taskId)}/log',
        {'limit': '$limit'}));
    if (r.statusCode != 200) throw _err('load task log', r);
    return (jsonDecode(r.body) as List)
        .map((e) => BoardEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// GET /agents/{id}/inbox: what has reached this agent, newest first.
  /// [kind] is `offer`, `message` or `room`.
  Future<List<InboxEntry>> agentInbox(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    int limit = 50,
  }) async {
    final query = <String, String>{
      'limit': '$limit',
      if (contains != null && contains.isNotEmpty) 'contains': contains,
      if (kind != null && kind.isNotEmpty) 'kind': kind,
      if (before != null) 'before': '$before',
    };
    final r = await _get(
        _uri('/agents/${Uri.encodeComponent(agentId)}/inbox', query));
    if (r.statusCode != 200) throw _err('load agent inbox', r);
    final entries = (jsonDecode(r.body) as Map<String, dynamic>)['entries'];
    return ((entries as List?) ?? const [])
        .map((e) => InboxEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// POST /agents/build — ask the runtime to research and build an agent from one prompt.
  ///
  /// The build runs asynchronously. Returns its coordination task id so the UI
  /// can refresh the agent directory when registration actually completes.
  Future<String?> buildCoordinationAgent(String prompt,
      {String? nickname, String? character}) async {
    final r = await _post(
      _uri('/agents/build'),
      headers: _json,
      body: jsonEncode({
        'prompt': prompt,
        if (nickname != null && nickname.isNotEmpty) 'nickname': nickname,
        if (character != null) 'character': character,
      }),
    );
    if (r.statusCode != 202) throw _err('build coordination agent', r);
    return agentBuildTaskId(r.body);
  }

  /// POST /coordination/direct/messages — send a direct message to an agent.
  ///
  /// A conversation, not a command: it never creates a task or authorises a
  /// workspace change. The daemon accepts it durably and wakes the recipient, so
  /// [idempotencyKey] makes a retry safe.
  ///
  /// Pass [originSession] when the message is asked FROM a session. It is
  /// recorded on the event, and the recipient's reply is routed back to that
  /// session — which is where the human is reading and where the exchange is
  /// kept.
  Future<CoordinationEvent> sendAgentMessage({
    required String toAgentId,
    required String body,
    String fromKind = 'human',
    String fromId = 'local',
    String? idempotencyKey,
    String? originSession,
    String? replyTo,
    String? reaction,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    final payload = <String, dynamic>{
      'from_kind': fromKind,
      'from_id': fromId,
      'to_kind': 'agent',
      'to_id': toAgentId,
      'body': body,
      if (attachments.isNotEmpty)
        'meta': [for (final a in attachments) a.toSend()],
    };
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      payload['idempotency_key'] = idempotencyKey;
    }
    if (originSession != null && originSession.isNotEmpty) {
      payload['origin_session'] = originSession;
    }
    if (replyTo != null && replyTo.isNotEmpty) {
      payload['reply_to'] = replyTo;
    }
    if (reaction != null && reaction.isNotEmpty) {
      payload['reaction'] = reaction;
      if (remove) payload['remove'] = true;
    }
    final r = await _post(
      _uri('/coordination/direct/messages'),
      headers: _json,
      body: jsonEncode(payload),
    );
    if (r.statusCode != 202 && r.statusCode != 200) {
      throw _err('send agent message', r);
    }
    return CoordinationEvent.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /coordination/direct/answer — answer a question an agent relayed
  /// into the thread. Returns the human answer event's id. Throws
  /// [QuestionAnswerConflict] on 409 (the session stopped waiting).
  Future<String> answerAgentQuestion({
    required String session,
    required String questionEventId,
    required String text,
    required Map<String, dynamic> answers,
  }) async {
    final r = await _post(
      _uri('/coordination/direct/answer'),
      headers: _json,
      body: jsonEncode({
        'session': session,
        'question_event_id': questionEventId,
        'text': text,
        'answers': answers,
      }),
    );
    if (r.statusCode == 409) {
      throw QuestionAnswerConflict(DaemonClient.errorDetail(r.body));
    }
    if (r.statusCode != 200) throw _err('answer agent question', r);
    final j = jsonDecode(r.body);
    return j is Map ? '${j['event_id'] ?? ''}' : '';
  }

  /// GET /coordination/direct/messages — one page of a direct conversation.
  ///
  /// The thread is derived from the pair server-side, so a client never needs to
  /// know or remember a thread id.
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async {
    final r = await _get(_uri('/coordination/direct/messages', {
      'actor_kind': actorKind,
      'actor_id': actorId,
      'peer_kind': peerId == 'local' ? 'human' : 'agent',
      'peer_id': peerId,
      'after_sequence': '$afterSequence',
      if (beforeSequence != null) 'before_sequence': '$beforeSequence',
      if (latest) 'latest': 'true',
      'limit': '$limit',
    }));
    if (r.statusCode != 200) throw _err('read agent thread', r);
    return DirectThreadPage.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /coordination/direct/messages — events only, for older callers.
  Future<List<CoordinationEvent>> agentThread({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int limit = 100,
  }) async =>
      (await agentThreadPage(
        peerId: peerId,
        actorKind: actorKind,
        actorId: actorId,
        afterSequence: afterSequence,
        limit: limit,
      ))
          .events;

  /// GET /coordination/direct/threads — conversations with unread counts.
  Future<List<DirectThreadSummary>> directThreads({
    String actorKind = 'human',
    String actorId = 'local',
  }) async {
    final r = await _get(_uri('/coordination/direct/threads', {
      'actor_kind': actorKind,
      'actor_id': actorId,
    }));
    if (r.statusCode != 200) throw _err('list direct threads', r);
    final list = jsonDecode(r.body) as List;
    return list
        .map((e) => DirectThreadSummary.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// POST /coordination/direct/read — mark a conversation read.
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {
    final r = await _post(
      _uri('/coordination/direct/read'),
      headers: _json,
      body: jsonEncode({
        'actor_kind': actorKind,
        'actor_id': actorId,
        'peer_kind': peerId == 'local' ? 'human' : 'agent',
        'peer_id': peerId,
      }),
    );
    if (r.statusCode != 200) throw _err('mark thread read', r);
  }

  /// Acknowledge only what this device has actually displayed. Use the
  /// dedicated route; an old daemon's unbounded read route is not a fallback.
  Future<void> markAgentThreadReadThrough({
    required String peerId,
    required int sequence,
    required String eventId,
  }) async {
    final r = await _post(
      _uri('/coordination/direct/read-through'),
      headers: _json,
      body: jsonEncode({
        'actor_kind': 'human',
        'actor_id': 'local',
        'peer_kind': peerId == 'local' ? 'human' : 'agent',
        'peer_id': peerId,
        'through_sequence': sequence,
        'through_event_id': eventId,
      }),
    );
    if (r.statusCode != 200) throw _err('mark visible messages read', r);
  }

  /// POST /coordination/messages/{eventId}/unsend — the user withdraws a
  /// group post or direct message within 30 minutes of posting.
  Future<UnsendResult> unsendMessage(String eventId, {String? threadId}) async {
    final http.Response r;
    try {
      r = await _post(
        _uri('/coordination/messages/${Uri.encodeComponent(eventId)}/unsend'),
        headers: _json,
        body: jsonEncode({
          if (threadId != null && threadId.isNotEmpty) 'thread_id': threadId,
        }),
      );
    } catch (e) {
      throw UnsendFailure('network', detail: '$e');
    }
    if (r.statusCode != 200) {
      var code = '';
      try {
        final j = jsonDecode(r.body);
        if (j is Map && j['code'] is String) code = j['code'] as String;
      } catch (_) {}
      throw UnsendFailure(code,
          status: r.statusCode, detail: errorDetail(r.body));
    }
    final j = jsonDecode(r.body);
    if (j is! Map) return const UnsendResult();
    final event = j['event'];
    return UnsendResult(
      event: event is Map
          ? CoordinationEvent.fromJson(event.cast<String, dynamic>())
          : null,
      revokedNotifications: notificationIdList(j['revoked_notifications']),
    );
  }

  /// GET /coordination/threads/{threadId}/events — cursor-paged board events.
  Future<List<CoordinationEvent>> coordinationEvents(
    String threadId, {
    int afterSequence = 0,
    int limit = 100,
  }) async {
    final r = await _get(_uri(
      '/coordination/threads/${Uri.encodeComponent(threadId)}/events',
      {'after_sequence': '$afterSequence', 'limit': '$limit'},
    ));
    if (r.statusCode != 200) throw _err('list coordination events', r);
    final list = jsonDecode(r.body) as List;
    return list
        .map((e) => CoordinationEvent.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// POST /coordination/threads/{threadId}/messages — append a board message.
  Future<CoordinationEvent> postCoordinationMessage(
    String threadId, {
    required String actorKind,
    required String actorId,
    required String body,
    String? idempotencyKey,
    List<String> to = const [],
    List<MessageAttachment> attachments = const [],
  }) async {
    final payload = <String, dynamic>{
      'actor_kind': actorKind,
      'actor_id': actorId,
      'body': body,
      if (to.isNotEmpty) 'to': to,
      if (attachments.isNotEmpty)
        'meta': [for (final a in attachments) a.toSend()],
    };
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      payload['idempotency_key'] = idempotencyKey;
    }
    final r = await _post(
      _uri('/coordination/threads/${Uri.encodeComponent(threadId)}/messages'),
      headers: _json,
      body: jsonEncode(payload),
    );
    if (r.statusCode != 200) throw _err('post coordination message', r);
    return CoordinationEvent.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /groups — the active group chats the local user belongs to.
  /// Newer daemons omit archived rooms here; filter again because the deployed
  /// older daemon can still return them.
  Future<List<GroupSummary>> groups() async {
    final r = await _get(_uri('/groups'));
    if (r.statusCode != 200) throw _err('list groups', r);
    final list = jsonDecode(r.body);
    return visibleGroups([
      if (list is List)
        for (final e in list)
          if (e is Map) GroupSummary.fromJson(Map<String, dynamic>.from(e))
    ]);
  }

  /// GET /groups with archived rooms included for explicit deep-link/Rejoin
  /// lookups. Normal lists must call [groups] instead.
  Future<List<GroupSummary>> groupsIncludingArchived() async {
    final r = await _get(_uri('/groups', {'include_archived': 'true'}));
    if (r.statusCode != 200) throw _err('list groups', r);
    final list = jsonDecode(r.body);
    return [
      if (list is List)
        for (final e in list)
          if (e is Map) GroupSummary.fromJson(Map<String, dynamic>.from(e))
    ];
  }

  /// POST /groups — create a group chat. [members] are agent ids; the local
  /// human is implied.
  Future<GroupSummary> createGroup({
    required String title,
    required List<String> members,
    String? lead,
  }) async {
    final r = await _post(
      _uri('/groups'),
      headers: _json,
      body: jsonEncode({
        'title': title,
        'members': members,
        if (lead != null && lead.isNotEmpty) 'lead': lead,
      }),
    );
    if (r.statusCode != 200 && r.statusCode != 201) {
      throw _err('create group', r);
    }
    return GroupSummary.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// PUT /groups/{id} — rename, change the lead, or add/remove members.
  Future<GroupSummary> updateGroup(
    String id, {
    String? title,
    String? lead,
    List<String>? addMembers,
    List<String>? removeMembers,
  }) async {
    final r = await _put(
      _uri('/groups/${Uri.encodeComponent(id)}'),
      headers: _json,
      body: jsonEncode({
        if (title != null) 'title': title,
        if (lead != null) 'lead': lead,
        if (addMembers != null && addMembers.isNotEmpty)
          'add_members': addMembers,
        if (removeMembers != null && removeMembers.isNotEmpty)
          'remove_members': removeMembers,
      }),
    );
    if (r.statusCode != 200) throw _err('update group', r);
    return GroupSummary.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// DELETE /groups/{id} — delete the group and its posts.
  Future<void> deleteGroup(String id) async {
    final r = await _delete(_uri('/groups/${Uri.encodeComponent(id)}'));
    if (r.statusCode != 200) throw _err('delete group', r);
  }

  /// GET /groups/{id}/events — one page of a group's event thread.
  Future<List<CoordinationEvent>> groupEvents(
    String id, {
    int after = 0,
    int limit = 100,
  }) async {
    final r = await _get(_uri('/groups/${Uri.encodeComponent(id)}/events', {
      'after': '$after',
      'limit': '$limit',
    }));
    if (r.statusCode != 200) throw _err('read group events', r);
    final list = jsonDecode(r.body);
    return [
      if (list is List)
        for (final e in list)
          if (e is Map) CoordinationEvent.fromJson(Map<String, dynamic>.from(e))
    ];
  }

  /// Every event in a group, oldest first. The daemon pages from the oldest
  /// event and marks read only up to each page, so read until a short page.
  Future<List<CoordinationEvent>> groupEventsAll(String id) async {
    const page = 500;
    final out = <CoordinationEvent>[];
    var after = 0;
    while (true) {
      final batch = await groupEvents(id, after: after, limit: page);
      out.addAll(batch);
      if (batch.length < page || batch.last.sequence <= after) return out;
      after = batch.last.sequence;
    }
  }

  /// POST /groups/{id}/post — append a message to a group thread.
  ///
  /// [mentions] carries the `@id` tokens the sender addressed; `everyone`
  /// addresses the whole group. Reuse [idempotencyKey] only when retrying the
  /// same send after a failed or lost response.
  Future<CoordinationEvent> postGroup(
    String id, {
    required String body,
    List<String>? mentions,
    String? inReplyTo,
    String? reaction,
    String? idempotencyKey,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    final r = await _post(
      _uri('/groups/${Uri.encodeComponent(id)}/post'),
      headers: _json,
      body: jsonEncode({
        'body': body,
        if (attachments.isNotEmpty)
          'meta': [for (final a in attachments) a.toSend()],
        if (mentions != null && mentions.isNotEmpty) 'mentions': mentions,
        if (inReplyTo != null && inReplyTo.isNotEmpty) 'in_reply_to': inReplyTo,
        if (reaction != null && reaction.isNotEmpty) 'reaction': reaction,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotency_key': idempotencyKey,
        if (remove) 'remove': true,
      }),
    );
    if (r.statusCode != 200 && r.statusCode != 201 && r.statusCode != 202) {
      throw _err('post group message', r);
    }
    return CoordinationEvent.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /loose-ends — tracked open threads, newest attention first.
  Future<OpenThreadPage> openThreads({
    String? owner,
    String? threadId,
    String? state,
    String? cursor,
    int? limit,
  }) async {
    final r = await _get(_uri('/loose-ends', {
      if (owner != null && owner.isNotEmpty) 'owner': owner,
      if (threadId != null && threadId.isNotEmpty) 'thread_id': threadId,
      if (state != null && state.isNotEmpty) 'state': state,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      if (limit != null) 'limit': '$limit',
    }));
    if (r.statusCode != 200) throw _err('list open threads', r);
    return OpenThreadPage.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Fetch the current record for a chase card without paging unrelated work.
  /// Older daemons may ignore the ID filter; never use another record's state.
  Future<OpenThread?> openThreadById(String id) async {
    final r = await _get(_uri('/loose-ends', {'id': id, 'limit': '1'}));
    if (r.statusCode != 200) throw _err('read follow-up', r);
    final page =
        OpenThreadPage.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    return page.items.where((item) => item.id == id).firstOrNull;
  }

  /// POST /loose-ends — track a message as an open thread.
  Future<OpenThread> trackOpenThread(String messageId,
      {String? title, String? owner, String? requestKey}) async {
    final r = await _post(_uri('/loose-ends'),
        headers: _json,
        body: jsonEncode(trackBody(messageId,
            title: title, owner: owner, requestKey: requestKey)));
    if (r.statusCode != 200) {
      final detail = errorDetail(r.body);
      throw OpenThreadError(
          r.statusCode, detail.isEmpty ? 'HTTP ${r.statusCode}' : detail,
          owners: r.statusCode == 400
              ? OpenThreadError.ownersIn(detail)
              : const []);
    }
    return OpenThread.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /loose-ends/{id} — do, later, drop, revive or edit. A 409 throws
  /// [OpenThreadConflict] carrying the refreshed item.
  Future<OpenThread> decideOpenThread(
    String id, {
    required String action,
    required int version,
    required int cycle,
    required String requestKey,
    String? askedMessage,
    String? threadId,
    int? postedVersion,
    String? until,
    String? title,
    String? detail,
    String? reason,
  }) async {
    final r = await _post(_uri('/loose-ends/${Uri.encodeComponent(id)}'),
        headers: _json,
        body: jsonEncode(decideBody(action,
            version: version,
            cycle: cycle,
            requestKey: requestKey,
            askedMessage: askedMessage,
            threadId: threadId,
            postedVersion: postedVersion,
            until: until,
            title: title,
            detail: detail,
            reason: reason)));
    if (r.statusCode == 409) {
      OpenThread? item;
      try {
        final j = jsonDecode(r.body);
        if (j is Map && j['item'] is Map) {
          item =
              OpenThread.fromJson(Map<String, dynamic>.from(j['item'] as Map));
        }
      } catch (_) {}
      throw OpenThreadConflict(errorDetail(r.body), item);
    }
    if (r.statusCode != 200) throw _err('update open thread', r);
    return OpenThread.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /coordination/tasks/{id} — one task.
  Future<TaskItem> getTask(String id) async {
    final r =
        await _get(_uri('/coordination/tasks/${Uri.encodeComponent(id)}'));
    if (r.statusCode != 200) throw _err('get task', r);
    return TaskItem.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// GET /coordination/tasks — the board, ordered by priority then age.
  Future<List<TaskItem>> tasks({
    String? status,
    String? agentId,
    int? limit,
  }) async {
    const page = 500;
    final out = <TaskItem>[];
    while (true) {
      final size = limit == null ? page : (limit - out.length).clamp(1, page);
      final query = <String, String>{'limit': '$size', 'view': 'summary'};
      if (status != null && status.isNotEmpty) query['status'] = status;
      if (agentId != null && agentId.isNotEmpty) query['agent_id'] = agentId;
      if (out.isNotEmpty) {
        query['after_priority'] = '${out.last.priority}';
        query['after_created'] = out.last.createdAt;
        query['after_id'] = out.last.id;
      }
      final r = await _get(_uri('/coordination/tasks', query));
      if (r.statusCode != 200) throw _err('list tasks', r);
      final list = (jsonDecode(r.body) as List)
          .map((e) => TaskItem.fromJson(e as Map<String, dynamic>))
          .toList();
      out.addAll(list);
      if (list.length < size || (limit != null && out.length >= limit)) {
        return out;
      }
    }
  }

  /// The [limit] most recently updated tasks in one [status].
  Future<List<TaskItem>> recentTasks(
      {required String status, required int limit}) async {
    final out = <TaskItem>[];
    while (out.length < limit) {
      final size = (limit - out.length).clamp(1, 500);
      final r = await _get(_uri('/coordination/tasks', {
        'limit': '$size',
        'view': 'summary',
        'order': 'recent',
        'offset': '${out.length}',
        'status': status,
      }));
      if (r.statusCode != 200) throw _err('list tasks', r);
      final list = (jsonDecode(r.body) as List)
          .map((e) => TaskItem.fromJson(e as Map<String, dynamic>))
          .toList();
      out.addAll(list);
      if (list.length < size) break;
    }
    return out;
  }

  /// POST /coordination/tasks.
  ///
  /// [sessionId] is the session that should do the work. It is REQUIRED by the
  /// daemon: a task with no target can never be dispatched, so it would sit on
  /// the board forever instead of running.
  Future<TaskItem> createTask({
    required String title,
    required String sessionId,
    String description = '',
    int priority = 0,
  }) async {
    final r = await _post(
      _uri('/coordination/tasks'),
      headers: _json,
      body: jsonEncode({
        'title': title,
        'description': description,
        'session_id': sessionId,
        'priority': priority,
      }),
    );
    if (r.statusCode != 201) throw _err('create task', r);
    return TaskItem.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /coordination/tasks/{id}/status — move between board columns.
  Future<TaskItem> setTaskStatus(String id, TaskStatus status) async {
    final r = await _post(
      _uri('/coordination/tasks/${Uri.encodeComponent(id)}/status'),
      headers: _json,
      body: jsonEncode({'status': status.wire}),
    );
    if (r.statusCode != 200) throw _err('set task status', r);
    return TaskItem.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /coordination/tasks/{id}/verdict — approve or send back a task in review.
  Future<TaskStatus> submitTaskVerdict(
    String taskId,
    String verdict, [
    List<String> findings = const [],
    int? checklistRevision,
  ]) async {
    final r = await _post(
      _uri('/coordination/tasks/${Uri.encodeComponent(taskId)}/verdict'),
      headers: _json,
      body: jsonEncode({
        'verdict': verdict,
        'findings': findings,
        if (checklistRevision != null) 'checklist_revision': checklistRevision,
      }),
    );
    if (r.statusCode == 409) {
      throw TaskVerdictConflict(DaemonClient.errorDetail(r.body));
    }
    if (r.statusCode != 200) throw _err('submit task verdict', r);
    final j = jsonDecode(r.body);
    final raw = j is Map ? j['status'] as String? : (j is String ? j : null);
    return TaskStatus.parse(raw);
  }

  /// GET /coordination/tasks/{id}/links — edges in BOTH directions, plus the
  /// blockers resolved from the reverse edge.
  Future<TaskLinks> taskLinks(String id) async {
    final r = await _get(
        _uri('/coordination/tasks/${Uri.encodeComponent(id)}/links'));
    if (r.statusCode != 200) throw _err('load task links', r);
    return TaskLinks.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// POST /coordination/tasks/{id}/links — `blocks` by default.
  Future<void> linkTasks(
    String fromId,
    String toId, {
    TaskLinkKind kind = TaskLinkKind.blocks,
  }) async {
    final r = await _post(
      _uri('/coordination/tasks/${Uri.encodeComponent(fromId)}/links'),
      headers: _json,
      body: jsonEncode({'to_task_id': toId, 'kind': kind.wire}),
    );
    if (r.statusCode != 201) throw _err('link tasks', r);
  }

  /// GET /coordination/tasks/{id}/agents — the roster, active members first.
  Future<List<TaskAgent>> taskAgents(String id) async {
    final r = await _get(
        _uri('/coordination/tasks/${Uri.encodeComponent(id)}/agents'));
    if (r.statusCode != 200) throw _err('load task agents', r);
    final list = jsonDecode(r.body) as List;
    return list
        .map((e) => TaskAgent.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// GET /coordination/tasks/{id}/turns — who held the turn, oldest first.
  Future<List<TaskTurn>> taskTurns(String id) async {
    final r = await _get(
        _uri('/coordination/tasks/${Uri.encodeComponent(id)}/turns'));
    if (r.statusCode != 200) throw _err('load task turns', r);
    final list = jsonDecode(r.body) as List;
    return list
        .map((e) => TaskTurn.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// POST /coordination/tasks/{id}/agents — also joins the task's message room.
  Future<void> addTaskAgent(String id, String agentId,
      {String role = ''}) async {
    final r = await _post(
      _uri('/coordination/tasks/${Uri.encodeComponent(id)}/agents'),
      headers: _json,
      body: jsonEncode({'agent_id': agentId, 'role': role}),
    );
    if (r.statusCode != 204) throw _err('add task agent', r);
  }

  Future<void> transferTaskLease(
      String id, String agentId, String toAgentId) async {
    final r = await _post(
      _uri(
          '/coordination/tasks/${Uri.encodeComponent(id)}/agents/${Uri.encodeComponent(agentId)}/lease'),
      headers: _json,
      body: jsonEncode({'to_agent_id': toAgentId}),
    );
    if (r.statusCode != 204) throw _err('transfer task lease', r);
  }

  // ---- Recurring jobs (schedules on /wakes) ----

  /// GET /wakes?kind=every: the recurring wakes, as the session pane, notch and
  /// board read them.
  Future<List<RecurringJob>> recurringJobs() async {
    if (_recurringCache != null) return [..._recurringCache!];
    if (_recurringInFlight != null) return _recurringInFlight!;
    final pending = () async {
      final generation = _recurringGeneration;
      final r = await _get(_uri('/wakes', {'kind': 'every'}));
      if (r.statusCode != 200) throw _err('list recurring jobs', r);
      final list = [
        for (final e in (jsonDecode(r.body) as Map)['wakes'] as List)
          if (e is Map<String, dynamic>) RecurringJob.fromJson(e)
      ];
      if (generation == _recurringGeneration) _recurringCache = list;
      return [...list];
    }();
    _recurringInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_recurringInFlight, pending)) _recurringInFlight = null;
    }
  }

  /// POST /wakes — schedule a poke for [sessionId] (a session or Mission
  /// Control). [schedule] is `every 5m|1h|1d` or `daily HH:MM`.
  Future<RecurringJob> createRecurring({
    required String title,
    required String sessionId,
    String prompt = '',
    required String schedule,
  }) async {
    final body = <String, dynamic>{
      'owner': sessionId,
      'title': title,
      'brief': prompt,
      'schedule': schedule,
    };
    final r =
        await _post(_uri('/wakes'), headers: _json, body: jsonEncode(body));
    if (r.statusCode != 200) throw _err('create recurring job', r);
    _invalidateRecurring();
    return RecurringJob.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// PATCH /wakes/{id} — update title/brief/plan/schedule/enabled (pause = enabled:false).
  Future<RecurringJob> updateRecurring(
    String id, {
    String? title,
    String? prompt,
    String? schedule,
    bool? enabled,
  }) async {
    final body = <String, dynamic>{};
    if (title != null) body['title'] = title;
    if (prompt != null) body['brief'] = prompt;
    if (schedule != null) body['schedule'] = schedule;
    if (enabled != null) body['enabled'] = enabled;
    final r = await _patch(_uri('/wakes/${Uri.encodeComponent(id)}'),
        headers: _json, body: jsonEncode(body));
    if (r.statusCode != 200) throw _err('update recurring job', r);
    _invalidateRecurring();
    return RecurringJob.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// DELETE /wakes/{id}.
  Future<void> deleteRecurring(String id) async {
    final r = await _delete(_uri('/wakes/${Uri.encodeComponent(id)}'));
    if (r.statusCode != 200) throw _err('delete recurring job', r);
    _invalidateRecurring();
  }

  /// Canvas endpoints (`/canvas`, thumbnails, layout rects, hit, pins, ops, revert).
  /// Every call takes an optional [canvasId]; without it the daemon uses the
  /// workspace canvas.
  /// The canvas id also rides in the JSON body: the service reads it there.
  static Map<String, dynamic> _canvasBody(
          Map<String, dynamic> body, String? canvasId) =>
      {
        ...body,
        if (canvasId != null && canvasId.isNotEmpty) 'canvas_id': canvasId,
      };

  static Map<String, String>? _canvasQuery(String? canvasId,
      [Map<String, String> extra = const {}]) {
    final q = <String, String>{
      if (canvasId != null && canvasId.isNotEmpty) 'canvas_id': canvasId,
      ...extra,
    };
    return q.isEmpty ? null : q;
  }

  /// POST /canvases {title}: creates a canvas, returns `{canvas_id, title}`.
  Future<Map<String, dynamic>> postCanvas(String title) async {
    final r = await _post(
      _uri('/canvases'),
      headers: _json,
      body: jsonEncode({'title': title}),
    );
    if (r.statusCode != 200 && r.statusCode != 201) {
      throw CanvasHttpException(r.statusCode, _err('create canvas', r));
    }
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
  }

  Future<Map<String, dynamic>> getCanvas({String? canvasId}) async {
    // lite=1 drops each frame's inlined html; an older daemon ignores it.
    final r = await _get(_uri('/canvas', _canvasQuery(canvasId, {'lite': '1'})),
        timeout: const Duration(seconds: 60));
    if (r.statusCode != 200) throw _err('load canvas', r);
    return decodeCanvasBody(r.body);
  }

  Uri canvasThumbUri(String frameId, double scale,
          {int? rev, String? canvasId}) =>
      _uri(
        '/canvas/frames/${Uri.encodeComponent(frameId)}/thumb.png',
        _canvasQuery(canvasId, {
          'scale': scale.toString(),
          if (rev != null) 'rev': '$rev',
        }),
      );

  Future<Uint8List> getCanvasThumbPng(String frameId, double scale,
          {int? rev, String? canvasId}) =>
      _imageBytes(canvasThumbUri(frameId, scale, rev: rev, canvasId: canvasId));

  Future<Object?> getCanvasLayout(String frameId,
      {int? rev, String? canvasId}) async {
    final r = await _get(_uri(
      '/canvas/frames/${Uri.encodeComponent(frameId)}/layout.json',
      _canvasQuery(canvasId, {if (rev != null) 'rev': '$rev'}),
    ));
    if (r.statusCode != 200) throw _err('load canvas layout', r);
    return jsonDecode(r.body);
  }

  Future<Map<String, dynamic>> postCanvasHit(String frameId, double x, double y,
      {String? canvasId}) async {
    final r = await _post(
      _uri('/canvas/hit', _canvasQuery(canvasId)),
      headers: _json,
      body: jsonEncode(
          _canvasBody({'frame_id': frameId, 'x': x, 'y': y}, canvasId)),
    );
    if (r.statusCode != 200) throw _err('hit test canvas', r);
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
  }

  Future<Object?> getCanvasPins({String? canvasId}) async {
    final r = await _get(_uri('/canvas/pins', _canvasQuery(canvasId)));
    if (r.statusCode != 200) throw _err('load canvas pins', r);
    return jsonDecode(r.body);
  }

  Future<Map<String, dynamic>> postCanvasPin(Map<String, dynamic> body,
      {String? canvasId}) async {
    final r = await _post(
      _uri('/canvas/pins', _canvasQuery(canvasId)),
      headers: _json,
      body: jsonEncode(_canvasBody(body, canvasId)),
    );
    if (r.statusCode != 200 && r.statusCode != 201) {
      throw _err('create canvas pin', r);
    }
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
  }

  Future<Map<String, dynamic>> patchCanvasPin(
      String id, Map<String, dynamic> body,
      {String? canvasId}) async {
    final r = await _patch(
      _uri('/canvas/pins/${Uri.encodeComponent(id)}', _canvasQuery(canvasId)),
      headers: _json,
      body: jsonEncode(_canvasBody(body, canvasId)),
    );
    if (r.statusCode != 200) throw _err('update canvas pin', r);
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
  }

  Future<Object?> getCanvasOps({int since = 0, String? canvasId}) async {
    final r = await _get(
        _uri('/canvas/ops', _canvasQuery(canvasId, {'since': '$since'})));
    if (r.statusCode != 200) throw _err('load canvas ops', r);
    return jsonDecode(r.body);
  }

  Future<Map<String, dynamic>> postCanvasRevert(String batchId,
      {String? canvasId}) async {
    final r = await _post(
      _uri('/canvas/revert', _canvasQuery(canvasId)),
      headers: _json,
      body: jsonEncode(_canvasBody({'batch_id': batchId}, canvasId)),
    );
    if (r.statusCode != 200) throw _err('revert canvas batch', r);
    final d = jsonDecode(r.body);
    return d is Map ? d.cast<String, dynamic>() : const <String, dynamic>{};
  }

  String _err(String what, http.Response r) {
    final detail = errorDetail(r.body);
    return 'Failed to $what (HTTP ${r.statusCode})${detail.isNotEmpty ? ': $detail' : ''}';
  }

  /// The daemon's `{"error": "..."}` message, or the raw body if it is not JSON.
  static String errorDetail(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map && j['error'] is String) return j['error'] as String;
    } catch (_) {}
    return body.trim();
  }
}

class AgentNow {
  const AgentNow({
    required this.agentId,
    this.presence,
    this.currentTask,
    this.sessions = const [],
    this.counts = const AgentNowCounts(),
    this.board = const [],
  });

  final String agentId;
  final AgentNowPresence? presence;
  final AgentNowTask? currentTask;
  final List<AgentNowSession> sessions;
  final AgentNowCounts counts;
  final List<AgentNowBoardRow> board;

  factory AgentNow.fromJson(Map<String, dynamic> j) => AgentNow(
        agentId: j['agent_id'] as String? ?? '',
        presence: j['presence'] is Map
            ? AgentNowPresence.fromJson(
                Map<String, dynamic>.from(j['presence'] as Map))
            : null,
        currentTask: j['current_task'] is Map
            ? AgentNowTask.fromJson(
                Map<String, dynamic>.from(j['current_task'] as Map))
            : null,
        sessions: ((j['sessions'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => AgentNowSession.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        counts: j['counts'] is Map
            ? AgentNowCounts.fromJson(
                Map<String, dynamic>.from(j['counts'] as Map))
            : const AgentNowCounts(),
        board: ((j['board'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => AgentNowBoardRow.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class AgentNowPresence {
  const AgentNowPresence({
    required this.state,
    required this.detail,
    required this.since,
    required this.session,
  });

  final String state;
  final String detail;
  final String since;
  final String session;

  factory AgentNowPresence.fromJson(Map<String, dynamic> j) => AgentNowPresence(
        state: j['state'] as String? ?? '',
        detail: j['detail'] as String? ?? '',
        since: j['since'] as String? ?? '',
        session: j['session'] as String? ?? '',
      );
}

class AgentNowTask {
  const AgentNowTask({
    required this.id,
    required this.title,
    required this.status,
    required this.step,
    required this.since,
    required this.verifyMode,
  });

  final String id;
  final String title;
  final String status;
  final String step;
  final String since;
  final String verifyMode;

  factory AgentNowTask.fromJson(Map<String, dynamic> j) => AgentNowTask(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        status: j['status'] as String? ?? '',
        step: j['step'] as String? ?? '',
        since: j['since'] as String? ?? '',
        verifyMode: j['verify_mode'] as String? ?? '',
      );
}

class AgentNowSession {
  const AgentNowSession({
    required this.session,
    required this.taskId,
    required this.taskTitle,
    required this.taskStatus,
    required this.holder,
    required this.since,
    required this.lastProgressAt,
    required this.stale,
  });

  final String session;
  final String taskId;
  final String taskTitle;
  final String taskStatus;
  final bool holder;
  final String since;
  final String lastProgressAt;
  final bool stale;

  factory AgentNowSession.fromJson(Map<String, dynamic> j) => AgentNowSession(
        session: j['session'] as String? ?? '',
        taskId: j['task_id'] as String? ?? '',
        taskTitle: j['task_title'] as String? ?? '',
        taskStatus: j['task_status'] as String? ?? '',
        holder: j['holder'] as bool? ?? false,
        since: j['since'] as String? ?? '',
        lastProgressAt: j['last_progress_at'] as String? ?? '',
        stale: j['stale'] as bool? ?? false,
      );
}

class AgentNowCounts {
  const AgentNowCounts({
    this.openTasks = 0,
    this.inReview = 0,
    this.inboxUnread = 0,
    this.sessions = 0,
  });

  final int openTasks;
  final int inReview;
  final int inboxUnread;
  final int sessions;

  factory AgentNowCounts.fromJson(Map<String, dynamic> j) => AgentNowCounts(
        openTasks: (j['open_tasks'] as num?)?.toInt() ?? 0,
        inReview: (j['in_review'] as num?)?.toInt() ?? 0,
        inboxUnread: (j['inbox_unread'] as num?)?.toInt() ?? 0,
        sessions: (j['sessions'] as num?)?.toInt() ?? 0,
      );
}

class AgentNowBoardRow {
  const AgentNowBoardRow({required this.at, required this.summary});

  final String at;
  final String summary;

  factory AgentNowBoardRow.fromJson(Map<String, dynamic> j) => AgentNowBoardRow(
        at: j['at'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
      );
}

/// HTTP error from a canvas endpoint preserving its status code so callers can
/// distinguish unreachable/5xx errors from 4xx unavailable frames.
class CanvasHttpException implements Exception, PlainlySaid {
  const CanvasHttpException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

/// A network image fetched through the client, so a stalled download times
/// out into an error instead of loading forever.
class TimedNetworkImage extends ImageProvider<TimedNetworkImage> {
  const TimedNetworkImage(this.url, this._fetch);

  final String url;
  final Future<Uint8List> Function(Uri uri) _fetch;

  @override
  Future<TimedNetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
          TimedNetworkImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
          codec: _load(decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await _fetch(Uri.parse(url));
    if (bytes.isEmpty) throw Exception('Empty image');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is TimedNetworkImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// The daemon answered a download with an error status; retrying won't help.
class _DownloadRefused implements Exception, PlainlySaid {
  const _DownloadRefused(this.message);
  final String message;

  @override
  String toString() => message;
}
