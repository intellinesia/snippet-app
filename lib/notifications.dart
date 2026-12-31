import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_reconciliation.dart';
import 'call_tracking.dart';
import 'notification_sync.dart';
import 'notification_inbox.dart';
import 'notification_text.dart';
import 'file_actions.dart';
import 'markdown_preview.dart';
import 'models.dart';
import 'plain_error.dart';
import 'platform.dart';
import 'session_quick_send.dart';

const _alertChannel = 'snippet_updates';
const _needsInputChannel = 'snippet_needs_input';
const _messagesChannel = 'snippet_messages';
const _directKind = 'direct_message';
const _summaryId = 2147483600;
const _actionApprove = 'approve';
const _actionDeny = 'deny';
const _actionReview = 'review';

/// About what one collapsed line of a system alert shows before it is cut.
const _alertLine = 40;
const _actionReply = 'reply';
const _actionAnswerPrefix = 'answer:';
const _actionCallTrack = 'call_track';
const _actionCallIgnore = 'call_ignore';
const _callChannel = 'snippet_call';
const _androidGroupPrefix = 'snippet_machine_';
const _messagesGroupPrefix = 'snippet_messages_';
final Map<String, int> _machineSummaryIds = {};
const _downloadChannel = 'snippet_downloads';
const _prefEnabled = 'notif_enabled';

int _downloadNotifId = 0;
const _cancelDownloadAction = 'cancel_download';
final Map<int, VoidCallback> _downloadCancels = {};

const _cancelPort = 'snippet_download_cancel';
ReceivePort? _cancelReceiver;

void _listenForBackgroundCancels() {
  if (_cancelReceiver != null) return;
  final port = ReceivePort();
  ui.IsolateNameServer.removePortNameMapping(_cancelPort);
  ui.IsolateNameServer.registerPortWithName(port.sendPort, _cancelPort);
  port.listen((id) {
    if (id is int) _downloadCancels[id]?.call();
  });
  _cancelReceiver = port;
}

void registerDownloadCancel(int? id, VoidCallback cancel) {
  if (id != null) _downloadCancels[id] = cancel;
}

void unregisterDownloadCancel(int? id) {
  if (id != null) _downloadCancels.remove(id);
}

// The download stream reports progress synchronously, but each native
// notification update is asynchronous. Serialize updates so a final
// "complete" or "failed" state cannot be overwritten by a late progress
// update for the same notification id.
Future<void> _downloadNotifQueue = Future<void>.value();

Future<T> _enqueueDownloadNotification<T>(Future<T> Function() action) {
  final next = _downloadNotifQueue.then((_) => action());
  // Keep the queue usable after a platform notification error while still
  // returning that error to the current caller.
  _downloadNotifQueue = next.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {},
  );
  return next;
}

Future<void> _ensureDownloadPermission() async {
  if (!kMobile) return;
  final android = _mainNotif.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  try {
    await android?.requestNotificationsPermission();
  } catch (_) {}
}

/// Start time per in-flight download, so every update carries the same `when`
/// and Android never re-sorts the row; plus the last update, for throttling.
final _downloadStarted = <int, int>{};
final _downloadLast = <int, (int, int)>{};

AndroidNotificationDetails _downloadAndroid(
        {required String line,
        int? progress,
        bool failed = false,
        bool indeterminate = false,
        int? id}) =>
    AndroidNotificationDetails(_downloadChannel, 'Downloads',
        channelDescription: 'Files saved from a session',
        importance: progress != null || !failed
            ? Importance.low
            : Importance.defaultImportance,
        priority: progress != null || !failed
            ? Priority.low
            : Priority.defaultPriority,
        category: progress != null
            ? AndroidNotificationCategory.progress
            : AndroidNotificationCategory.status,
        // A group or a conversation style on a progress row makes Android
        // re-render it on every update; only the finished row uses them.
        groupKey: progress == null ? '${_androidGroupPrefix}downloads' : null,
        onlyAlertOnce: true,
        ongoing: progress != null,
        showProgress: progress != null,
        indeterminate: indeterminate,
        maxProgress: 100,
        progress: progress ?? 0,
        when: id == null ? null : _downloadStarted[id],
        showWhen: progress == null,
        // Same sender and avatar as session notifications.
        styleInformation: progress != null
            ? null
            : MessagingStyleInformation(_devicePerson,
                conversationTitle: 'Downloads',
                groupConversation: false,
                messages: [Message(line, DateTime.now(), _snippetPerson)]),
        actions: progress == null
            ? null
            : const <AndroidNotificationAction>[
                AndroidNotificationAction(_cancelDownloadAction, 'Cancel',
                    cancelNotification: true),
              ]);

