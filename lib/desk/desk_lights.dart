import 'package:flutter/widgets.dart';

import '../platform.dart';

/// The strip is narrower than the Mac window buttons, so the list's top row
/// starts a little further in to keep clear of them.
class DeskLightsClear extends InheritedWidget {
  const DeskLightsClear({super.key, required this.left, required super.child});

  final double left;

  @override
  bool updateShouldNotify(DeskLightsClear old) => old.left != left;
}

/// Extra left inset for a row level with the Mac window buttons.
double deskTopClear(BuildContext context) {
  if (!kMacOS) return 0;
  return context.dependOnInheritedWidgetOfExactType<DeskLightsClear>()?.left ??
      0;
}

/// Set over the reader while its top row sits in the window-button row: with
/// no list beside it, the tabs move up beside the Mac window buttons and the
/// page's card starts under them. [clear] is how far the row's first control
/// keeps from the reader's left edge to clear the buttons; 0 in full screen.
class DeskLift extends InheritedWidget {
  const DeskLift({super.key, required this.clear, required super.child});

  final double clear;

  static Widget wrap(
          {required bool lifted, required double clear, required Widget child}) =>
      lifted ? DeskLift(clear: clear, child: child) : child;

  /// The lift over [context], or null when the top row is inside the card.
  static DeskLift? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeskLift>();

  @override
  bool updateShouldNotify(DeskLift old) => old.clear != clear;
}
