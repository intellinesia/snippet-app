import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk/desk_toast.dart';
import 'plain_error.dart';
import 'platform.dart';
import 'tap_detector.dart';
import 'theme.dart';
import 'toast_avoid.dart';
import 'widgets.dart';

// Toast. Phones: a small centred pill on the line of the page bar's buttons,
// between back and the actions, so it covers no content. A message too long
// for that gap drops just under the bar instead. At most two, newest on top.

class _ToastData {
  _ToastData(this.id, this.message, this.danger, this.actionLabel,
      this.onAction, this.hold);
  final int id;
  final String message;
  final bool danger;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration hold;
  final dismiss = ValueNotifier<bool>(false);
  final node = FocusNode(debugLabel: 'toast');
  final DateTime at = DateTime.now();
}

final _toasts = ValueNotifier<List<_ToastData>>(const []);
int _arrival = 0;
int nextTransientId() => ++_arrival;
Listenable get desktopToastChanges => _toasts;
Iterable<({int order, Widget card})> get desktopToasts => _toasts.value.map(
  (item) => (order: item.id, card: _ToastCard(key: ValueKey(item.id), data: item)),
);

/// The keyboard's way into the newest one, if any is up.
FocusNode? get desktopToastFocus => _toasts.value.firstOrNull?.node;

/// Nothing leaves while the pointer or the keyboard is among the toasts.
final desktopToastsHeld = ValueNotifier<bool>(false);
OverlayEntry? _host;

/// Marks a subtree whose toasts join the desktop notification stack.
class DesktopToasts extends InheritedWidget {
  const DesktopToasts({super.key, required super.child});

  @override
  bool updateShouldNotify(DesktopToasts oldWidget) => false;
}


/// Show a transient message. Plain 3 s, with an action 6 s, error 8 s, and on
/// desktop 4, 8 and 8; an
/// identical message within 2 s collapses into one; a third evicts the oldest.
void toast(BuildContext context, String message,
    {bool danger = false, String? actionLabel, VoidCallback? onAction}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final raw = message = redactToken(message);
  final plain = kMobile ? message : plainErrorText(message);
  if (plain != message && actionLabel == null) {
    actionLabel = 'Copy details';
    onAction = () => Clipboard.setData(ClipboardData(text: raw));
  }
  message = plain;
  final live = _toasts.value;
  final now = DateTime.now();
  if (live.any((t) =>
      t.message == message &&
      t.actionLabel == actionLabel &&
      now.difference(t.at) < const Duration(seconds: 2))) {
    return;
  }
  final hold = Duration(
      seconds: danger
          ? 8
          : actionLabel != null
              ? (kMobile ? 6 : 8)
              : (kMobile ? 3 : 4));
  final data =
      _ToastData(nextTransientId(), message, danger, actionLabel, onAction, hold);
  var next = [data, ...live];
  if (next.length > 2) {
    next.last.dismiss.value = true;
    next = next.sublist(0, 2);
  }
  _toasts.value = next;
  if (!kMobile && context.getInheritedWidgetOfExactType<DesktopToasts>() != null) return;
  if (_host == null) {
    _host = OverlayEntry(builder: (_) => const _ToastHost());
    overlay.insert(_host!);
  }
}

@visibleForTesting
void resetToastsForTest() {
  _toasts.value = const [];
  _host = null;
}

void _gone(_ToastData d) {
  _toasts.value = [
    for (final t in _toasts.value)
      if (t.id != d.id) t
  ];
  WidgetsBinding.instance.addPostFrameCallback((_) => d.node.dispose());
  if (_toasts.value.isEmpty) {
    _host?.remove();
    _host = null;
  }
}

const _pillH = 40.0;

TextStyle _pillText() =>
    sans(14, height: 18 / 14, color: AppColors.fg1)
        .copyWith(decoration: TextDecoration.none);

/// The pill's natural one-line width: 14 + mark 16 + 8 + text + 16, or with
/// an action 12 + hairline 1 + 12 + label + 10 + 4 in place of the last 16.
double _pillWidth(BuildContext context, _ToastData d) {
  double measure(String s) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: _pillText()),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return tp.width;
  }

  var w = 14 + 16 + 8 + measure(d.message) + 16;
  if (d.actionLabel != null) w += 12 + 1 + 12 + measure(d.actionLabel!) + 14 - 16;
  return w.ceilToDouble();
}

