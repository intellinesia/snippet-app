import 'package:flutter/widgets.dart';

import 'settings_form.dart' show SettingsFailed, SettingsRowSaving;

class _RowSave {
  _RowSave(this.value, this.send);
  final Object? value;
  final Future<void> Function() send;
  Object? error;
}

/// Desktop Settings rows that save as soon as they change: the new value shows
/// while it is being saved, and goes back with a Retry if it wasn't.
mixin SettingsSaves<T extends StatefulWidget> on State<T> {
  final _rowSaves = <Object, _RowSave>{};
  final _rowNodes = <Object, FocusNode>{};

  // Replies carry whole settings, so an older one must not land last.
  Future<void> _lastSave = Future.value();

  bool savingRow(Object row) => switch (_rowSaves[row]) {
        final s? => s.error == null,
        _ => false,
      };

  /// What [row] shows: the value on its way, or else [saved].
  V shownValue<V>(Object row, V saved) =>
      savingRow(row) ? _rowSaves[row]!.value as V : saved;

  void clearSave(Object row) {
    if (_rowSaves.containsKey(row)) setState(() => _rowSaves.remove(row));
  }

  /// [send] saves and then stores what the service confirmed.
  Future<bool> saveRow(
      Object row, Object? value, Future<void> Function() send) async {
    final save = _RowSave(value, send);
    setState(() => _rowSaves[row] = save);
    final run = _lastSave.then((_) => mounted ? send() : null);
    _lastSave = run.then((_) {}, onError: (_) {});
    try {
      await run;
      if (mounted && identical(_rowSaves[row], save)) {
        setState(() => _rowSaves.remove(row));
      }
      return true;
    } catch (e) {
      if (mounted && identical(_rowSaves[row], save)) {
        setState(() => save.error = e);
      }
      return false;
    }
  }

  /// What to show elsewhere when [row] itself is not on the page.
  Widget? rowFailure(Object row, String failed) {
    final error = _rowSaves[row]?.error;
    return error == null
        ? null
        : Semantics(
            liveRegion: true,
            child: SettingsFailed(failed,
                error: error, onRetry: () => _retry(row)),
          );
  }

  void _retry(Object row) {
    final save = _rowSaves[row];
    if (save == null) return;
    // The button is about to go; leave the keyboard on the row it was for.
    final node = _rowNodes[row];
    if (node != null && node.hasFocus) {
      node.traversalDescendants.firstOrNull?.requestFocus();
    }
    saveRow(row, save.value, save.send);
  }

  Widget savedRow(Object row, Widget child,
      {String failed = "Couldn't save"}) {
    return Focus(
      focusNode: _rowNodes[row] ??=
          FocusNode(skipTraversal: true, canRequestFocus: false),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRowSaving(
              saving: savingRow(row), child: child),
          if (rowFailure(row, failed) case final note?) note,
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (final n in _rowNodes.values) {
      n.dispose();
    }
    super.dispose();
  }
}
