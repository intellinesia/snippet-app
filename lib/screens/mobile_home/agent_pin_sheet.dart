import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../components.dart';
import '../../dialog_widgets.dart';
import '../../models.dart';
import '../../pins.dart';
import '../../toast.dart';
import '../../widgets.dart' show holdHaptic;

/// Press and hold on a phone agent row or tile: one action, Pin or Unpin,
/// in the same sheet session rows use. Pins live in [Pins] under [host].
Future<void> showAgentPinSheet(BuildContext context, CoordinationAgent a,
    {required String host}) async {
  holdHaptic();
  final pinned = Pins.instance.isPinned(Pins.agent, a.id, host: host);
  final pick = await showAppSheet<bool>(context,
      title: a.shortName,
      child: Builder(
        builder: (ctx) => SheetActions([
          SheetAction(pinned ? 'pin-off' : 'pin', pinned ? 'Unpin' : 'Pin',
              () => Navigator.pop(ctx, true),
              detail: pinned
                  ? 'Take it out of Pinned'
                  : 'Show it under Pinned'),
        ]),
      ));
  if (pick != true || !context.mounted) return;
  await _setPin(context, a, host: host, pin: !pinned);
}

/// Names Pin or Unpin to screen readers on a row that also has press and hold.
Widget agentPinSemantics(BuildContext context, CoordinationAgent a,
    {Key? key, required String host, required Widget child}) {
  final pinned = Pins.instance.isPinned(Pins.agent, a.id, host: host);
  return Semantics(
    key: key,
    customSemanticsActions: {
      CustomSemanticsAction(label: pinned ? 'Unpin' : 'Pin'): () =>
          _setPin(context, a, host: host, pin: !pinned),
    },
    child: child,
  );
}

Future<void> _setPin(BuildContext context, CoordinationAgent a,
    {required String host, required bool pin}) async {
  // Already as asked, perhaps changed meanwhile: a toggle would undo it.
  if (Pins.instance.isPinned(Pins.agent, a.id, host: host) == pin) return;
  try {
    await Pins.instance.toggle(Pins.agent, a.id, host: host, strict: true);
  } on PinSaveError {
    if (context.mounted) {
      toast(
          context,
          pin
              ? "Couldn't pin ${a.shortName}"
              : "Couldn't unpin ${a.shortName}",
          danger: true);
    }
  }
}
