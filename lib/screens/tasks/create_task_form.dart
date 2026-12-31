import 'package:flutter/material.dart';

import '../../error_text.dart';
import '../../api.dart';
import '../../mochi.dart';
import '../../models.dart';
import '../../plain_error.dart';
import '../../platform.dart';
import '../../settings_form.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../../tap_detector.dart';
import '../../fill_decoration.dart';

/// A new task goes to Lead as a request: it files the task, picks
/// or starts the session, and offers it to the chosen agent.
class CreateTaskForm extends StatefulWidget {
  const CreateTaskForm({
    super.key,
    required this.client,
    this.onCreated,
  });
  final DaemonClient client;
  final VoidCallback? onCreated;

  @override
  State<CreateTaskForm> createState() => _CreateTaskFormState();
}

class _CreateTaskFormState extends State<CreateTaskForm> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  List<CoordinationAgent> _agents = const [];
  String? _agentId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAgents();
  }

  Future<void> _loadAgents() async {
    try {
      final all = await widget.client.coordinationAgents();
      if (!mounted) return;
      setState(() => _agents = [
            for (final a in all)
              if (!a.isLead) a
          ]);
    } catch (_) {}
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  String _name(CoordinationAgent a) =>
      a.humanName;

  Future<void> _submit() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    final agent = _agents.where((a) => a.id == _agentId).firstOrNull;
    final briefing = _description.text.trim();
    final body = [
      'New task from the Tasks board. File it, then pick or start the session '
          'it should run in and offer it to the agent.',
      '',
      'Title: $title',
      'Agent: ${agent == null ? 'your call' : '${_name(agent)} (${agent.id})'}',
      if (briefing.isNotEmpty) ...['', 'Briefing:', briefing],
    ].join('\n');
    setState(() {
      _busy = true;
      _error = null;
    });
    final root = Navigator.of(context, rootNavigator: true).context;
    try {
      await widget.client.sendAgentMessage(
        toAgentId: 'lead',
        body: body,
        idempotencyKey: 'new-task-${title.hashCode}-${DateTime.now().minute}',
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = "Couldn't reach Lead: ${thrownText(e)}";
        });
      }
      return;
    }
    if (!mounted) return;
    if (widget.onCreated != null) {
      widget.onCreated!();
    } else {
      Navigator.of(context).pop(true);
    }
    if (root.mounted) toast(root, 'Sent to Lead');
  }

  Widget _agentChip({
    required String id,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    if (!kMobile) {
      return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : onTap,
          child: AnimatedContainer(
            duration: Motion.fast,
            height: PaneRow.pill,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: FillDecoration(
              color: selected ? PaneRow.plate : Grouped.card,
              border: Border.all(
                  color: selected ? AppColors.lineStrong : Grouped.cardBorder),
              borderRadius: BorderRadius.circular(PaneRow.radius),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AgentMochi(id, size: 15),
              const SizedBox(width: 6),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(12,
                      color: selected ? PaneRow.labelOn : PaneRow.labelOff)),
            ]),
          ),
        ),
      );
    }
    return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : onTap,
          child: SizedBox(
            width: 64,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 44,
                height: 44,
                decoration: FillDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.fg1.withValues(alpha: 0.06),
                  border: Border.all(
                    color: selected ? AppColors.accent : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Center(child: AgentMochi(id, size: 24)),
              ),
              SizedBox(height: S.s6),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: sans(11,
                      color: selected ? AppColors.fg1 : AppColors.fg3)),
            ]),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding:
            EdgeInsets.fromLTRB(kMobile ? 16 : 12, 4, kMobile ? 16 : 12, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(
              controller: _title,
              label: 'Title',
              hint: 'Ship the coordinator panel',
              autofocus: true,
            ),
            SizedBox(height: S.s16),
            Text('Who', style: sans(12, weight: W.label, color: AppColors.fg3)),
            SizedBox(height: S.s8),
            if (kMobile)
              SizedBox(
                height: 66,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _agentChip(
                      id: 'lead',
                      label: 'Lead picks',
                      selected: _agentId == null,
                      onTap: () => setState(() => _agentId = null),
                    ),
                    for (final a in _agents)
                      _agentChip(
                        id: a.id,
                        label: _name(a),
                        selected: _agentId == a.id,
                        onTap: () => setState(() => _agentId = a.id),
                      ),
                  ],
                ),
              )
            else
              Wrap(spacing: 6, runSpacing: 6, children: [
                _agentChip(
                  id: 'lead',
                  label: 'Lead picks',
                  selected: _agentId == null,
                  onTap: () => setState(() => _agentId = null),
                ),
                for (final a in _agents)
                  _agentChip(
                    id: a.id,
                    label: _name(a),
                    selected: _agentId == a.id,
                    onTap: () => setState(() => _agentId = a.id),
                  ),
              ]),
            SizedBox(height: S.s16),
            AppField(
              controller: _description,
              label: 'Briefing',
              hint: 'Goal, what done looks like, and the context it needs.',
              minLines: 4,
              maxLines: 8,
            ),
            if (_error != null) ...[
              SizedBox(height: S.s8),
              ErrorText(_error!,
                  style:
                      sans(12, color: kMobile ? AppColors.run : AppColors.fg2)),
            ],
            SizedBox(height: S.s12),
            Text(
              'Lead files it, picks or starts the session, and '
              'hands it over.',
              style: sans(12, color: AppColors.fg3, height: 1.45),
            ),
            SizedBox(height: S.s12),
            Btn('Send to Lead', busy: _busy,
              small: !kMobile,
              full: true,
              icon: 'send',
              onTap: _submit,
            ),
          ],
        ),
      );
}
