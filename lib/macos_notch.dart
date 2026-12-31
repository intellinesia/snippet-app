import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'ambient/controller.dart';
import 'ambient/live_caption.dart';
import 'api.dart';
import 'call_tracking.dart';
import 'models.dart';
import 'notch_home.dart';
import 'notification_text.dart';
import 'notifications.dart';
import 'plain_error.dart' show thrownText;
import 'platform.dart';
import 'screens/lead/lead_state.dart'
    show
        AmbientTurn,
        isAmbientResume,
        quietAssistantEvent,
        parseAmbientTurn,
        parseAssignmentEnvelope,
        parseAutonomousRound,
        parseBoardMessage,
        parseCoordinationReply,
        parseDirectMessage,
        parseGroupMessage,
        parseMissionEnvelope,
        parseParentMessage,
        parseRoutingNote,
        parseWakeNote,
        parseWatchEnvelope,
        parseWorkerQuestion,
        supersededAmbientTurns,
        userQuestionLead;
import 'store.dart';
import 'tool_activity.dart'
    show ToolStep, callSkipped, isPolicySkip, pairToolEvents, toolSentence;
import 'session_quick_send.dart'
    show
        QuickAction,
        QuickAnswer,
        QuickDeny,
        QuickReply,
        quickSend,
        quickSendForPayload,
        refusalWords,
        resolveInstanceForPayload;
import 'markdown_preview.dart';
import 'clock.dart';

class MacosNotch {
  MacosNotch._();

  static const MethodChannel _channel = MethodChannel('snippet/macos_notch');
  static bool _initialized = false;

  static DaemonClient? _defaultClient;
  static WebSocketChannel? _mcSocket;
  static StreamSubscription<dynamic>? _mcSub;
  static HarnessState? _mcState;
  static int _mcRevision = 0;
  static Timer? _mcReconnectTimer;
  static String _mcLiveStreamText = '';
  static String _mcTurnText = '';
  static final _notchDedupe = NotificationDedupe();

  static WebSocketChannel? _activeSocket;
  static StreamSubscription<dynamic>? _activeSub;
  static DaemonClient? _activeClient;
  static String? _activeSessionId;
  static String? _activePeerAgentId;
  static String _activeTitle = 'Lead';
  static HarnessState? _activeState;
  static int _activeRevision = 0;
  static String _liveStreamText = '';
  static Timer? _pollTimer;
  static int _conversationSerial = 0;
  static Timer? _activeReconnectTimer;
  static int _nonceCounter = 1;