/// Start a native download-progress notification. Returns its stable id.
Future<int?> notifyDownloadStarted(String name,
    {VoidCallback? onCancel}) async {
  if (!kCanNotify || !kMobile) return null;
  await _ensureDownloadPermission();
  final id = -1 - (_downloadNotifId++ & 0x7fffffff);
  _downloadStarted[id] = DateTime.now().millisecondsSinceEpoch;
  if (onCancel != null) registerDownloadCancel(id, onCancel);
  await _enqueueDownloadNotification(() => _mainNotif.show(
        id: id,
        title: 'Downloads',
        body: 'Downloading $name',
        notificationDetails: NotificationDetails(
            android: _downloadAndroid(
                line: 'Downloading $name', progress: 0, id: id)),
        payload: jsonEncode({'type': 'download_progress', 'name': name}),
      ));
  return id;
}

/// [progress] is a percentage; null means the size is unknown, so the row
/// shows a moving bar and the bytes [received] so far.
Future<void> notifyDownloadProgress(int? id, String name, int? progress,
    {int received = 0}) async {
  // iOS has no progress rows; each update would be a new banner.
  if (id == null || !kCanNotify || !kMobile || _ios) return;
  // Progress arrives per chunk; Android drops updates past a few a second,
  // which shows as the row vanishing and coming back.
  final now = DateTime.now().millisecondsSinceEpoch;
  final last = _downloadLast[id];
  final mark = progress ?? -1 - (received >> 18);
  if (last != null &&
      (last.$1 == mark || ((progress ?? 0) < 100 && now - last.$2 < 350))) {
    return;
  }
  _downloadLast[id] = (mark, now);
  final line = progress == null
      ? 'Downloading $name · ${formatDownloadBytes(received)}'
      : 'Downloading $name · $progress%';
  await _enqueueDownloadNotification(() => _mainNotif.show(
        id: id,
        title: 'Downloads',
        body: line,
        notificationDetails: NotificationDetails(
            android: _downloadAndroid(
                line: line,
                progress: progress ?? 0,
                indeterminate: progress == null,
                id: id)),
      ));
}

String formatDownloadBytes(int b) => b < 1024 * 1024
    ? '${(b / 1024).toStringAsFixed(0)} KB'
    : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';

void _downloadDone(int id) {
  _downloadStarted.remove(id);
  _downloadLast.remove(id);
}

Future<void> notifyDownloadCancelled(int? id) async {
  if (id == null || !kCanNotify || !kMobile) return;
  _downloadDone(id);
  await _enqueueDownloadNotification(() => _mainNotif.cancel(id: id));
}

Future<void> notifyDownloadFailure(int? id, String name, Object error) async {
  if (id == null || !kCanNotify || !kMobile) return;
  _downloadDone(id);
  final line = shownError("Couldn't download $name: ${thrownText(error)}");
  await _enqueueDownloadNotification(() async {
    await _mainNotif.show(
      id: id,
      title: 'Downloads',
      body: line,
      notificationDetails: NotificationDetails(
          android: _downloadAndroid(line: line, failed: true),
          iOS: _downloadDarwin),
    );
  });
}

/// Downloads stack together and never ring.
const _downloadDarwin = DarwinNotificationDetails(
    threadIdentifier: 'downloads',
    presentSound: false,
    interruptionLevel: InterruptionLevel.passive);

/// Show a native "download complete" notification; tapping it opens the file.
Future<void> notifyDownload(String name, String filePath, {int? id}) async {
  if (!kCanNotify) return;
  if (id != null) _downloadDone(id);
  await _enqueueDownloadNotification(() async {
    // Updated in place: cancelling first made the row blink out and back.
    await _mainNotif.show(
      id: id ?? (_downloadNotifId++ & 0x7fffffff),
      title: 'Downloads',
      body: 'Saved $name',
      notificationDetails: NotificationDetails(
        android: _downloadAndroid(line: 'Saved $name'),
        iOS: _downloadDarwin,
        macOS: const DarwinNotificationDetails(threadIdentifier: 'downloads'),
      ),
      payload: jsonEncode({'type': 'download', 'path': filePath}),
    );
  });
}

