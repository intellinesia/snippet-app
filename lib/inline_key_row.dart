import 'package:flutter/material.dart';

import 'platform.dart';
import 'settings_form.dart';
import 'settings_guard.dart';
import 'settings_saves.dart';
import 'theme.dart';
import 'widgets.dart';

class InlineKeyRow extends StatefulWidget {
  const InlineKeyRow({
    super.key,
    required this.label,
    required this.keySet,
    required this.hint,
    required this.onSave,
    this.busy = false,
    this.optional = false,
    this.icon,
  });
  final String label;
  final bool keySet;
  final String hint;

  /// On desktop this throws when the key wasn't saved.
  final Future<void> Function(String key) onSave;
  final bool busy;
  final bool optional;

  /// Leading glyph name for the grouped row.
  final String? icon;

  @override
  State<InlineKeyRow> createState() => _InlineKeyRowState();
}

class _InlineKeyRowState extends State<InlineKeyRow>
    with SettingsDraft, SettingsSaves {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;

  @override
  bool get draftDirty => _editing && _ctl.text.trim().isNotEmpty;

  @override
  void discardDraft() => _close();

  void _close() => setState(() {
        _ctl.clear();
        _editing = false;
      });

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final k = _ctl.text.trim();
    if (k.isEmpty) return kMobile ? null : _focus.requestFocus();
    if (!kMobile) {
      await saveRow('key', null, () async {
        await widget.onSave(k);
        if (mounted) _close();
      });
      return;
    }
    await widget.onSave(k);
    if (mounted) {
      _ctl.clear();
      setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_editing) {
      return SettingsPickerRow<void>(
        label: widget.label,
        icon: widget.icon,
        value: widget.keySet ? 'Set' : 'Not set',
        enabled: !widget.busy,
        onTap: () => setState(() => _editing = true),
      );
    }
    final form = Padding(
      padding: EdgeInsets.symmetric(
          horizontal: kMobile ? S.s16 : S.of(14),
          vertical: kMobile ? S.s12 : S.of(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.keySet ? 'Replace ${widget.label}' : widget.label,
            style: sans(kMobile ? 15 : 13, color: AppColors.fg1)),
        SizedBox(height: S.s8),
        TextField(
          controller: _ctl,
          focusNode: _focus,
          onChanged: (_) => clearSave('key'),
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _submit(),
          style: sans(kMobile ? 15 : 13, color: AppColors.fg1),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: sans(kMobile ? 14 : 13, color: AppColors.fg3),
            filled: true,
            fillColor: AppColors.surface2,
            contentPadding:
                EdgeInsets.symmetric(horizontal: S.s12, vertical: S.of(10)),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.md),
                borderSide: BorderSide.none),
          ),
        ),
        SizedBox(height: S.s8),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          Btn('Cancel',
              small: true,
              variant: BtnVariant.secondary,
              onTap: _close),
          SizedBox(width: S.s8),
          Btn('Save key',
              small: true,
              busy: savingRow('key'),
              onTap: widget.busy ? null : _submit),
        ]),
      ]),
    );
    return kMobile ? form : savedRow('key', form);
  }
}