  static void ensureInitialized() {
    if (_initialized || !kMacOS) return;
    _initialized = true;
    LiveCaptionFeed.instance.text.addListener(() {
      _channel.invokeMethod<void>('liveCaption', {
        'text': LiveCaptionFeed.instance.text.value ?? ''
      }).catchError((Object _) {});
    });
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onNotificationTap':
          final arg = call.arguments;
          if (arg is String && arg.isNotEmpty) {
            try {
              final payload = jsonDecode(arg) as Map<String, dynamic>;
              onNotifTap?.call(payload);
            } catch (_) {}
          }
        case 'openConversation':
          final arg = call.arguments;
          if (arg is String && arg.isNotEmpty) {
            await _openConversation(arg);
          } else {
            await _openConversation(jsonEncode({
              'session': 'lead',
              'title': 'Lead',
            }));
          }
        case 'notchAction':
          final args = call.arguments;
          if (args is Map) {
            await _sendNotchAction(
                '${args['action'] ?? ''}', '${args['text'] ?? ''}');
          }
        case 'sendConversationReply':
          final args = call.arguments;
          if (args is Map) {
            final text = (args['text'] as String?)?.trim() ?? '';
            if (text.isNotEmpty) {
              await _sendReply(text);
            }
          }
        case 'closeConversation':
          _closeActiveConversation();
        case 'toggleAmbient':
          await _toggleAmbient();
        case 'homeAction':
          final home = call.arguments;
          if (home is Map) await NotchHome.handleAction(home);
        case 'bannerAction':
          final args = call.arguments;
          if (args is Map) {
            await _bannerAction(
                '${args['action'] ?? ''}', '${args['payload'] ?? ''}');
          }
        case 'callAction':
          final args = call.arguments;
          if (args is Map) {
            await _callAction('${args['action'] ?? ''}');
          }
      }
    });
    callTracker.state.addListener(_syncCall);
  }

  static Future<void> _bannerAction(String action, String payload) async {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(payload) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final attn = data['attention'];
    final QuickAction? send = switch (action) {
      'deny' => const QuickDeny(via: 'notification'),
      final a when a.startsWith('choice:') => () {
          final value = a.substring(7);
          final q = attn is Map ? '${attn['text'] ?? ''}'.trim() : '';
          return QuickAnswer(q.isEmpty ? value : '$q\n→ $value',
              via: 'notification');
        }(),
      _ => null,
    };
    if (send == null) return;
    var why = _notReached;
    if (!await quickSendForPayload(data, send, onRefused: (w) => why = w)) {
      _bannerNotSent(data, why);
    }
  }

  static String? _notchCallKey;

  static Future<void> _callAction(String action) async {
    final status = callTracker.state.value;
    if (status == null || !const {'track', 'ignore', 'stop'}.contains(action)) {
      return;
    }
    final instance = await resolveInstanceForPayload({'url': status.url});
    if (instance == null) return;
    await callTracker.act(
        DaemonClient(instance.url, instance.token), status.callId, action);
  }

  static void _syncCall() {
    final c = callTracker.state.value;
    final key = c == null ? null : '${c.callId}|${c.phase.name}';
    if (key == _notchCallKey) return;
    _notchCallKey = key;
    final future = switch (c?.phase) {
      CallPhase.pending => _channel.invokeMethod<void>('callPrompt', {
          'callId': c!.callId,
          'expiresAtMs': c.expiresAtMs,
          'title': 'Conversation',
          'message': c.title,
        }),
      CallPhase.tracking =>
        _channel.invokeMethod<void>('callTracking', {'callId': c!.callId}),
      null => _channel.invokeMethod<void>('callClear'),
    };
    future.catchError((Object _) {});
  }

  static Future<void> _toggleAmbient() async {
    final client = await _resolveClient(const {});
    if (client == null) return;
    final ctrl = AmbientController.instance;
    final nextOn = !ctrl.running;
    final (_, err) = await ctrl.setEnabled(client, nextOn);
    showNotification(
      title: 'Ambient Voice',
      subtitle: err != null
          ? 'Error: $err'
          : (nextOn ? 'Listening turned on (⌥⇧Space)' : 'Listening turned off'),
      kind: 'ambient',
      payload: {
        'url': client.baseUrl,
        'session': 'lead',
        'title': 'Lead',
      },
    );
  }

  /// Binds the active daemon client so Lead chats are always watched
  /// and available in the macOS Notch even when ambient voice is inactive or
  /// another tab is selected.
  static void bindClient(DaemonClient? client) {
    if (!kMacOS) return;
    ensureInitialized();
    if (_defaultClient?.baseUrl == client?.baseUrl &&
        _defaultClient?.token == client?.token &&
        _mcSocket != null) {
      return;
    }
    NotchHome.bind(client);
    _stopMcWatch();
    _defaultClient = client;
    if (client != null) {
      _startMcWatch(client);
    }
  }

  static void _startMcWatch(DaemonClient client) {
    try {
      final ch = client.attach('lead');
      _mcSocket = ch;
      _mcSub = ch.stream.listen(
        (msg) {
          if (!identical(ch, _mcSocket)) return;
          final raw = switch (msg) {
            final String s => s,
            final Uint8List b => utf8.decode(b, allowMalformed: true),
            final List<int> b => utf8.decode(b, allowMalformed: true),
            _ => '',
          };
          if (raw.isEmpty) return;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is! Map) return;
            final j = decoded.cast<String, dynamic>();
            final wire = j['wire'] as String? ?? 'snapshot';
            if (wire == 'refused') {
              _refused(j);
              return;
            }
            if (wire == 'stream') {
              final append = j['append'] == true;
              final chunk = (j['text'] as String?) ?? '';
              if (j['voice'] == true) return;
              _mcLiveStreamText = append ? _mcLiveStreamText + chunk : chunk;
              if (_activeSessionId == 'lead') {
                _activeState = _mcState;
                _liveStreamText = _mcLiveStreamText;
                _emitSessionMessages();
              }
              return;
            }
            if (wire == 'snapshot' || wire == 'delta') {
              final rev = j['revision'];
              if (rev is int) {
                if (wire == 'snapshot') {
                  _mcRevision = rev;
                } else if (_mcRevision != 0 && rev == _mcRevision) {
                  return;
                } else {
                  _mcRevision = rev;
                }
              }
              final prev = _mcState;
              final next = (wire == 'delta' && prev != null)
                  ? prev.applyDelta(j)
                  : HarnessState.fromJson(j);
              _mcState = next;
              if (next.status != 'running') {
                _mcLiveStreamText = '';
              }
              if (wire == 'delta' && prev != null) {
                final grew = next.events.length > prev.events.length;
                _noteLead(
                    client,
                    grew ? next.events.sublist(prev.events.length) : const [],
                    next.status);
              }
              if (_activeSessionId == 'lead') {
                _activeState = next;
                _liveStreamText = _mcLiveStreamText;
                _emitSessionMessages();
              }
            }
          } catch (_) {}
        },
        onError: (_) => _mcSocketEnded(client, ch),
        onDone: () => _mcSocketEnded(client, ch),
      );
    } catch (_) {}
  }

  static void _mcSocketEnded(DaemonClient client, WebSocketChannel ch) {
    if (!identical(ch, _mcSocket)) return;
    _mcSub?.cancel();
    _mcSub = null;
    _mcSocket = null;
    _mcReconnectTimer ??= Timer(const Duration(seconds: 2), () {
      _mcReconnectTimer = null;
      if (identical(_defaultClient, client)) _startMcWatch(client);
    });
  }

  static void _stopMcWatch() {
    _mcReconnectTimer?.cancel();
    _mcReconnectTimer = null;
    _mcSub?.cancel();
    _mcSub = null;
    _mcSocket?.sink.close();
    _mcSocket = null;
    _mcState = null;
    _mcRevision = 0;
    _mcLiveStreamText = '';
  }

  static Future<DaemonClient?> _resolveClient(
      Map<String, dynamic> payload) async {
    final url = '${payload['url'] ?? ''}'.trim();
    final name = '${payload['name'] ?? ''}'.trim();
    if (_defaultClient != null &&
        (url.isEmpty || _defaultClient!.baseUrl == url)) {
      return _defaultClient;
    }
    final instances = await InstanceStore().load();
    if (instances.isEmpty) return _defaultClient;
    final resolved =
        instances.where((i) => url.isNotEmpty && i.url == url).firstOrNull ??
            instances
                .where((i) => name.isNotEmpty && i.label == name)
                .firstOrNull ??
            instances.first;
    final client = DaemonClient(resolved.url, resolved.token);
    if (_defaultClient == null) {
      bindClient(client);
    }
    return client;
  }

  static Future<void> _openConversation(String rawPayload) async {
    _closeActiveConversation();
    final serial = ++_conversationSerial;
    Map<String, dynamic> payload;
    try {
      payload = jsonDecode(rawPayload) as Map<String, dynamic>;
    } catch (_) {
      payload = const {
        'session': 'lead',
        'title': 'Lead',
      };
    }

    final client = await _resolveClient(payload);
    if (serial != _conversationSerial || client == null) return;
    _activeClient = client;
    final openType = payload['type'];
    if (openType == 'openArtifact' || openType == 'openImage') {
      final actionPayload = <String, dynamic>{
        ...payload,
        'url': client.baseUrl
      };
      await _channel.invokeMethod<void>('openInApp', actionPayload);
      return;
    }

    final destination = payload['destination'];
    var sessionId = '${payload['session'] ?? ''}'.trim();
    _activeTitle = '${payload['title'] ?? ''}'.trim();

    if (destination is Map && destination['type'] == 'conversation') {
      final threadId = '${destination['id'] ?? ''}';
      try {
        final threads = await client.directThreads();
        if (serial != _conversationSerial) return;
        for (final t in threads) {
          if (t.threadId == threadId && t.peerKind == 'agent') {
            _activePeerAgentId = t.peerId;
            if (t.title.isNotEmpty) _activeTitle = t.title;
            break;
          }
        }
        if (_activePeerAgentId != null) {
          if (_activeTitle.isEmpty) _activeTitle = 'Conversation';
          await _refreshAgentThread();
          _pollTimer = Timer.periodic(
            const Duration(seconds: 3),
            (_) => _refreshAgentThread(),
          );
          return;
        }
      } catch (_) {}
    }

    if (sessionId.isEmpty) {
      sessionId = 'lead';
    }
    if (sessionId == 'lead') {
      await _channel.invokeMethod<void>('openInApp', <String, dynamic>{
        ...payload,
        'url': client.baseUrl,
        'session': 'lead',
        'title': 'Lead',
      });
      return;
    }
    if (sessionId == 'lead' || _activeTitle.isEmpty) {
      _activeTitle =
          sessionId == 'lead' ? 'Lead' : 'Conversation';
    }

    _activeSessionId = sessionId;
    if (sessionId == 'lead') {
      bindClient(client);
      if (_mcState != null) {
        _activeState = _mcState;
        _liveStreamText = _mcLiveStreamText;
        _emitSessionMessages();
      }
      return;
    }
    _attachSession(client, sessionId);
  }

  static Future<void> _refreshAgentThread() async {
    final client = _activeClient;
    final peerId = _activePeerAgentId;
    if (client == null || peerId == null) return;
    final serial = _conversationSerial;
    try {
      final events = (await client.agentThreadPage(
              peerId: peerId, latest: true, limit: 60))
          .events;
      if (serial != _conversationSerial ||
          !identical(client, _activeClient) ||
          peerId != _activePeerAgentId) {
        return;
      }
      final messages = <Map<String, dynamic>>[];
      for (final e in events) {
        final text = messageLine(e.body,
            attachments: e.payload['attachments'], meta: e.payload['meta']);
        if (text.isEmpty) continue;
        messages.add({
          'role': e.actorKind == 'human' ? 'user' : 'assistant',
          'text': text,
        });
      }
      _pushConversationUpdate(
        title: _activeTitle,
        status: 'idle',
        messages: [...messages, if (_problem != null) _problem!],
      );
    } catch (_) {}
  }

  static void _attachSession(DaemonClient client, String sessionId) {
    final ch = client.attach(sessionId);
    _activeSocket = ch;
    _activeSub = ch.stream.listen(
      (msg) {
        if (!identical(ch, _activeSocket)) return;
        final raw = switch (msg) {
          final String s => s,
          final Uint8List b => utf8.decode(b, allowMalformed: true),
          final List<int> b => utf8.decode(b, allowMalformed: true),
          _ => '',
        };
        if (raw.isEmpty) return;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map) return;
          final j = decoded.cast<String, dynamic>();
          final wire = j['wire'] as String? ?? 'snapshot';
          if (wire == 'refused') {
            _refused(j);
            return;
          }
          if (wire == 'stream') {
            final append = j['append'] == true;
            final chunk = (j['text'] as String?) ?? '';
            if (j['voice'] == true) return;
            _liveStreamText = append ? _liveStreamText + chunk : chunk;
            _emitSessionMessages();
            return;
          }
          if (wire == 'snapshot' || wire == 'delta') {
            final rev = j['revision'];
            if (rev is int) {
              if (wire == 'snapshot') {
                _activeRevision = rev;
              } else if (_activeRevision != 0 && rev == _activeRevision) {
                return;
              } else {
                _activeRevision = rev;
              }
            }
            final cur = _activeState;
            final next = (wire == 'delta' && cur != null)
                ? cur.applyDelta(j)
                : HarnessState.fromJson(j);
            _activeState = next;
            if (sessionId == 'lead') {
              _activeTitle = 'Lead';
              _mcState = next;
            } else if (next.title != null && next.title!.trim().isNotEmpty) {
              _activeTitle = next.title!.trim();
            }
            if (next.status != 'running') {
              _liveStreamText = '';
            }
            _emitSessionMessages();
          }
        } catch (_) {}
      },
      onError: (_) => _activeSocketEnded(client, sessionId, ch),
      onDone: () => _activeSocketEnded(client, sessionId, ch),
    );
  }

  static void _activeSocketEnded(
      DaemonClient client, String sessionId, WebSocketChannel ch) {
    if (!identical(ch, _activeSocket)) return;
    _activeSub?.cancel();
    _activeSub = null;
    _activeSocket = null;
    _activeReconnectTimer ??= Timer(const Duration(seconds: 2), () {
      _activeReconnectTimer = null;
      if (identical(_activeClient, client) && _activeSessionId == sessionId) {
        _attachSession(client, sessionId);
      }
    });
  }

  static String _cleanUserText(String raw) {
    var t = raw.trim();
    final remIdx = t.indexOf('<system-reminder>');
    if (remIdx >= 0) {
      t = t.substring(0, remIdx).trim();
    }
    return t;
  }

  static String _ambientMeta(AmbientTurn turn) {
    final os = turn.device.split('-').first;
    final where = switch (os) {
      'android' => 'Android',
      'ios' => 'iPhone',
      'macos' => 'Mac',
      'linux' => 'Linux',
      'windows' => 'Windows',
      _ => turn.device,
    };
    final at = turn.at;
    final time = at == null ? '' : wallClock(at);
    return [
      if (where.isNotEmpty) where,
      if (time.isNotEmpty) time,
      if (turn.mode == 'passive') 'passive',
      if (turn.wake) 'wake word',
      if (turn.userVoice != null) 'voice ${(turn.userVoice! * 100).round()}%',
      if (turn.interruptedReply.isNotEmpty) 'interrupted a reply',
    ].join(' · ');
  }

  /// The notch's chat rows for a session's events: each tool call is read
  /// with its paired result, so skips and finished calls never read as live.
  @visibleForTesting
  static List<Map<String, dynamic>> eventMessages(
      List<Map<String, dynamic>> events) {
    final superseded = supersededAmbientTurns([
      for (final e in events)
        if (e['kind'] == 'user_input' || e['kind'] == 'steer')
          (e['text'] as String?) ?? '',
    ]);
    final messages = <Map<String, dynamic>>[];
    final pairs = pairToolEvents(events);
    for (var idx = 0; idx < events.length; idx++) {
      final e = events[idx];
      final kind = e['kind'] as String? ?? '';
      if (kind == 'user_input' || kind == 'steer') {
        final raw = (e['text'] as String?) ?? '';
        final ambient = parseAmbientTurn(raw);
        if (ambient != null) {
          if (ambient.ids.isNotEmpty &&
              ambient.ids.every(superseded.contains)) {
            continue;
          }
          if (ambient.text.trim().isNotEmpty) {
            messages.add({
              'role': 'user',
              'text': ambient.text.trim(),
              'meta': _ambientMeta(ambient),
            });
          }
          continue;
        }
        final text = e['meta'] == null
            ? _cleanUserText(raw)
            : messageLine(raw, meta: e['meta']);
        if (text.isEmpty ||
            isAmbientResume(text) ||
            parseRoutingNote(text) != null ||
            text.startsWith('<ambient_context_alert') ||
            text.startsWith('<ambient_check_in') ||
            parseMissionEnvelope(text) != null ||
            parseAutonomousRound(text) != null ||
            parseWorkerQuestion(text) != null ||
            parseBoardMessage(text) != null ||
            parseDirectMessage(text) != null ||
            parseGroupMessage(text) != null ||
            parseCoordinationReply(text) != null ||
            parseParentMessage(text) != null ||
            parseWatchEnvelope(text) != null ||
            parseWakeNote(text) != null ||
            parseAssignmentEnvelope(text) != null) {
          continue;
        }
        messages
            .add({'role': 'user', 'text': text, 'meta': '', 'type': 'message'});
      } else if (kind == 'assistant_text' || kind == 'assistant') {
        if (quietAssistantEvent(e)) continue;
        var text = ((e['text'] as String?) ?? '').trim();
        if (idx > 0) {
          for (var j = idx - 1; j >= 0; j--) {
            final jk = events[j]['kind'] as String? ?? '';
            if (jk == 'user_input' || jk == 'steer') break;
            if (jk == 'tool_call') {
              final tool = (events[j]['tool_name'] as String?) ?? '';
              // Skipped speech was never said, so a matching reply stays.
              if ((tool == 'speak' ||
                      tool == 'ambient_speak' ||
                      tool.endsWith('__speak')) &&
                  !callSkipped(events, pairs, j)) {
                final args = events[j]['arguments'];
                final spoken =
                    args is Map ? '${args['text'] ?? ''}'.trim() : '';
                if (spoken.isNotEmpty) {
                  if (text == spoken) {
                    text = '';
                    break;
                  } else if (text.startsWith(spoken)) {
                    text = text.substring(spoken.length).trimLeft();
                  }
                }
              }
            }
          }
        }
        if (text.isNotEmpty) {
          messages.add({
            'role': 'assistant',
            'text': text,
            'meta': '',
            'type': 'message'
          });
        }
      } else if (kind == 'tool_call') {
        final tool = (e['tool_name'] as String?) ?? '';
        if (tool == 'speak' ||
            tool == 'ambient_speak' ||
            tool.endsWith('__speak')) {
          final args = e['arguments'];
          // A skipped speak was never said, so its text never shows.
          final spoken = args is Map &&
                  !isPolicySkip(e['result']) &&
                  !callSkipped(events, pairs, idx)
              ? '${args['text'] ?? ''}'.trim()
              : '';
          if (spoken.isNotEmpty) {
            messages.add({
              'role': 'assistant',
              'text': spoken,
              'meta': 'Said aloud',
              'type': 'message',
            });
          }
        } else if (tool.isNotEmpty && !_notchHiddenTools.contains(tool)) {
          final paired = pairs[idx];
          final step = ToolStep(
              tool: tool,
              args: e['arguments'],
              result: paired != null ? events[paired]['result'] : e['result']);
          messages.add({
            'role': 'activity',
            'text': toolSentence(step),
            'meta': '',
            'type': 'activity',
            'live': step.running,
          });
        }
      } else if (kind == 'artifact_presented') {
        final title = '${e['title'] ?? 'Artifact'}';
        messages.add({
          'role': 'artifact',
          'text': title,
          'meta': '',
          'type': 'artifact',
          'title': title,
          'id': '${e['id'] ?? ''}',
          'url': '${e['url'] ?? ''}',
        });
      } else if (kind == 'file_presented') {
        final path = '${e['path'] ?? ''}';
        if (_imageExt.hasMatch(path)) {
          messages.add({
            'role': 'image',
            'text': '${e['caption'] ?? path}',
            'meta': '',
            'type': 'image',
            'path': path,
          });
        }
      }
    }
    return messages;
  }

  static void _emitSessionMessages() {
    final state = _activeState;
    if (state == null) return;
    final messages = eventMessages(state.events);
    if (_liveStreamText.trim().isNotEmpty && state.status == 'running') {
      messages.add({
        'role': 'assistant',
        'text': _liveStreamText.trim(),
        'meta': '',
        'type': 'message'
      });
    }
    final waiting = state.status == 'waiting_for_input';
    final approval = waiting && state.pendingQuestion == null
        ? state.events.lastWhere((e) => e['kind'] == 'approval_request',
            orElse: () => const {})
        : const <String, dynamic>{};
    final tail = finishNotchItems(
      messages,
      running: state.status == 'running',
      lanes: [
        for (final lane in state.lanes)
          if (lane.status == 'running')
            {
              'title': lane.title,
              'state': lane.status,
              'activity': lane.activity ?? '',
              'id': lane.id
            }
      ],
      pendingQuestion: waiting ? state.pendingQuestion : null,
      approval: approval.isEmpty ? null : approval,
    );
    _pushConversationUpdate(
      title: _activeTitle,
      status: state.status,
      messages: [...tail, if (_problem != null) _problem!],
    );
  }

  static Future<void> _sendNotchAction(String action, String text) async {
    if (action == 'openArtifact' || action == 'openImage') {
      await _channel.invokeMethod<void>('openInApp', {
        'url': (_activeClient ?? _defaultClient)?.baseUrl ?? '',
        'session': _activeSessionId ?? 'lead',
        'title': _activeTitle,
      });
      return;
    }
    final QuickAction quickAction = switch (action) {
      'answer' => QuickAnswer(
          notchAnswerText(_activeState?.pendingQuestion, text),
          via: 'notification'),
      'deny' => const QuickDeny(via: 'notification'),
      _ => QuickReply(text, via: 'notification'),
    };
    final client = _activeClient ?? _defaultClient;
    final session = _activeSessionId ?? 'lead';
    var why = _notReached;
    void refused(String w) => why = w;
    _problem = null;
    final sent = client != null
        ? await quickSend(
            client: client,
            session: session,
            action: quickAction,
            onRefused: refused)
        : await quickSendForPayload({'session': session}, quickAction,
            onRefused: refused);
    if (!sent && session == (_activeSessionId ?? 'lead')) {
      _notSent(text, why);
    }
  }

  static const _notReached = 'Open Snippet to try again.';

  /// The last thing written here that was not taken, until the next one.
  static Map<String, dynamic>? _problem;

  /// Replies on the open sockets, by nonce, until a refusal names one.
  static final _replies = <String, String>{};

  static void _notSent(String words, String why) {
    _problem = {
      'role': 'assistant',
      'text': words.isEmpty ? 'Not sent. $why' : 'Not sent: "$words". $why',
      'meta': '',
      'type': 'message',
    };
    if (_activePeerAgentId != null) {
      unawaited(_refreshAgentThread());
    } else {
      _emitSessionMessages();
    }
  }

  static void _refused(Map<String, dynamic> j) {
    final words = _replies.remove('${j['nonce']}');
    if (words != null) _notSent(words, refusalWords(j['error'], j['code']));
  }

  static void _bannerNotSent(Map<String, dynamic> payload, String why) =>
      showNotification(
        title: '${payload['title'] ?? 'Snippet'}',
        subtitle: 'Answer not sent. $why',
        kind: 'error',
        payload: {
          for (final key in const ['url', 'name', 'session', 'title'])
            if (payload[key] != null) key: payload[key],
        },
      );

  static Future<void> _sendReply(String text) async {
    unawaited(
        AmbientController.instance.voice.value?.stopNow() ?? Future.value());
    final client = _activeClient;
    final peerId = _activePeerAgentId;
    _problem = null;
    if (client != null && peerId != null) {
      try {
        await client.sendAgentMessage(toAgentId: peerId, body: text);
        await _refreshAgentThread();
      } catch (e) {
        if (peerId == _activePeerAgentId) _notSent(text, thrownText(e));
      }
      return;
    }

    final ch =
        _activeSessionId == 'lead' ? _mcSocket : _activeSocket;
    if (ch != null && _activeSessionId != null) {
      final nonce =
          'notch-${DateTime.now().millisecondsSinceEpoch}-${_nonceCounter++}';
      final state =
          _activeSessionId == 'lead' ? _mcState : _activeState;
      final running = state?.status == 'running';
      _replies[nonce] = text;
      if (_replies.length > 20) _replies.remove(_replies.keys.first);
      if (running) {
        ch.sink.add(jsonEncode({
          'kind': 'queue',
          'value': {'id': nonce, 'text': text},
          'nonce': nonce,
        }));
      } else {
        ch.sink.add(jsonEncode({
          'kind': 'user_message',
          'value': text,
          'nonce': nonce,
        }));
      }
    } else {
      _notSent(text, _notReached);
    }
  }

  static void _closeActiveConversation() {
    _conversationSerial++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _activeReconnectTimer?.cancel();
    _activeReconnectTimer = null;
    _activeSub?.cancel();
    _activeSub = null;
    _activeSocket?.sink.close();
    _activeSocket = null;
    _activeClient = null;
    _activeSessionId = null;
    _activePeerAgentId = null;
    _activeState = null;
    _activeRevision = 0;
    _liveStreamText = '';
    _problem = null;
    _replies.clear();
  }

  static void _pushConversationUpdate({
    required String title,
    required String status,
    required List<Map<String, dynamic>> messages,
  }) {
    if (!kMacOS) return;
    _channel.invokeMethod<void>('updateConversation', <String, Object?>{
      'title': title,
      'status': status,
      'messages': messages,
    }).catchError((Object _) {});
  }

  static void updateAmbient({
    required bool active,
    required bool userSpeaking,
    required bool assistantSpeaking,
    required double probability,
  }) {
    if (!kMacOS) return;
    ensureInitialized();
    _channel.invokeMethod<void>('updateAmbient', <String, Object?>{
      'active': active,
      'userSpeaking': userSpeaking,
      'assistantSpeaking': assistantSpeaking,
      'probability': probability,
    }).catchError((Object _) {});
  }

  static void _showLead(
      DaemonClient client, String text, String kind) {
    showNotification(
      title: 'Lead',
      subtitle: text,
      kind: kind,
      payload: {
        'url': client.baseUrl,
        'session': 'lead',
        'title': 'Lead',
        'body': text,
        'destination': const {'type': 'session', 'id': 'lead'},
      },
    );
  }

  /// A running turn's progress text stays quiet: only its last message surfaces,
  /// when the turn ends. A question can't wait for that.
  static void _noteLead(
      DaemonClient client, List<Map<String, dynamic>> added, String status) {
    for (final e in added) {
      final kind = e['kind'] as String? ?? '';
      if (kind == 'assistant_text' || kind == 'assistant') {
        if (quietAssistantEvent(e)) continue;
        final text = ((e['text'] as String?) ?? '').trim();
        if (text.isNotEmpty) _mcTurnText = text;
      } else if (kind == 'user_question') {
        final text = userQuestionLead(e).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isNotEmpty) _showLead(client, text, 'waiting');
      }
    }
    if (status != 'running' && _mcTurnText.isNotEmpty) {
      _showLead(client, _mcTurnText, 'message');
      _mcTurnText = '';
    }
  }

  static void showNotification({
    required String title,
    required String subtitle,
    required String kind,
    required Map<String, dynamic> payload,
  }) {
    if (!kMacOS) return;
    ensureInitialized();
    final channel = notchChannel(payload, title);
    final head = title.trim();
    if (channel != head && head.isNotEmpty && head != 'Snippet') {
      subtitle = subtitle.trim().isEmpty ? head : '$head · $subtitle';
    }
    title = channel;
    final attention = payload['attention'];
    if (kind != 'ambient' &&
        !_notchDedupe.admit(
          id: '${payload['notification_id'] ?? ''}',
          session: jsonEncode([payload['url'], payload['session'] ?? title]),
          text: subtitle,
          actionable: attention is Map,
        )) {
      return;
    }
    NotchHome.remember(
        title: title, subtitle: subtitle, kind: kind, payload: payload);
    _channel.invokeMethod<void>('showNotification', <String, Object?>{
      'title': title,
      'subtitle': subtitle,
      'kind': kind,
      'payload': jsonEncode(payload),
    }).catchError((Object _) {});
  }
}

