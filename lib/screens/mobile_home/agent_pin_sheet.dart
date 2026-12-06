import 'package:flutter/material.dart';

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
  if (pick != true) return;
  try {
    await Pins.instance.toggle(Pins.agent, a.id, host: host, strict: true);
  } on PinSaveError {
    if (context.mounted) {
      toast(
          context,
          pinned
              ? "Couldn't unpin ${a.shortName}"
              : "Couldn't pin ${a.shortName}",
          danger: true);
    }
  }
}