Future<void> notifySessionEvent({
  required String title,
  required String body,
  String? html,
  required String payload,
  required String kind,
  required int notificationId,
  FlutterLocalNotificationsPlugin? plugin,
}) async {
  if ((!kMobile && !kMacOS) || (!kCanNotify && !kMacOS)) return;
  final direct = kind == _directKind;
  final plain = html != null
      ? body
      : direct
          ? plainOneLineMarkdown(body)
          : plainNotificationText(body);
  if (kind != 'waiting' && plain.isEmpty) return;
  final data = jsonDecode(payload) as Map<String, dynamic>;
  final notifier = plugin ?? _mainNotif;
  // A chat keeps the id its sync clears it by; its thread is not a session.
  final session = direct ? '' : _sessionOf(data);
  if (session.isNotEmpty) {
    notificationId = sessionNotificationId(_machineOf(data), session);
  }
  MessagingStyleInformation? priorStyle;
  if (kMobile && (direct || session.isNotEmpty)) {
    try {
      priorStyle = await notifier
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.getActiveNotificationMessagingStyle(id: notificationId);
    } catch (_) {}
  }
  final replaces = priorStyle != null && _statusKinds.contains(kind);
  final details = sessionNotificationDetails(
      payload: data,
      title: title,
      body: body,
      html: html,
      kind: kind,
      previous: replaces ? null : priorStyle);
  // onlyAlertOnce would silence a second request while the first is still up.
  if (priorStyle != null || html != null) {
    try {
      await notifier.cancel(id: notificationId);
    } catch (_) {}
  }
  await notifier.show(
      id: notificationId,
      title: title,
      body: plain,
      notificationDetails: details,
      payload: payload);
  // Android stacks a group under a silent summary row. iOS has no such row:
  // posting one there showed a second, empty notification.
  if (kMobile && !_ios) {
    final group = details.android!.groupKey!;
    final summaryId = _machineSummaryIds.putIfAbsent(
        group, () => _summaryId - _machineSummaryIds.length - 1);
    await notifier.show(
        id: summaryId,
        title: data['name']?.toString() ?? 'Snippet',
        body: direct ? 'Messages' : 'Session updates',
        notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
                details.android!.channelId, details.android!.channelName,
                channelDescription: details.android!.channelDescription,
                groupKey: group,
                setAsGroupSummary: true,
                // The child already alerted; the summary stays silent.
                groupAlertBehavior: GroupAlertBehavior.children,
                onlyAlertOnce: true)));
  }
}

const _statusKinds = {'idle', 'done', 'error'};

bool _isStatusLine(String? text) =>
    text != null &&
    (text.startsWith('Finished · standing by') ||
        text.startsWith('Paused while'));

/// Stable across launches (unlike String.hashCode) so a chat keeps one
/// notification that accumulates messages.
int stableNotificationHash(String value) {
  var h = 0x811c9dc5;
  for (final c in value.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

int sessionNotificationId(String machine, String session) =>
    0x40000000 | (stableNotificationHash('$machine|$session') & 0x3fffffff);

String _sessionOf(Map<String, dynamic> data) {
  final dest = data['destination'];
  return '${data['session'] ?? (dest is Map ? dest['session'] ?? dest['id'] : '') ?? ''}';
}

String _machineOf(Map<String, dynamic> data) =>
    '${data['url'] ?? data['name'] ?? 'snippet'}';

String plainNotificationText(String value) {
  var text =
      describeAttachments(value).replaceAll(RegExp(r'```[\s\S]*?```'), ' ');
  text = text.replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => m[1] ?? '');
  text = text.replaceAllMapped(
      RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1] ?? '');
  text = text
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r'[*~>#]'), '')
      .replaceAll(RegExp(r'(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])'), '');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

