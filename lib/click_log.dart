import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Set with --dart-define=SNIPPET_CLICK_LOG=true to print every press and
/// what it lands on. Off in every normal build.
const bool kClickLog = bool.fromEnvironment('SNIPPET_CLICK_LOG');

void startClickLog() {
  if (!kClickLog) return;
  GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
    if (event is! PointerDownEvent && event is! PointerUpEvent) return;
    final r = HitTestResult();
    WidgetsBinding.instance
        .hitTestInView(r, event.position, event.viewId);
    final names = <String>[];
    for (final e in r.path) {
      final t = e.target;
      if (t is RenderObject) {
        final who = '${t.debugCreator ?? t.runtimeType}'.split('←').first.trim();
        names.add(who);
      }
      if (names.length >= 5) break;
    }
    debugPrint('snippet click ${event is PointerDownEvent ? 'down' : 'up'} '
        'at ${event.position} buttons ${event.buttons}: ${names.join(' > ')}');
  });
}