class _ToastHost extends StatelessWidget {
  const _ToastHost();

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return ValueListenableBuilder<double>(
      valueListenable: ToastBands.bottom,
      builder: (_, band, __) => ValueListenableBuilder<List<_ToastData>>(
        valueListenable: _toasts,
        builder: (_, list, __) {
          final top = (band > mq.padding.top ? band : mq.padding.top) + 8;
          final cards = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _ToastCard(key: ValueKey(list[i].id), data: list[i]),
              ],
            ],
          );
          if (kMobile) {
            final w = mq.size.width;
            // The bar keeps 64 each side for back and its actions.
            final gap = w - 128;
            final fits = list.every((d) => _pillWidth(context, d) <= gap);
            final pills = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _ToastCard(key: ValueKey(list[i].id), data: list[i]),
                ],
              ],
            );
            return Positioned(
              left: 16,
              right: 16,
              top: fits ? mq.padding.top + 8 : top,
              child: Center(child: pills),
            );
          }
          return Positioned(
            left: S.s12,
            right: S.s12,
            top: mq.padding.top + 44 + S.s8,
            child: Align(
                alignment: Alignment.topRight,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: cards)),
          );
        },
      ),
    );
  }
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({super.key, required this.data});
  final _ToastData data;
  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  Timer? _timer;
  Duration _left = Duration.zero;
  DateTime _started = DateTime.now();
  double _drag = 0;
  bool _leaving = false;

  _ToastData get d => widget.data;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this,
        duration: Motion.fast,
        reverseDuration: Motion.close)
      ..forward();
    d.dismiss.addListener(_onDismiss);
    _left = d.hold;
    if (!kMobile) {
      desktopToastsHeld.addListener(_held);
      // Back from behind newer ones: old news does not start again.
      _left -= DateTime.now().difference(d.at);
      if (_left < Duration.zero) _left = Duration.zero;
    }
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    _started = DateTime.now();
    if (!kMobile && desktopToastsHeld.value) return;
    _timer = Timer(_left, _dismiss);
  }

  void _held() {
    if (_leaving) return;
    desktopToastsHeld.value ? _pause() : _arm();
  }

  // The hold clock stops while the card is pressed.
  void _pause() {
    if (_timer == null || !_timer!.isActive) return;
    _timer!.cancel();
    _left -= DateTime.now().difference(_started);
    if (_left < const Duration(seconds: 1)) _left = const Duration(seconds: 1);
  }

  @override
  void dispose() {
    _timer?.cancel();
    d.dismiss.removeListener(_onDismiss);
    desktopToastsHeld.removeListener(_held);
    _c.dispose();
    super.dispose();
  }

  void _onDismiss() {
    if (d.dismiss.value) _dismiss();
  }

  Future<void> _dismiss() async {
    if (_leaving) return;
    _leaving = true;
    if (mounted && !reduceMotion(context)) {
      try {
        await _c.reverse().orCancel;
      } on TickerCanceled {
        // Disposed mid-flight.
      }
    }
    _gone(d);
  }

  Widget _deskCard() => DeskToast(
        key: Key('toastCard-${d.message}'),
        focusNode: d.node,
        onClose: _dismiss,
        builder: (context, _) => Row(children: [
          SizedBox(
            width: 22,
            child: Center(
              child: AppIcon(d.danger ? 'alert-triangle' : 'check',
                  size: 16,
                  color: d.danger ? AppColors.danger : AppColors.fg1),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(d.message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: sans(13, height: 18 / 13, color: AppColors.fg1)),
          ),
          if (d.actionLabel != null) ...[
            const SizedBox(width: 10),
            DeskToastLink(d.actionLabel!, key: const Key('toastAction'),
                onTap: () {
              d.onAction?.call();
              _dismiss();
            }),
          ],
        ]),
      );

  // Phone: a compact pill that hugs its words. A 16 mark, a 14 line and,
  // with an action, the label after a hairline, all at the body weight.
  Widget _phoneCard(bool hasAction) => Container(
        key: Key('toastCard-${d.message}'),
        constraints: const BoxConstraints(minHeight: _pillH),
        padding: EdgeInsets.only(left: 14, right: hasAction ? 4 : 16),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(_pillH / 2),
        ),
        // Flat like the rest of Quiet: a hairline keeps it apart from the
        // page instead of a shadow, drawn over so the pill stays 40 tall.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_pillH / 2),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(d.danger ? 'alert-triangle' : 'check',
              size: 16, color: d.danger ? AppColors.danger : AppColors.fg2),
          const SizedBox(width: 8),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Text(d.message,
                  maxLines: hasAction ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.start,
                  style: _pillText()),
            ),
          ),
          if (hasAction) ...[
            const SizedBox(width: 12),
            Container(width: 1, height: 16, color: AppColors.border2),
            TapDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                d.onAction?.call();
                _dismiss();
              },
              child: ConstrainedBox(
                key: const Key('toastAction'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: _pillH),
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, right: 10),
                  child: Center(
                    widthFactor: 1,
                    child: Text(d.actionLabel!,
                        style: _pillText().copyWith(color: AppColors.accent)),
                  ),
                ),
              ),
            ),
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (reduceMotion(context)) _c.value = 1;
    final curve = CurvedAnimation(
        parent: _c, curve: Motion.enter, reverseCurve: Motion.reverse);
    final hasAction = d.actionLabel != null;
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        liveRegion: true,
        label: hasAction ? '${d.message}, ${d.actionLabel}' : d.message,
        child: FadeTransition(
          opacity: curve,
          child: AnimatedBuilder(
            animation: curve,
            builder: (_, child) => Transform.translate(
                offset: Offset(0, (curve.value - 1) * 8 + _drag), child: child),
            child: Listener(
              onPointerDown: (_) => _pause(),
              onPointerUp: (_) {
                if (!_leaving && _timer?.isActive == false) _arm();
              },
              onPointerCancel: (_) {
                if (!_leaving && _timer?.isActive == false) _arm();
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Swipe up dismisses.
                onVerticalDragUpdate: (u) => setState(() => _drag =
                    (_drag + u.delta.dy).clamp(double.negativeInfinity, 0.0)),
                onVerticalDragEnd: (u) {
                  if (_drag < -16 || (u.primaryVelocity ?? 0) < -300) {
                    _dismiss();
                  } else {
                    setState(() => _drag = 0);
                  }
                },
                child: kMobile
                    ? _phoneCard(hasAction)
                    : _deskCard(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