NotificationDetails sessionNotificationDetails(
    {required Map<String, dynamic> payload,
    required String title,
    required String body,
    String? html,
    required String kind,
    MessagingStyleInformation? previous}) {
  final attn = payload['attention'];
  final type = attn is Map ? attn['type'] : null;
  final waiting = kind == 'waiting';
  final actions = <AndroidNotificationAction>[];
  final collapsed = plainNotificationText(body);
  final approvable =
      collapsed.length <= _alertLine && approvalShownIn(attn, collapsed);
  if (waiting && type == 'approval') {
    actions.addAll([
      approvable
          ? const AndroidNotificationAction(_actionApprove, 'Approve',
              cancelNotification: false)
          : const AndroidNotificationAction(_actionReview, 'Review',
              showsUserInterface: true),
      const AndroidNotificationAction(_actionDeny, 'Deny',
          cancelNotification: false)
    ]);
  } else if (waiting && attn is Map && attn['more'] is int) {
    // Several questions need the chat: one answer can't cover them.
  } else if (waiting || kind == 'message') {
    final choices = answerChoices(attn);
    if (choices.length <= maxChoiceButtons) {
      for (final (i, (label, _)) in choices.indexed) {
        actions.add(AndroidNotificationAction('$_actionAnswerPrefix$i', label,
            cancelNotification: false));
      }
    }
    if (actions.length < maxChoiceButtons) {
      actions.add(const AndroidNotificationAction(_actionReply, 'Reply',
          cancelNotification: false,
          inputs: [AndroidNotificationActionInput(label: 'Reply')]));
    }
  }
  final direct = kind == _directKind;
  final prefix = direct ? _messagesGroupPrefix : _androidGroupPrefix;
  final group = '$prefix${_machineOf(payload)}';
  final session = _sessionOf(payload);
  final preview = direct
      ? plainMultilineMarkdown(body)
      : plainNotificationText(body).split('\n').take(2).join(' ');
  final sender = direct ? directSender(payload, title) : _snippetPerson;
  final messages = [
    ...?previous?.messages
        ?.where((m) => !_isStatusLine(m.text) && m.text != preview),
    Message(preview, DateTime.now(), sender)
  ];
  final channel = waiting
      ? _needsInputChannel
      : direct
          ? _messagesChannel
          : _alertChannel;
  final category = waiting && type == 'approval'
      ? (approvable ? 'approval' : 'approval_review')
      : waiting && type == 'question'
          ? 'question'
          : 'message';
  // One conversation per session (or chat), stacked by Notification Center.
  // Waiting asks break through Focus; finished runs arrive without a sound.
  final darwin = DarwinNotificationDetails(
      threadIdentifier: direct
          ? 'chat:${payload['thread_id'] ?? payload['agent_id'] ?? title}'
          : (session.isEmpty ? null : session),
      categoryIdentifier: category,
      presentSound: !(kind == 'done' || kind == 'idle'),
      interruptionLevel: waiting
          ? InterruptionLevel.timeSensitive
          : (kind == 'done' || kind == 'idle'
              ? InterruptionLevel.passive
              : InterruptionLevel.active));
  return NotificationDetails(
    android: AndroidNotificationDetails(
        channel,
        waiting
            ? 'Needs input'
            : direct
                ? 'Messages'
                : 'Updates',
        channelDescription: waiting
            ? 'Sessions waiting for your input'
            : direct
                ? 'Messages agents send you'
                : 'Session activity',
        importance: waiting ? Importance.high : Importance.defaultImportance,
        priority: waiting ? Priority.high : Priority.defaultPriority,
        category: AndroidNotificationCategory.message,
        // A finished run lands in the shade without a sound or buzz.
        silent: kind == 'done' || kind == 'idle',
        groupKey: group,
        onlyAlertOnce: true,
        actions: actions,
        // MessagingStyle drops markup, so only BigTextStyle can render it.
        styleInformation: html != null
            ? BigTextStyleInformation(html, htmlFormatBigText: true)
            // The style's person is the device user; senders sit on messages.
            : MessagingStyleInformation(_devicePerson,
                // A one-to-one chat is titled by its sender, the agent.
                conversationTitle: direct ? null : title,
                groupConversation: false,
                messages: messages.length <= 10
                    ? messages
                    : messages.sublist(messages.length - 10))),
    iOS: darwin,
    // The desktop app keeps its own alert style.
    macOS: DarwinNotificationDetails(
        threadIdentifier: session.isEmpty ? null : session,
        categoryIdentifier: category,
        interruptionLevel: waiting
            ? InterruptionLevel.timeSensitive
            : (kind == 'done' || kind == 'idle'
                ? InterruptionLevel.passive
                : InterruptionLevel.active)),
  );
}

/// The agent behind a chat notification. With no icon Android draws its
/// initial, so each agent reads as itself rather than as Snippet.
Person directSender(Map<String, dynamic> payload, String fallback) {
  final name = '${payload['title'] ?? ''}'.trim();
  return Person(
      name: name.isEmpty ? fallback : name,
      key: 'agent:${payload['agent_id'] ?? payload['thread_id'] ?? name}',
      bot: true);
}

/// You, the device user: replies are drawn as yours, and Android tells
/// incoming senders apart from you by key.
const _devicePerson = Person(name: 'You', key: 'human:local');

const _snippetPerson = Person(
    name: 'Snippet',
    key: 'snippet',
    bot: true,
    icon: DrawableResourceAndroidIcon('notification_avatar'));

