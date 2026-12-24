import 'dart:async';
import 'dart:convert';

import 'api.dart';
import 'approval_answers.dart';
import 'models.dart';
import 'platform.dart';
import 'store.dart';

/// A decision or reply sent from outside the session screen (toast, notch,
/// OS notification action).
sealed class QuickAction {
  const QuickAction();
  Map<String, dynamic> frame(String nonce);
}

class QuickReply extends QuickAction {
  const QuickReply(this.text, {this.via});
  final String text;
  final String? via;
  @override
  Map<String, dynamic> frame(String nonce) => {
        'kind': 'user_message',
        'value': text,
        'nonce': nonce,
        if (via != null) 'via': via,
      };
}

class QuickAnswer extends QuickAction {
  const QuickAnswer(this.text, {this.via});
  final String text;
  final String? via;
  @override
  Map<String, dynamic> frame(String nonce) => {
        'kind': 'answer',
        'value': text,
        'nonce': nonce,
        if (via != null) 'via': via,
      };
}

class QuickApprove extends QuickAction {
  const QuickApprove({this.via});
  final String? via;
  @override
  Map<String, dynamic> frame(String nonce) => {
        'kind': 'approve',
        'nonce': nonce,
        if (via != null) 'via': via,
      };
}

/// Approves and grants the request's session allow-rule; the daemon treats it
/// as a plain approve when the request offered no rule.
class QuickApproveRule extends QuickAction {
  const QuickApproveRule({this.via});
  final String? via;
  @override
  Map<String, dynamic> frame(String nonce) => {
        'kind': 'approve_rule',
        'nonce': nonce,
        if (via != null) 'via': via,
      };
}

class QuickInterrupt extends QuickAction {
  const QuickInterrupt();
  @override
  Map<String, dynamic> frame(String nonce) =>
      {'kind': 'interrupt', 'nonce': nonce};
}

class QuickDeny extends QuickAction {
  const QuickDeny({this.via});
  final String? via;
  @override
  Map<String, dynamic> frame(String nonce) => {
        'kind': 'deny',
        'nonce': nonce,
        if (via != null) 'via': via,
      };
}

int _nonceCounter = 0;

/// Resolves the machine from a notification payload (`url`, then `name`, then
/// the only saved machine), the same order the shell uses for taps.
Future<Instance?> resolveInstanceForPayload(Map<String, dynamic> payload,
    {InstanceStore? store}) async {
  final items = await (store ?? InstanceStore()).load();
  final url = '${payload['url'] ?? ''}';
  final name = '${payload['name'] ?? ''}';
  return items.where((i) => url.isNotEmpty && i.url == url).firstOrNull ??
      items.where((i) => name.isNotEmpty && i.name == name).firstOrNull ??
      (items.length == 1 ? items.first : null);
}

/// The approval an alert or card was raised for, as the service names it.
String? approvalRequestId(Object? attention) {
  if (attention is! Map || attention['type'] != 'approval') return null;
  final id = '${attention['id'] ?? ''}';
  return id.isEmpty ? null : id;
}

/// False when [session] now waits on something other than [requestId]. A
/// session missing from the list cannot be checked here.
Future<bool> _stillWaitingOn(
    DaemonClient client, String session, String requestId) async {
  final now =
      (await client.sessions()).where((s) => s.id == session).firstOrNull;
  if (now == null) return true;
  final id = approvalRequestId(now.attention);
  // An older service lists the approval without its id.
  return id == requestId ||
      (id == null && now.attention?['type'] == 'approval');
}

/// Whether [session] has moved on from [requestId]: being sent is not being
/// answered. False too when the service cannot be asked.
Future<bool> _movedOn(
    DaemonClient client, String session, String requestId) async {
  for (final wait in const [300, 700, 1500, 3000, 5000]) {
    await Future<void>.delayed(Duration(milliseconds: wait));
    try {
      final list =
          await client.sessions().timeout(const Duration(seconds: 5));
      final now = list.where((s) => s.id == session).firstOrNull;
      if (approvalRequestId(now?.attention) != requestId) return true;
    } catch (_) {}
  }
  return false;
}

/// The session a notification is about.
String payloadSession(Map<String, dynamic> payload) {
  final dest = payload['destination'];
  return '${payload['session'] ?? (dest is Map ? dest['session'] ?? dest['id'] : '') ?? ''}';
}

/// Opens a short-lived `/attach` socket, sends one frame and closes. The
/// daemon applies frames on receipt and dedupes by nonce, so a retry from the
/// session screen can't double-apply. A decision made for [requestId] is not
/// sent once the session has moved on to another request. On desktop it is also
/// shared with every other copy of the request, and true only once answered.
Future<bool> quickSend({
  required DaemonClient client,
  required String session,
  required QuickAction action,
  String? requestId,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final decides = action is QuickApprove ||
      action is QuickApproveRule ||
      action is QuickDeny;
  Future<bool> send() => _sendOnce(
      client: client,
      session: session,
      action: action,
      requestId: decides ? requestId : null,
      timeout: timeout);
  if (kMobile || !decides || requestId == null || session.isEmpty) {
    return send();
  }
  final kind = '${action.frame('')['kind']}';
  final answers = ApprovalAnswers.instance;
  final answer = answers.start(session, requestId, kind);
  if (answer == null) {
    final other = answers.of(session, requestId);
    return other != null && other.kind == kind && await other.arrived;
  }
  final ok = await send() && await _movedOn(client, session, requestId);
  answers.finish(answer, arrived: ok);
  return ok;
}

Future<bool> _sendOnce({
  required DaemonClient client,
  required String session,
  required QuickAction action,
  required String? requestId,
  required Duration timeout,
}) async {
  if (session.isEmpty) return false;
  final nonce =
      'q${++_nonceCounter}-${DateTime.now().microsecondsSinceEpoch}';
  try {
    if (requestId != null &&
        !await _stillWaitingOn(client, session, requestId).timeout(timeout)) {
      return false;
    }
    final ch = client.attach(session, packed: true);
    await ch.ready.timeout(timeout);
    ch.sink.add(jsonEncode({
      ...action.frame(nonce),
      if (requestId != null) 'request_id': requestId,
    }));
    // Wait for the first server frame so the send is flushed before closing.
    await ch.stream.first.timeout(timeout, onTimeout: () => null);
    await ch.sink.close();
    return true;
  } catch (_) {
    return false;
  }
}

/// Payload-driven convenience used by every notification surface.
Future<bool> quickSendForPayload(
    Map<String, dynamic> payload, QuickAction action) async {
  final instance = await resolveInstanceForPayload(payload);
  if (instance == null) return false;
  return quickSend(
    client: DaemonClient(instance.url, instance.token),
    session: payloadSession(payload),
    action: action,
    requestId: approvalRequestId(payload['attention']),
  );
}
