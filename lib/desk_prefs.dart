import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desk/reader/density.dart';
import 'platform.dart';

/// How wide the chat column may grow on desktop.
enum ChatWidth {
  narrow('Narrow', 600),
  // Tight: at 1440 the column gives back the room the margins took.
  medium('Medium', kTightChat ? 800 : 704),
  wide('Wide', 1080);

  const ChatWidth(this.label, this.measure);
  final String label;
  final double measure;
}

/// Desktop reading preferences kept on this device: the chat column's width
/// and whether motion is reduced beyond what the system asks for.
class DeskPrefs extends ChangeNotifier {
  DeskPrefs._();
  static final DeskPrefs instance = DeskPrefs._();

  static const _widthKey = 'desk_chat_width';
  static const _motionKey = 'desk_reduce_motion';

  ChatWidth _width = ChatWidth.medium;
  bool _reduceMotion = false;

  ChatWidth get width => _width;

  /// Reduce motion even when the system does not ask for it.
  bool get reduceMotion => _reduceMotion;

  /// The chat column's cap on desktop.
  double get chatMeasure => _width.measure;

  Future<void> load() async {
    if (kMobile) return;
    try {
      final p = await SharedPreferences.getInstance();
      final w = p.getString(_widthKey);
      _width = ChatWidth.values.where((v) => v.name == w).firstOrNull ??
          ChatWidth.medium;
      _reduceMotion = p.getBool(_motionKey) ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setWidth(ChatWidth w) async {
    final before = _width;
    if (w == before) return;
    _width = w;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_widthKey, w.name);
    } catch (_) {
      _width = before;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setReduceMotion(bool on) async {
    if (on == _reduceMotion) return;
    _reduceMotion = on;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_motionKey, on);
    } catch (_) {
      _reduceMotion = !on;
      notifyListeners();
      rethrow;
    }
  }
}

/// Puts the app's own reduced-motion choice into the MediaQuery, so every
/// widget that already honours the system setting honours this one too.
class DeskPrefsScope extends StatelessWidget {
  const DeskPrefsScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (kMobile) return child;
    return ListenableBuilder(
      listenable: DeskPrefs.instance,
      builder: (context, child) {
        // Always wrapped, so a change never remounts the app below.
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
              disableAnimations:
                  mq.disableAnimations || DeskPrefs.instance.reduceMotion),
          child: child!,
        );
      },
      child: child,
    );
  }
}

/// Caps [child] at the chat measure the person picked, centred, and follows
/// the setting as it changes.
class ChatMeasure extends StatelessWidget {
  const ChatMeasure({super.key, required this.child, this.extra = 0});
  final Widget child;

  /// Added to the measure, for chrome that sits a little wider than text.
  final double extra;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DeskPrefs.instance,
        builder: (context, child) => Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: DeskPrefs.instance.chatMeasure + extra),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
        child: child,
      );
}