Future<bool> routeNotificationAction(
    {required String? actionId,
    required String? input,
    required String? payload}) async {
  if (actionId == null || payload == null) return false;
  Map<String, dynamic> data;
  try {
    data = jsonDecode(payload) as Map<String, dynamic>;
  } catch (_) {
    return false;
  }
  if (data['type'] == callPromptType) {
    return switch (actionId) {
      _actionCallTrack => callActionForPayload(data, callActionTrack),
      _actionCallIgnore => callActionForPayload(data, callActionIgnore),
      _ => Future.value(false),
    };
  }
  final attn = data['attention'];
  final question = attn is Map && attn['type'] == 'question';
  final text = input?.trim() ?? '';
  if (actionId.startsWith(_actionAnswerPrefix)) {
    final choices = answerChoices(attn);
    final i = int.tryParse(actionId.substring(_actionAnswerPrefix.length));
    if (i == null || i >= choices.length) return false;
    return _sendOrSay(
        data,
        payload,
        QuickAnswer(answerText(attn, choiceAnswer(choices[i])),
            via: 'notification'),
        '');
  }
  final QuickAction? action = switch (actionId) {
    _actionApprove => const QuickApprove(via: 'notification'),
    _actionDeny => const QuickDeny(via: 'notification'),
    _actionReply when text.isNotEmpty => question
        ? QuickAnswer(answerText(attn, text), via: 'notification')
        : QuickReply(text, via: 'notification'),
    _ => null,
  };
  return action == null
      ? false
      : _sendOrSay(data, payload, action, actionId == _actionReply ? text : '');
}

/// Sends from an alert. What was not taken takes the alert's place, words and
/// all, since the alert itself has nowhere to say so.
Future<bool> _sendOrSay(Map<String, dynamic> data, String payload,
    QuickAction action, String words) async {
  var why = 'Open the session to try again.';
  if (await quickSendForPayload(data, action, onRefused: (w) => why = w)) {
    return true;
  }
  final title = words.isEmpty ? 'Answer not sent' : 'Reply not sent';
  try {
    await notifySessionEvent(
        title: title,
        body: words.isEmpty ? why : '$why You wrote: $words',
        payload: payload,
        kind: 'error',
        notificationId: sessionNotificationId(_machineOf(data), title));
  } catch (_) {}
  return false;
}

bool _isQuickActionId(String? id) =>
    (id?.startsWith(_actionAnswerPrefix) ?? false) ||
    const {
      _actionApprove,
      _actionDeny,
      _actionReply,
      _actionCallTrack,
      _actionCallIgnore,
    }.contains(id);

/// Heads-up prompt that vanishes when the daemon's 120 s window closes.
Future<void> notifyCallPrompt({
  required String url,
  required CallEvent event,
  int? nowMs,
  FlutterLocalNotificationsPlugin? plugin,
}) async {
  if (!kMobile || !kCanNotify) return;
  final remaining =
      event.expiresAtMs - (nowMs ?? DateTime.now().millisecondsSinceEpoch);
  if (event.expiresAtMs > 0 && remaining <= 0) return;
  await (plugin ?? _mainNotif).show(
    id: callNotificationId(event.callId),
    title: event.title,
    body: event.body,
    notificationDetails: callPromptDetails(timeoutMs: remaining),
    payload: jsonEncode({
      'type': callPromptType,
      'url': url,
      'call_id': event.callId,
      'expires_at': event.expiresAtMs,
    }),
  );
}

NotificationDetails callPromptDetails({required int timeoutMs}) =>
    NotificationDetails(
      android: AndroidNotificationDetails(_callChannel, 'Conversations',
          channelDescription: 'Asks before Snippet takes notes on a call',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.call,
          timeoutAfter: timeoutMs > 0 ? timeoutMs : null,
          autoCancel: false,
          actions: const [
            AndroidNotificationAction(_actionCallTrack, 'Take notes',
                cancelNotification: false),
            AndroidNotificationAction(_actionCallIgnore, 'Ignore',
                cancelNotification: false),
          ]),
      iOS: const DarwinNotificationDetails(
          threadIdentifier: 'calls',
          categoryIdentifier: 'call',
          interruptionLevel: InterruptionLevel.timeSensitive),
    );

Future<void> cancelCallPrompt(String callId,
    {FlutterLocalNotificationsPlugin? plugin}) async {
  if (!kMobile || !kCanNotify) return;
  try {
    await (plugin ?? _mainNotif).cancel(id: callNotificationId(callId));
  } catch (_) {}
}

@pragma('vm:entry-point')
void notificationBackgroundResponse(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  ui.DartPluginRegistrant.ensureInitialized();
  if (response.actionId == _cancelDownloadAction) {
    final id = response.id;
    if (id != null) {
      ui.IsolateNameServer.lookupPortByName(_cancelPort)?.send(id);
    }
    return;
  }
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: _mobileInitSettings);
  if (await routeNotificationAction(
      actionId: response.actionId,
      input: response.input,
      payload: response.payload)) {
    if (response.id != null) await plugin.cancel(id: response.id!);
  }
}

