import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'platform.dart';

/// Whether the person is using the app right now: the window's lifecycle and
/// how long ago they last pointed or typed. Polls and animations read it to
/// go quiet when nobody is looking, so an idle app wakes as little as it can.
class AppActivity extends ChangeNotifier {
  AppActivity._();
  static final AppActivity instance = AppActivity._();

  /// After this long without a pointer or key, the app counts as idle.
  static const Duration idleAfter = Duration(minutes: 2);

  AppLifecycleState _state = AppLifecycleState.resumed;
  DateTime _lastInput = clock.now();
  bool _tracking = false;
  Timer? _idleTimer;
  bool _idle = false;

  AppLifecycleState get state => _state;

  /// The window is on screen (focused or not).
  bool get visible =>
      _state == AppLifecycleState.resumed ||
      _state == AppLifecycleState.inactive;

  /// The window is on screen and has focus.
  bool get focused => _state == AppLifecycleState.resumed;

  /// No pointer or key for [idleAfter].
  bool get idle => _idle;

  /// Listens for input. Called once at startup.
  void start() {
    if (_tracking) return;
    _tracking = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent ||
          e is PointerScrollEvent ||
          e is PointerHoverEvent) {
        noteInput();
      }
    });
    HardwareKeyboard.instance.addHandler(_onKey);
    _armIdle();
  }

  bool _onKey(KeyEvent _) {
    noteInput();
    return false;
  }

  /// Records a pointer or key now.
  void noteInput() {
    _lastInput = clock.now();
    if (_idle) {
      _idle = false;
      notifyListeners();
    }
    // Pointer moves arrive by the hundred; the running timer re-checks
    // [_lastInput] when it fires, so it is armed only when none is pending.
    if (_idleTimer?.isActive != true) _armIdle();
  }

  void _armIdle([Duration wait = idleAfter]) {
    _idleTimer?.cancel();
    _idleTimer = Timer(wait, () {
      final quiet = clock.now().difference(_lastInput);
      if (quiet < idleAfter) {
        _armIdle(idleAfter - quiet);
        return;
      }
      _idle = true;
      notifyListeners();
    });
  }

  void setLifecycle(AppLifecycleState s) {
    if (s == _state) return;
    _state = s;
    if (s == AppLifecycleState.resumed) _lastInput = clock.now();
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _tracking = false;
    _idle = false;
    _state = AppLifecycleState.resumed;
    _lastInput = clock.now();
  }
}

/// A periodic poll that follows [AppActivity] on desktop: every [every]
/// while the window is focused and in use, [slowFactor] times slower while
/// it is unfocused or idle, and not at all while it is hidden. Coming back
/// runs a poll at once when the last one is older than [every]. Phones keep
/// the plain interval; the system already stops a hidden app.
class ActivityPoll implements Timer {
  ActivityPoll(this.every, this._onTick, {this.slowFactor = 6, bool? mobile})
      : _mobile = mobile ?? kMobile {
    _last = clock.now();
    AppActivity.instance.addListener(_onActivity);
    _schedule();
  }

  final Duration every;
  final int slowFactor;
  final void Function(Timer) _onTick;
  final bool _mobile;
  Timer? _timer;
  late DateTime _last;
  bool _active = true;
  int _ticks = 0;

  Duration? get _interval {
    if (_mobile) return every;
    final a = AppActivity.instance;
    if (!a.visible) return null;
    if (!a.focused || a.idle) return every * slowFactor;
    return every;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!_active) return;
    final interval = _interval;
    if (interval == null) return;
    final since = clock.now().difference(_last);
    final wait = interval - since;
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _fire);
  }

  void _fire() {
    if (!_active) return;
    _last = clock.now();
    _ticks++;
    _onTick(this);
    _schedule();
  }

  void _onActivity() {
    if (!_active) return;
    final interval = _interval;
    if (interval == null) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    // Back in use after a long gap: poll now rather than wait.
    if (interval == every && clock.now().difference(_last) >= every) {
      _timer?.cancel();
      _timer = Timer(Duration.zero, _fire);
      return;
    }
    _schedule();
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => _ticks;

  @override
  void cancel() {
    if (!_active) return;
    _active = false;
    _timer?.cancel();
    _timer = null;
    AppActivity.instance.removeListener(_onActivity);
  }
}

/// Stops every ticker below it (animations, the text cursor's blink) while
/// the desktop window is unfocused or hidden, so nothing draws frames that
/// nobody is watching. Phones pass through: the system stops their frames.
class ActivityTickerScope extends StatelessWidget {
  const ActivityTickerScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (kMobile) return child;
    return ListenableBuilder(
      listenable: AppActivity.instance,
      builder: (context, child) =>
          TickerMode(enabled: AppActivity.instance.focused, child: child!),
      child: child,
    );
  }
}