const _notchHiddenTools = {
  'ask_user',
  'present_file',
  'set_session_title'
};
final _imageExt = RegExp(r'\.(png|jpe?g|gif|webp|heic)$', caseSensitive: false);

/// Shapes the ordered transcript rows for the notch: activity only for the
/// current turn (last two finished steps, a "+N steps" line, the live step),
/// a 40-row cap, running lanes, then the pending question or approval last.
List<Map<String, dynamic>> finishNotchItems(
  List<Map<String, dynamic>> ordered, {
  bool running = false,
  List<Map<String, String>> lanes = const [],
  Map<String, dynamic>? pendingQuestion,
  Map<String, dynamic>? approval,
}) {
  final lastUser = ordered.lastIndexWhere((m) => m['role'] == 'user');
  final out = <Map<String, dynamic>>[];
  for (var i = 0; i < ordered.length; i++) {
    final m = ordered[i];
    if (m['type'] == 'activity' && i < lastUser) continue;
    out.add(Map<String, dynamic>.of(m));
  }
  final steps = [
    for (var i = 0; i < out.length; i++)
      if (out[i]['type'] == 'activity') i
  ];
  for (final i in steps) {
    out[i]['live'] = false;
  }
  if (running && steps.isNotEmpty) {
    final last = ordered.lastWhere((m) => m['type'] == 'activity');
    if (last['live'] == true) out[steps.last]['live'] = true;
  }
  final finished = steps.where((i) => out[i]['live'] != true).toList();
  if (finished.length > 2) {
    final drop = finished.sublist(0, finished.length - 2).toSet();
    final summaryAt = drop.first;
    out[summaryAt] = {
      'role': 'activity',
      'text': '+${drop.length} steps',
      'meta': '',
      'type': 'activity',
      'state': 'summary',
    };
    drop.remove(summaryAt);
    for (final i in drop.toList()..sort((a, b) => b - a)) {
      out.removeAt(i);
    }
  }
  final capped = out.length > 40 ? out.sublist(out.length - 40) : out;
  for (final lane in lanes) {
    capped.add({
      'role': 'lane',
      'text':
          lane['activity']?.isNotEmpty == true ? lane['activity'] : 'Working',
      'meta': '',
      'type': 'lane',
      'title': lane['title'] ?? '',
      'state': lane['state'] ?? '',
      'id': lane['id'] ?? '',
    });
  }
  final questions = pendingQuestion?['questions'];
  if (questions is List && questions.length > 1) {
    capped.add({
      'role': 'question',
      'text':
          '${questions.length} questions are waiting. Open the app to answer them.',
      'meta': '',
      'type': 'question',
      'id': '',
      'choices': <String>[],
      'answerKind': 'free_text',
    });
  } else if (questions is List &&
      questions.isNotEmpty &&
      questions.first is Map) {
    final q = questions.first as Map;
    final ak = q['answer_kind'] is Map ? q['answer_kind'] as Map : const {};
    final kind = '${ak['kind'] ?? 'free_text'}';
    final choices = switch (kind) {
      'yes_no' => ['Yes', 'No'],
      'confirm' => [
          '${ak['confirm_label'] ?? 'Confirm'}',
          '${ak['cancel_label'] ?? 'Cancel'}'
        ],
      'single_choice' || 'multi_choice' => [
          for (final c in (ak['choices'] as List? ?? const []).whereType<Map>())
            '${c['label'] ?? c['value'] ?? ''}'
        ],
      _ => <String>[],
    };
    capped.add({
      'role': 'question',
      'text': '${q['text'] ?? ''}',
      'meta': questions.length > 1 ? '1 of ${questions.length}' : '',
      'type': 'question',
      'id': '${q['id'] ?? ''}',
      'choices': choices,
      'answerKind': kind == 'multi_choice' ? 'multi' : kind,
    });
  } else if (approval != null) {
    capped.add({
      'role': 'approval',
      'text':
          '${approval['summary'] ?? approval['text'] ?? approval['tool_name'] ?? 'Approval required'}',
      'meta': '',
      'type': 'approval',
      'id': '${approval['id'] ?? ''}',
    });
  }
  return capped;
}

/// Matches the session screen's answer format for a single pending question.
String notchAnswerText(Map<String, dynamic>? pendingQuestion, String answer) {
  final questions = pendingQuestion?['questions'];
  if (questions is List && questions.length == 1 && questions.first is Map) {
    return '${(questions.first as Map)['text']}\n→ $answer';
  }
  return answer;
}

/// Where a notch notification came from, shown in the left wing.
String notchChannel(Map<String, dynamic> payload, String title) {
  final destination = (payload['destination'] as Map?) ?? const {};
  final session =
      (payload['session'] ?? destination['session'] ?? '').toString();
  final kind = (payload['kind'] ?? '').toString();
  if (session == 'lead' ||
      destination['type'] == 'task' ||
      kind == 'ping') {
    return 'Lead';
  }
  if (kind == 'direct_message.sent') return 'Message';
  if (kind == 'group_mention') return 'Mention';
  final head = title.trim();
  if (head.isNotEmpty && head != 'Snippet') return head;
  final workspace = (payload['workspace'] ?? '').toString().trim();
  if (workspace.isNotEmpty) {
    final parts = workspace.split('/').where((p) => p.isNotEmpty);
    if (parts.isNotEmpty) return parts.last;
  }
  return 'Snippet';
}