/// Routed from a tapped notification (set by main with a navigator).
void Function(Map<String, dynamic> payload)? onNotifTap;

final _darwinCategories = <DarwinNotificationCategory>[
  DarwinNotificationCategory('approval', actions: [
    DarwinNotificationAction.plain(_actionApprove, 'Approve'),
    DarwinNotificationAction.plain(_actionDeny, 'Deny')
  ]),
  DarwinNotificationCategory('approval_review', actions: [
    DarwinNotificationAction.plain(_actionReview, 'Review',
        options: {DarwinNotificationActionOption.foreground}),
    DarwinNotificationAction.plain(_actionDeny, 'Deny')
  ]),
  DarwinNotificationCategory('question', actions: [
    DarwinNotificationAction.text(_actionReply, 'Reply',
        buttonTitle: 'Send', placeholder: 'Answer')
  ]),
  DarwinNotificationCategory('message', actions: [
    DarwinNotificationAction.text(_actionReply, 'Reply',
        buttonTitle: 'Send', placeholder: 'Reply')
  ]),
  DarwinNotificationCategory('call', actions: [
    DarwinNotificationAction.plain(_actionCallTrack, 'Take notes'),
    DarwinNotificationAction.plain(_actionCallIgnore, 'Ignore'),
  ]),
];
final FlutterLocalNotificationsPlugin _mainNotif =
    FlutterLocalNotificationsPlugin();

/// iPhone and iPad. Kept apart from [kMobile] because iOS takes its own
/// plugin settings and has no channels, groups summaries or progress rows.
bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Plugin setup for phones. iOS needs its own settings: without them the
/// plugin refuses to start, and no local notification is ever shown there.
/// Permission is asked later, when watching is turned on.
InitializationSettings get _mobileInitSettings => InitializationSettings(
      android: const AndroidInitializationSettings('ic_stat_snippet'),
      iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: _darwinCategories),
    );

Future<void> _initializeAndroidNotifications(
    FlutterLocalNotificationsPlugin plugin) async {
  await plugin.initialize(
    settings: _mobileInitSettings,
    onDidReceiveBackgroundNotificationResponse: notificationBackgroundResponse,
  );
}

/// Initialize the notification plugin in whichever isolate is running. Android
/// WorkManager callbacks run in a background isolate and cannot use the main
/// isolate's initialization state.
Future<void> initializeNotificationBackgroundIsolate(
    [FlutterLocalNotificationsPlugin? plugin]) async {
  if (!kMobile) return;
  await _initializeAndroidNotifications(plugin ?? _mainNotif);
}

// ---------------------------------------------------------------------------
// Main-isolate setup: foreground-task config + tap routing + launch handling.
// ---------------------------------------------------------------------------
Future<void> initNotifications() async {
  if (kMobile) {
    _listenForBackgroundCancels();
    await _mainNotif.initialize(
      settings: _mobileInitSettings,
      onDidReceiveBackgroundNotificationResponse:
          notificationBackgroundResponse,
      onDidReceiveNotificationResponse: (resp) async {
        if (resp.actionId == _cancelDownloadAction) {
          _downloadCancels[resp.id]?.call();
          return;
        }
        if (_isQuickActionId(resp.actionId)) {
          if (await routeNotificationAction(
                  actionId: resp.actionId,
                  input: resp.input,
                  payload: resp.payload) &&
              resp.id != null) {
            await _mainNotif.cancel(id: resp.id!);
          }
          return;
        }
        final p = resp.payload;
        if (p != null) _route(p);
      },
    );
    String? shownCall;
    callTracker.state.addListener(() {
      final c = callTracker.state.value;
      if (c != null && c.phase == CallPhase.pending) {
        shownCall = c.callId;
      } else if (shownCall != null) {
        unawaited(cancelCallPrompt(shownCall!));
        shownCall = null;
      }
    });
    // Cold start from a tapped notification.
    final launch = await _mainNotif.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) {
      final p = launch!.notificationResponse?.payload;
      if (p != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _route(p));
      }
    }
    return;
  }
  // Desktop (macOS/Linux): just init the local-notifications plugin + tap routing.

  if (!kDesktopNotify) return;
  await _mainNotif.initialize(
    settings: InitializationSettings(
      macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: _darwinCategories),
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
    ),
    onDidReceiveBackgroundNotificationResponse: notificationBackgroundResponse,
    onDidReceiveNotificationResponse: (resp) async {
      if (_isQuickActionId(resp.actionId)) {
        if (await routeNotificationAction(
                actionId: resp.actionId,
                input: resp.input,
                payload: resp.payload) &&
            resp.id != null) {
          await _mainNotif.cancel(id: resp.id!);
        }
      } else if (resp.payload != null) {
        _route(resp.payload!);
      }
    },
  );
}

