import 'package:flutter/widgets.dart';

import 'desktop_layout.dart' show SettingsChromeScope;
import 'platform.dart';
import 'widgets.dart' show confirmAction;

Future<bool> _confirmDiscard(BuildContext context) => confirmAction(
      context,
      title: 'Discard changes?',
      body: 'Your edits here have not been saved.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
    );

/// Desktop Settings: asks before a way out drops an edit that wasn't saved.
class SettingsGuard {
  final _drafts = <SettingsDraft>{};
  bool _asking = false;

  bool get dirty => _drafts.any((d) => d.draftDirty);

  Future<void> leave(VoidCallback go) async {
    final dirty = [
      for (final d in _drafts)
        if (d.mounted && d.draftDirty) d
    ];
    if (dirty.isEmpty) return go();
    if (_asking) return;
    _asking = true;
    final bool discard;
    try {
      discard = await _confirmDiscard(dirty.first.context);
    } finally {
      _asking = false;
    }
    if (!discard) return;
    for (final d in dirty) {
      if (d.mounted) d.discardDraft();
    }
    go();
  }
}

/// A Settings page or form that holds text until it is saved.
mixin SettingsDraft<T extends StatefulWidget> on State<T> {
  SettingsGuard? _guard;

  bool get draftDirty;

  void discardDraft();

  /// Desktop: runs [go] now, or once the user agrees to lose this edit.
  Future<void> leaveDraft(VoidCallback go) async {
    if (!kMobile && draftDirty) {
      if (!await _confirmDiscard(context) || !mounted) return;
      discardDraft();
    }
    go();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next =
        kMobile ? null : SettingsChromeScope.breadcrumbOf(context)?.guard;
    if (next == _guard) return;
    _guard?._drafts.remove(this);
    _guard = next?.._drafts.add(this);
  }

  @override
  void dispose() {
    _guard?._drafts.remove(this);
    super.dispose();
  }
}
