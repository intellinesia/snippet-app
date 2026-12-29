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
