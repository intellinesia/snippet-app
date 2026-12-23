import 'package:flutter/material.dart';

import '../../api.dart';
import '../../desktop_layout.dart'
    show SettingsChromeScope, SettingsReadingColumn;
import '../../screens/agent_wake_panel.dart';
import '../reader/reader_header.dart';

enum WakeEditMode { edit, create, page }

/// The owner's wake form, in the reader. Saving or leaving the form goes back
/// to the wake.
class WakeEditor extends StatefulWidget {
  const WakeEditor({
    super.key,
    required this.client,
    required this.owner,
    required this.name,
    required this.wake,
    this.title,
    required this.mode,
    required this.onDone,
    required this.onChanged,
  });

  final DaemonClient client;
  final String owner;
  final String name;
  final String? wake;

  /// The wake's name, or when it runs.
  final String? title;
  final WakeEditMode mode;
  final VoidCallback onDone;
  final VoidCallback onChanged;

  @override
  State<WakeEditor> createState() => _WakeEditorState();
}

class _WakeEditorState extends State<WakeEditor> {
  final _form = AgentWakeEdit();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    if (widget.mode != WakeEditMode.page) _form.addListener(_follow);
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  /// The form shows Edit while it is closed: once to open it, and again when
  /// it has been saved or cancelled.
  void _follow() {
    if (!mounted) return;
    if (!_form.shown) {
      _open = true;
    } else if (_open) {
      widget.onDone();
    } else if (widget.mode == WakeEditMode.edit) {
      _form.start();
    }
  }

  void _changed() {
    widget.onChanged();
    if (widget.mode != WakeEditMode.page) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReaderHeader(
            leading: [
              ReaderIconButton('back',
                  key: const Key('wake-edit-back'),
                  tooltip: 'Back to wakes',
                  onTap: widget.onDone),
            ],
            title: switch (widget.mode) {
              WakeEditMode.create => 'New wake for ${widget.name}',
              WakeEditMode.edit => widget.title ?? 'Edit wake',
              WakeEditMode.page => 'Wakes for ${widget.name}',
            },
            detail: widget.mode == WakeEditMode.edit
                ? 'Edit wake for ${widget.name}'
                : null,
          ),
          Expanded(
            child: SettingsChromeScope(
              child: SettingsReadingColumn(children: [
                AgentWakePanel(
                  client: widget.client,
                  owner: widget.owner,
                  name: widget.name,
                  wakeName: widget.wake,
                  create: widget.mode == WakeEditMode.create,
                  edit: widget.mode == WakeEditMode.page ? null : _form,
                  onChanged: _changed,
                ),
              ]),
            ),
          ),
        ],
      );
}
