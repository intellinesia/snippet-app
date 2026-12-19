import 'package:flutter/foundation.dart';

import 'status.dart';

/// Read-only presentation source for the old Ambient history surfaces.
/// The Duplex experiment has its own explicit capture controller.
abstract class AmbientControl implements Listenable {
  AmbientStatus get status;
  bool get running;
  ValueListenable<AmbientStateEvent?>? get stateListenable => null;
  bool get supportsMute => false;
  bool get muted => false;
  Future<void> toggleMute() async {}
  Future<void> stop();
}

class AmbientController extends ChangeNotifier implements AmbientControl {
  AmbientController._();
  static final AmbientController instance = AmbientController._();

  @override
  AmbientStatus get status => const AmbientStatus();

  @override
  bool get running => false;

  @override
  ValueListenable<AmbientStateEvent?>? get stateListenable => null;

  @override
  bool get supportsMute => false;

  @override
  bool get muted => false;

  @override
  Future<void> toggleMute() async {}

  @override
  Future<void> stop() async {}
}
