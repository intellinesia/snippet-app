import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// Small bridge to macOS system state that the Flutter engine does not expose.
/// Every call is a no-op off macOS and every plugin failure is swallowed: the
/// Linux audit harness overrides the target platform without a native runner.
class MacOSSystem {
  MacOSSystem._();

  static const channel = MethodChannel('snippet/macos_system');

  /// Whether the window is in full screen, where AppKit hides the window
  /// buttons. Read once on first use, then kept by the window's own word.
  static ValueListenable<bool> get fullScreen {
    if (!_watching) {
      _watching = true;
      if (kMacOS) {
        channel.setMethodCallHandler((call) async {
          if (call.method == 'fullScreen') {
            _fullScreen.value = (call.arguments as Map?)?['on'] == true;
          }
          return null;
        });
        unawaited(() async {
          try {
            _fullScreen.value =
                await channel.invokeMethod<bool>('isFullScreen') ?? false;
          } catch (_) {}
        }());
      }
    }
    return _fullScreen;
  }

  static final _fullScreen = ValueNotifier(false);
  static bool _watching = false;

  /// Sets the AppKit window appearance. `system` clears the override so open
  /// panels, menus and native tooltips follow the Mac itself.
  static Future<void> setWindowAppearance(String mode) async {
    if (!kMacOS) return;
    try {
      await channel.invokeMethod<void>(
          'setWindowAppearance', {'mode': mode});
    } catch (_) {}
  }

  /// Whether the Mac is configured for a 24-hour clock, or null when the
  /// native runner cannot answer (tests and the Linux macOS harness).
  static Future<bool?> uses24HourClock() async {
    if (!kMacOS) return null;
    try {
      return await channel.invokeMethod<bool>('uses24HourClock');
    } catch (_) {
      return null;
    }
  }

  /// Keeps the native traffic-light container centred in Flutter's
  /// title strip. Off macOS (or in the audit harness) this is a no-op.
  static Future<void> setTitlebarHeight(double height) async {
    if (!kMacOS) return;
    try {
      await channel.invokeMethod<void>('setTitlebarHeight', {
        'height': height,
      });
    } catch (_) {}
  }

  static double? _lastTitlebarHeight;

  static void resetForTest() => _lastTitlebarHeight = null;

  /// Convenience fire-and-forget wrapper for theme-change paths.
  static void syncWindowAppearance(String mode) {
    unawaited(setWindowAppearance(mode));
  }

  /// Fire-and-forget, with duplicate builds deduplicated.
  static void syncTitlebarHeight(double height) {
    if ((_lastTitlebarHeight ?? -1) == height) return;
    _lastTitlebarHeight = height;
    unawaited(setTitlebarHeight(height));
  }
}
