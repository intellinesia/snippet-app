import 'dart:async';

import 'package:flutter/material.dart';

import 'desk_tokens.dart';

/// Which row of a Settings page a search result is on its way to.
class SettingsLanding extends ChangeNotifier {
  String? _row;

  void go(String row) {
    _row = row;
    notifyListeners();
  }

  void cancel() => _row = null;

  bool take(String row) {
    if (_row != row) return false;
    _row = null;
    return true;
  }

  static SettingsLanding? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsLandingScope>()?.landing;
}

class SettingsLandingScope extends InheritedWidget {
  const SettingsLandingScope(
      {super.key, required this.landing, required super.child});
  final SettingsLanding landing;

  @override
  bool updateShouldNotify(SettingsLandingScope old) => landing != old.landing;
}

/// A row a search can land on: it scrolls into view, takes the keyboard and
/// stays filled for two seconds.
class SettingsLandingRow extends StatefulWidget {
  const SettingsLandingRow({super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  State<SettingsLandingRow> createState() => _SettingsLandingRowState();
}

class _SettingsLandingRowState extends State<SettingsLandingRow> {
  final _node = FocusNode(skipTraversal: true, canRequestFocus: false);
  SettingsLanding? _landing;
  Timer? _lit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = SettingsLanding.of(context);
    if (next == _landing) return;
    _landing?.removeListener(_check);
    _landing = next?..addListener(_check);
    _check();
  }

  void _check() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !(_landing?.take(widget.label) ?? false)) return;
        Scrollable.ensureVisible(context, alignment: 0.3);
        _node.traversalDescendants.firstOrNull?.requestFocus();
        _lit?.cancel();
        setState(() => _lit = Timer(const Duration(seconds: 2),
            () => mounted ? setState(() => _lit = null) : null));
      });

  @override
  void dispose() {
    _landing?.removeListener(_check);
    _lit?.cancel();
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        includeSemantics: false,
        child: Stack(clipBehavior: Clip.none, children: [
          if (_lit != null)
            Positioned(
              left: -10,
              right: -10,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: Desk.hoverFill,
                    borderRadius: BorderRadius.circular(7)),
              ),
            ),
          KeyedSubtree(key: const ValueKey('row'), child: widget.child),
        ]),
      );
}