/// Display content for a durable notification.
({String head, String body, String? html, String payload}) notificationContent(
    Instance inst, Map<String, dynamic> e) {
  final session = e['session']?.toString() ?? '';
  final title = e['title']?.toString() ?? 'session';
  final message = e['message']?.toString() ?? '';
  final named = title.isEmpty ? 'Session' : title;
  final (String head, String body, String? html) = _richContent(e, named) ??
      switch (e['kind']?.toString()) {
        'waiting' => ('${inst.label} needs your input', title, null),
        'done' => ('${inst.label} finished', title, null),
        'error' => ('${inst.label} hit an error', title, null),
        'idle' => (named, stoppedSummary(e['lanes_running']), null),
        'ping' => (title.isEmpty ? 'Lead' : title, message, null),
        'group_mention' => (title, _payloadBody(e), null),
        'direct_message.sent' || 'task.message' => (
            'Message',
            _payloadBody(e),
            null
          ),
        'term' => (
            message.isEmpty ? '${inst.label} · $title' : message,
            message.isEmpty ? 'Terminal' : title,
            null,
          ),
        _ => (inst.label, title, null),
      };
  // No token in the payload: the OS persists notification records and exposes
  // them to listeners — the tap handler re-resolves the token from the store.
  final payload = jsonEncode({
    'url': inst.url,
    'name': inst.label,
    'session': session,
    'title': title,
    'kind': e['kind'],
    'attention': e['attention'],
    'notification_id': e['notification_id'],
    'destination': e['destination'],
    'message': message,
  });
  return (head: head, body: body, html: html, payload: payload);
}

(String, String, String?)? _richContent(Map<String, dynamic> e, String title) {
  final attention = e['attention'];
  switch (e['kind']?.toString()) {
    case 'waiting':
      final approval = approvalPreview(attention);
      if (approval != null) return (title, approval, approvalHtml(attention));
      final text = attention is Map ? '${attention['text'] ?? ''}'.trim() : '';
      if (text.isEmpty) return null;
      return (title, text, questionHtml(attention));
    case 'idle' || 'done' || 'error':
      final last = '${e['body'] ?? ''}'.trim();
      if (last.isEmpty) return null;
      final status = switch (e['kind']) {
        'error' => 'Hit an error',
        'idle' when '${e['lanes_running'] ?? ''}'.length > 2 =>
          stoppedSummary(e['lanes_running']),
        _ => null,
      };
      final html = markdownToNotificationHtml(last);
      final plain = plainNotificationText(last);
      if (status == null) return (title, plain, html);
      return (title, '$status: $plain', '<b>$status</b><br>$html');
  }
  return null;
}

String _payloadBody(Map<String, dynamic> e) {
  final p = e['payload'];
  final body = p is Map ? p['body'] : null;
  final text = plainNotificationText('${body ?? ''}');
  return text.length > 240 ? '${text.substring(0, 240)}…' : text;
}

String stoppedSummary(Object? lanes) {
  final names = lanes is List
      ? lanes
          .map((l) => l.toString().trim())
          .where((l) => l.isNotEmpty)
          .toList()
      : const <String>[];
  if (names.isEmpty) return 'Finished · standing by';
  if (names.length == 1) return 'Paused while a lane works: ${names.first}';
  final shown = names.take(2).join(', ');
  final rest = names.length > 2 ? ' +${names.length - 2}' : '';
  return 'Paused while ${names.length} lanes work: $shown$rest';
}

void _route(String payload) {
  try {
    final m = jsonDecode(payload) as Map<String, dynamic>;
    if (m['type'] == callPromptType) return;
    // A download notification opens the saved file directly, not a session.
    if (m['type'] == 'download') {
      final path = m['path'] as String?;
      if (path != null) openLocalFile(path);
      return;
    }
    onNotifTap?.call(m);
  } catch (_) {}
}

Future<bool> notificationsEnabled() async {
  if (!kCanNotify) return false;
  final sp = await SharedPreferences.getInstance();
  return sp.getBool(_prefEnabled) ?? false;
}

/// Enable/disable session watching. Returns an error string, or null on success.
Future<String?> setNotificationsEnabled(bool on) async {
  if (!kCanNotify) return 'Notifications are not supported here.';
  final sp = await SharedPreferences.getInstance();
  if (on) {
    final error = await startWatching();
    if (error != null) return error;
  }
  await sp.setBool(_prefEnabled, on);
  await scheduleAndroidReconciliation();
  return null;
}

