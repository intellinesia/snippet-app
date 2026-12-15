import 'package:flutter/material.dart';

import '../dialog_widgets.dart';
import '../mobile_kit.dart';
import '../platform.dart';
import '../theme.dart';
import '../wake_models.dart' show wakeTime;
import '../widgets.dart';

/// "Tue 09:00" style time for a row; empty when there is none.
String openThreadWhen(DateTime? t, DateTime now) =>
    t == null ? '' : wakeTime(t.millisecondsSinceEpoch ~/ 1000, now);

/// "owner_missed" as "Owner missed".
String parkText(String raw) {
  final s = raw.replaceAll('_', ' ').trim();
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

/// When to look at it again: `1d`, `1w` or an RFC3339 UTC time; null if
/// cancelled.
Future<String?> showLaterSheet(BuildContext context) => showAppSheet<String>(
      context,
      title: 'Later',
      child: Builder(
        builder: (sheet) => MkGroup(flush: true, children: [
          MkGroupRow(
              icon: 'clock',
              label: 'Tomorrow',
              chevron: false,
              onTap: () => Navigator.pop(sheet, '1d')),
          MkGroupRow(
              icon: 'calendar-clock',
              label: 'Next week',
              chevron: false,
              onTap: () => Navigator.pop(sheet, '1w')),
          MkGroupRow(
              icon: 'scheduled',
              label: 'Pick a date',
              chevron: false,
              onTap: () async {
                final now = DateTime.now();
                final day = await showDatePicker(
                  context: sheet,
                  initialDate: now.add(const Duration(days: 2)),
                  firstDate: now.add(const Duration(days: 1)),
                  lastDate: now.add(const Duration(days: 365)),
                );
                if (day == null || !sheet.mounted) return;
                Navigator.pop(sheet, laterAt(day));
              }),
        ]),
      ),
    );

/// A picked day as 09:00 local, in RFC3339 UTC.
String laterAt(DateTime day) =>
    DateTime(day.year, day.month, day.day, 9).toUtc().toIso8601String();

/// A short reason for dropping; null if cancelled.
Future<String?> showDropSheet(BuildContext context) => showAppSheet<String>(
      context,
      title: 'Drop this',
      child: _TextForm(
        hint: 'Why drop it?',
        action: 'Drop',
        danger: true,
        quick: const ['Done already', 'Not needed'],
      ),
    );

/// A new title; null if cancelled.
Future<String?> showEditTitleSheet(BuildContext context, String current) =>
    showAppSheet<String>(
      context,
      title: 'Edit title',
      child: _TextForm(
          hint: 'Title', action: 'Save', initial: current, required: true),
    );

class _TextForm extends StatefulWidget {
  const _TextForm({
    required this.hint,
    required this.action,
    this.initial = '',
    this.quick = const [],
    this.danger = false,
    this.required = true,
  });
  final String hint;
  final String action;
  final String initial;
  final List<String> quick;
  final bool danger;
  final bool required;

  @override
  State<_TextForm> createState() => _TextFormState();
}

class _TextFormState extends State<_TextForm> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _text.text.trim();
    if (v.isEmpty && widget.required) return;
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _text.text.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.quick.isNotEmpty) ...[
          MkGroup(flush: true, children: [
            for (final q in widget.quick)
              MkGroupRow(
                  label: q,
                  chevron: false,
                  onTap: () => Navigator.pop(context, q)),
          ]),
          const SizedBox(height: 12),
        ],
        FieldWell(
          minHeight: kMobile ? 48 : 38,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: TextField(
            controller: _text,
            autofocus: widget.quick.isEmpty,
            cursorColor: AppColors.accent,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
            style: sans(kMobile ? 15 : 13, color: AppColors.fg1),
            decoration: InputDecoration.collapsed(
              hintText: widget.hint,
              hintStyle: sans(kMobile ? 15 : 13, color: AppColors.fg4),
            ),
          ),
        ),
        const SizedBox(height: 16),
        MkBigButton(widget.action,
            danger: widget.danger, onTap: ready ? _submit : null),
      ],
    );
  }
}

/// What an action needs from the user before it can be sent. Returns the
/// extra fields, or null when the user backs out. `do` and `revive` need none.
Future<Map<String, String>?> collectActionInput(
    BuildContext context, String action, String title) async {
  switch (action) {
    case 'later':
      final until = await showLaterSheet(context);
      return until == null ? null : {'until': until};
    case 'drop':
      final reason = await showDropSheet(context);
      return reason == null || reason.isEmpty ? null : {'reason': reason};
    case 'edit':
      final next = await showEditTitleSheet(context, title);
      return next == null || next.isEmpty || next == title
          ? null
          : {'title': next};
    default:
      return const {};
  }
}

const actionLabels = {
  'do': 'Do it',
  'later': 'Later',
  'drop': 'Drop',
  'revive': 'Revive',
  'edit': 'Edit title',
};

const actionIcons = {
  'do': 'check',
  'later': 'clock',
  'drop': 'x',
  'revive': 'undo',
  'edit': 'edit',
};

/// What a settled action did, for a chase card; [at] is the refreshed
/// next check, which `later` names by weekday.
String outcomeText(String action, {DateTime? at}) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return switch (action) {
    'do' => 'Doing it',
    'drop' => 'Dropped',
    'later' => at == null ? 'Later' : 'Later \u00b7 ${days[at.weekday - 1]}',
    _ => actionLabels[action] ?? action,
  };
}
