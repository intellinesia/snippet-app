import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'open_thread.dart';
import 'open_thread_sheets.dart';
import '../swr.dart' show DeviceEventHub;
import '../plain_error.dart';

const _stateWords = {
  'open': 'Open',
  'asked': 'Asked',
  'tasked': 'In a task',
  'done': 'Done',
  'dropped': 'Dropped',
  'dormant': 'Dormant',
};

/// A chase post: the agent's note, then one compact row per open thread with
/// Do it, Later and Drop. A tap posts against the version the post carried;
/// the daemon answers 409 when the thread moved on.
class OpenThreadChaseCard extends StatefulWidget {
  const OpenThreadChaseCard(
      {super.key,
      required this.event,
      required this.items,
      required this.client});

  final CoordinationEvent event;
  final List<ChaseItem> items;
  final DaemonClient client;

  @override
  State<OpenThreadChaseCard> createState() => _OpenThreadChaseCardState();
}

class _OpenThreadChaseCardState extends State<OpenThreadChaseCard> {
  final _keys = RequestKeys();
  final _pending = <String>{};
  final _outcome = <String, String>{};
  final _checked = <String>{};
  StreamSubscription<Map<String, dynamic>>? _events;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant OpenThreadChaseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.event.eventId != widget.event.eventId) {
      _events?.cancel();
      _outcome.clear();
      _checked.clear();
      _subscribe();
    }
  }

  void _subscribe() {
    _events = widget.client.deviceEvents.stream.listen((frame) {
      final kind = frame['kind'];
      if (kind == DeviceEventHub.reconnected ||
          (kind == 'open_thread' &&
              widget.items.any((item) => item.id == frame['id']))) {
        unawaited(_refresh());
      }
    });
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final eventId = widget.event.eventId;
    final thread = widget.event.threadId;
    final results = await Future.wait([
      for (final item in widget.items)
        () async {
          try {
            return (item, await widget.client.openThreadById(item.id));
          } catch (_) {
            // Don't silently remove working actions on an older or offline daemon.
            return (item, null as OpenThread?);
          }
        }(),
    ]);
    if (!mounted || generation != _generation) return;
    setState(() {
      for (final (posted, current) in results) {
        _checked.add(posted.id);
        if (current == null || current.isCurrentChase(posted, eventId, thread)) {
          continue;
        }
        final state = _stateWords[current.state];
        _outcome.putIfAbsent(posted.id, () => current.state == 'asked'
            ? 'Question changed'
            : state == null ? 'No longer pending' : 'No longer pending · $state');
      }
    });
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _act(ChaseItem item, String action) async {
    if (_pending.contains(item.id) || _outcome.containsKey(item.id)) return;
    final input = await collectActionInput(context, action, item.title);
    if (input == null || !mounted) return;
    final key = _keys.take(item.id, '$action|${input.toString()}');
    setState(() => _pending.add(item.id));
    try {
      final next = await widget.client.decideOpenThread(item.id,
          action: action,
          version: item.version,
          cycle: item.cycle,
          requestKey: key,
          askedMessage: widget.event.eventId,
          threadId: widget.event.threadId,
          postedVersion: item.version,
          until: input['until'],
          reason: input['reason']);
      _keys.settle(item.id);
      if (mounted) {
        setState(() => _outcome[item.id] =
            outcomeText(action, at: next.notBefore ?? next.nextTime));
      }
    } on OpenThreadConflict catch (c) {
      _keys.settle(item.id);
      if (mounted) {
        final now = c.item == null ? null : _stateWords[c.item!.state];
        setState(() => _outcome[item.id] =
            now == null ? 'Changed since' : 'Changed since · $now');
      }
    } catch (e) {
      if (!isTransientFailure(e)) _keys.settle(item.id);
      if (mounted) {
        toast(
            context,
            isTransientFailure(e)
                ? 'No answer yet. Tap again to retry safely.'
                : thrownText(e),
            danger: true);
      }
    } finally {
      if (mounted) setState(() => _pending.remove(item.id));
    }
  }

  Widget _row(ChaseItem item) {
    final done = _outcome[item.id];
    final busy = _pending.contains(item.id) || !_checked.contains(item.id);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title.isEmpty ? 'Open thread' : item.title,
              style: sans(14, weight: FontWeight.w500, color: AppColors.fg1)),
          const SizedBox(height: 6),
          if (done != null)
            Row(children: [
              AppIcon('check', size: 14, color: AppColors.fg3),
              const SizedBox(width: 6),
              Text(done, style: sans(13, color: AppColors.fg3)),
            ])
          else
            Opacity(
              opacity: busy ? 0.5 : 1,
              child: Wrap(spacing: 8, runSpacing: 6, children: [
                Btn('Do it',
                    key: ValueKey('chase-do-${item.id}'),
                    small: true,
                    onTap: busy ? null : () => unawaited(_act(item, 'do'))),
                Btn('Later',
                    key: ValueKey('chase-later-${item.id}'),
                    small: true,
                    variant: BtnVariant.secondary,
                    onTap: busy ? null : () => unawaited(_act(item, 'later'))),
                Btn('Drop',
                    key: ValueKey('chase-drop-${item.id}'),
                    small: true,
                    variant: BtnVariant.secondary,
                    onTap: busy ? null : () => unawaited(_act(item, 'drop'))),
              ]),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = widget.event.body.trim();
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
          kMobile ? 14 : 12, kMobile ? 12 : 10, kMobile ? 14 : 12, 14),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(kMobile ? 18 : 10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (body.isNotEmpty)
            Text(body,
                style: sans(kMobile ? 15 : 13.5,
                    height: 1.35, color: AppColors.fg1)),
          for (final item in widget.items) _row(item),
        ],
      ),
    );
  }
}