/// Start the watcher (idempotent). Returns an error string or null.
Future<String?> startWatching() async {
  if (kMobile) {
    final ios = _mainNotif.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (await ios?.requestPermissions(alert: true, sound: true) == false) {
      return 'Notifications are off for Snippet. Turn them on in Settings.';
    }
    final android = _mainNotif.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (await android?.requestNotificationsPermission() == false) {
      return 'Notification permission denied.';
    }
    await android?.createNotificationChannel(const AndroidNotificationChannel(
        _needsInputChannel, 'Needs input',
        description: 'Sessions waiting for input',
        importance: Importance.high));
    await android?.createNotificationChannel(const AndroidNotificationChannel(
        _callChannel, 'Conversations',
        description: 'Asks before Snippet takes notes on a call',
        importance: Importance.high));
    await android?.createNotificationChannel(const AndroidNotificationChannel(
        _messagesChannel, 'Messages',
        description: 'Messages agents send you',
        importance: Importance.defaultImportance));
    await android?.createNotificationChannel(const AndroidNotificationChannel(
        _alertChannel, 'Updates',
        description: 'Session activity',
        importance: Importance.defaultImportance));
    unawaited(syncSavedNotifications().catchError((Object _) {}));
    return null;
  }
  if (kMacOS) {
    final darwin = _mainNotif.resolvePlatformSpecificImplementation<
        MacOSFlutterLocalNotificationsPlugin>();
    await darwin?.requestPermissions(alert: true, badge: true, sound: true);
    unawaited(syncSavedNotifications().catchError((Object _) {}));
    return null;
  }
  return 'Notifications are not supported here.';
}

/// Resume the watcher on app launch if the user had it enabled.
Future<void> resumeWatchingIfEnabled() async {
  if (!kCanNotify) return;
  if (await notificationsEnabled()) {
    await startWatching();
  }
}

// Tell the watcher whether the app is foreground and which session is open, so it
// can suppress a notification the user is already looking at.
Timer? _foregroundHeartbeat;
Future<void> _foregroundWrites = Future<void>.value();

void _writeForegroundLease() {
  final fg = notificationAppForeground;
  final key = fg ? visibleNotificationSession.value : null;
  _foregroundWrites = _foregroundWrites.catchError((Object _) {}).then(
      (_) async =>
          (await NotificationInbox.open()).setForeground(fg, visibleKey: key));
  unawaited(_foregroundWrites.catchError((Object _) {}));
}

void reportVisibleNotificationSession(String? instance, String? session) {
  final key = notificationAppForeground && instance != null && session != null
      ? notificationSessionKey(instance, session)
      : null;
  if (visibleNotificationSession.value == key) return;
  visibleNotificationSession.value = key;
  if (kMobile) _writeForegroundLease();
  if ((kMobile || kMacOS) && session != null) {
    unawaited(_cancelSessionNotification(instance, session));
  }
}

/// Removes one posted notification, if it is still showing.
Future<void> cancelNotificationById(int id) async {
  if (!kCanNotify) return;
  try {
    await _mainNotif.cancel(id: id);
  } catch (_) {}
}

/// Cancels posted notifications whose payload carries one of [ids]. A
/// stacked chat or session alert carries its newest notification's id.
Future<void> cancelNotificationsWithIds(Set<String> ids) async {
  if (ids.isEmpty || (!kCanNotify && !kMacOS)) return;
  try {
    final plugin = _mainNotif;
    for (final item in await plugin.getActiveNotifications()) {
      final raw = item.payload;
      if (raw == null || item.id == null) continue;
      final data = jsonDecode(raw);
      if (data is Map && ids.contains('${data['notification_id'] ?? ''}')) {
        await plugin.cancel(id: item.id!);
      }
    }
  } catch (_) {}
}

Future<void> _cancelSessionNotification(
    String? instance, String session) async {
  try {
    final plugin = _mainNotif;
    final active = await plugin.getActiveNotifications();
    for (final item in active) {
      final raw = item.payload;
      if (raw == null) continue;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (_sessionOf(data) == session &&
          (instance == null || data['url'] == instance)) {
        if (item.id != null) await plugin.cancel(id: item.id!);
      }
    }
  } catch (_) {}
}

void reportForeground(bool fg) {
  notificationAppForeground = fg;
  if (!fg) visibleNotificationSession.value = null;
  if (kMobile) {
    _foregroundHeartbeat?.cancel();
    _writeForegroundLease();
    if (fg) {
      _foregroundHeartbeat = Timer.periodic(
          const Duration(seconds: 20), (_) => _writeForegroundLease());
    }
  }
  if (fg) unawaited(syncSavedNotifications().catchError((Object _) {}));
}
