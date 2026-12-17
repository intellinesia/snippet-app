import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform.dart';

/// The desktop text size (View > Bigger, Smaller, Actual Size). macOS passes
/// no system text scale, so this is the only way a Mac user can resize text.
class TextSize extends ValueNotifier<double> {
  TextSize._() : super(1.0);
  static final TextSize instance = TextSize._();

  static const _prefsKey = 'desktop_text_scale';
  static const steps = [0.85, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0];

  bool get canGrow => value < steps.last;
  bool get canShrink => value > steps.first;
  bool get isDefault => value == 1.0;

  Future<void> load() async {
    if (kMobile) return;
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getDouble(_prefsKey);
      if (v != null && steps.contains(v)) value = v;
    } catch (_) {}
  }

  void bigger() => _set(steps.firstWhere((s) => s > value, orElse: () => value));
  void smaller() =>
      _set(steps.lastWhere((s) => s < value, orElse: () => value));
  void reset() => _set(1.0);

  void _set(double v) {
    if (v == value) return;
    value = v;
    SharedPreferences.getInstance()
        .then((p) => p.setDouble(_prefsKey, v))
        .catchError((_) => false);
  }
}

/// Applies [TextSize] over the system scaler on desktop; phones keep theirs.
class TextSizeScope extends StatelessWidget {
  const TextSizeScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (kMobile) return child;
    return ValueListenableBuilder<double>(
      valueListenable: TextSize.instance,
      builder: (context, scale, child) {
        // Always wrapped, so a size change never remounts the app below.
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
              textScaler: TextScaler.linear(mq.textScaler.scale(1) * scale)),
          child: child!,
        );
      },
      child: child,
    );
  }
}
