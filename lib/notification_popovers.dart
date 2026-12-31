import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'mobile_kit.dart' show kAndroidLook;
import 'phone_heads_up.dart';
import 'phone_notification_list.dart';
import 'package:flutter/services.dart';
import 'motion_routes.dart';
import 'page_action.dart';
import 'api.dart';
import 'call_prompt_card.dart';
import 'call_tracking.dart';
import 'desk/desk_regions.dart';
import 'desk/desk_seam.dart';
import 'desk/reader/reader_header.dart' show ReaderHeader;
import 'keyboard_moves.dart' show movingByKeyboard;
import 'macos_notch.dart';
import 'notification_sync.dart';
import 'notifications.dart';
import 'theme.dart';
import 'toast.dart'
    show
        DesktopToasts,
        desktopToastChanges,
        desktopToastFocus,
        desktopToasts,
        desktopToastsHeld,
        nextTransientId;

import 'platform.dart';
import 'notification_text.dart';
import 'notification_stack.dart';
import 'notification_banner.dart';
import 'notification_card.dart';
import 'vault_approval_sheet.dart';
import 'screens/phone_tool_bar.dart' show PhoneBar;
import 'session_quick_send.dart' show resolveInstanceForPayload;
import 'markdown_preview.dart';

class NotificationPopovers extends StatefulWidget {
  const NotificationPopovers(
      {super.key, required this.child, this.navigatorKey});
  final Widget child;

  /// Used to push the full notification list; this widget sits above the
  /// navigator so it cannot look one up itself.
  final GlobalKey<NavigatorState>? navigatorKey;
  @override
  State<NotificationPopovers> createState() => _NotificationPopoversState();
}

class _NotificationPopoversState extends State<NotificationPopovers>
    with WidgetsBindingObserver {
  StreamSubscription<Map<String, dynamic>>? _subscription;
  StreamSubscription<bool Function(Map<String, dynamic>)>? _revokedSubscription;
  final List<Map<String, dynamic>> _pending = [];
  final _timers = <Map<String, dynamic>, Timer>{};
  bool _pointer = false;
  bool _cardHold = false;
  bool _background = false;

  /// The keyboard is in the desktop stack, and what had it before.
  bool _keys = false;
  FocusNode? _before;

  /// The desktop card that is sending or has a field in use.
  Map<String, dynamic>? _holder;

  /// Desktop arrivals held back while the user is among the toasts.
  final _later = <Map<String, dynamic>>[];
  final _nodes = Map<Map<String, dynamic>, FocusNode>.identity();
  final _updates = Expando<int>();
  final _answered = Expando<bool>();
  final _undelivered = Expando<bool>();
  late final OverlayEntry _contentEntry;

  bool get _held => _pointer || _keys || _cardHold || _background;
  bool get _inside => !kMobile && (_pointer || _keys);

  final _arrival = Expando<int>();
  static const _deskEdge = 16.0;

  /// Folded to one pill because the open stack would cover a page's button.
  bool _folded = false;
  bool _openedByHand = false;
  bool _overflows = false;
  Rect Function(Size stack, Size call)? _deskArea;
  final _stackKey = GlobalKey();
  final _callKey = GlobalKey();
  final _stackFocus = FocusNode(skipTraversal: true);

  // Runs after every frame, since a page can scroll or change under the stack.
  void _watchPage(Duration _) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_watchPage);
    // Measured even while folded, so it opens again once there is room.
    final stack = _stackKey.currentContext?.size;
    final area = _deskArea;
    var fold = false;
    if (stack != null && area != null && !stack.isEmpty) {
      final call = _callKey.currentContext?.size ?? Size.zero;
      fold = !_openedByHand &&
          (_folded || !(_pointer || _keys || _cardHold)) &&
          PageAction.under(area(stack, call));
    } else {
      _openedByHand = false;
    }
    if (fold != _folded) setState(() => _folded = fold);
  }

  void _unfold() {
    if (_stackFocus.hasFocus) _stackFocus.requestFocus();
    setState(() {
      _openedByHand = true;
      _folded = false;
    });
  }

  /// Desktop: an update leaves after 6 s and an ask after 30 s, when it waits
  /// in the list. A failure, or an answer that did not arrive, stays: null.
  /// Phone heads-up: 5 s for updates, 8 s for asks; the Needs you section on
  /// home keeps asks after that.
  Duration? _life(Map<String, dynamic> p) {
    if (kMobile) return Duration(seconds: needsYou(p) ? 8 : 5);
    if (_answered[p] ?? false) return const Duration(seconds: 4);
    if (_failure(p) || (_undelivered[p] ?? false)) return null;
    return Duration(seconds: needsYou(p) ? 30 : 6);
  }

  static bool _failure(Map<String, dynamic> p) =>
      const {'error', 'failed'}.contains(notificationKind(p));

  /// Finished work only marks the desktop list.
  static bool _finished(Map<String, dynamic> p) {
    final kind = notificationKind(p);
    return const {'done', 'completed', 'idle'}.contains(kind) ||
        kind.contains('merge');
  }

  /// Messages of one chat share a toast.
  static String? _updatesOf(Map<String, dynamic> p) {
    if (needsYou(p) || _failure(p)) return null;
    final dest = p['destination'];
    final chat = [
      p['thread_id'],
      p['session'],
      if (dest is Map) dest['id'],
    ].map((id) => '${id ?? ''}').where((id) => id.isNotEmpty).firstOrNull;
    return chat == null ? null : '${p['url']}|$chat';
  }

  static Key _keyOf(Map<String, dynamic> p) => switch (_updatesOf(p)) {
        null => ObjectKey(p),
        final chat => ValueKey('updates|$chat'),
      };

  FocusNode _nodeOf(Map<String, dynamic> p) =>
      _nodes[p] ??= FocusNode(debugLabel: 'toast');

  /// Newest first. Information kinds with an empty title show nothing.
  List<Map<String, dynamic>> get _ordered => [
        for (final p in _pending.reversed)
          if (needsYou(p) || '${p['title'] ?? ''}'.trim().isNotEmpty) p
      ];

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A desktop window that only lost focus is still on screen, so its
    // banners keep their clock; only a hidden or minimised window holds them.
    // (Otherwise a banner sat for minutes while you worked in another app.)
    final away = kMobile
        ? state != AppLifecycleState.resumed
        : state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused;
    if (away == _background) return;
    _background = away;
    _arm();
  }

  void _arm() {
    _timers.removeWhere((p, t) {
      final gone = !_pending.any((q) => identical(q, p));
      if (gone || _held) t.cancel();
      return gone || _held;
    });
    if (_held) return;
    for (final p in _pending) {
      final life = _life(p);
      if (life == null) {
        _timers.remove(p)?.cancel();
        continue;
      }
      _timers.putIfAbsent(
          p,
          () => Timer(life, () {
                _timers.remove(p);
                if (mounted) _remove(p);
              }));
    }
  }

  void _afterChange() {
    _arm();
    final gone = _nodes.keys
        .where((p) => !_pending.any((q) => identical(q, p)))
        .toList();
    if (gone.isEmpty) return;
    final nodes = [for (final p in gone) _nodes.remove(p)!];
    // Their cards leave with the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in nodes) {
        node.dispose();
      }
    });
  }

  void _setHold({bool? pointer, bool? card, bool? keys}) {
    _pointer = pointer ?? _pointer;
    _cardHold = card ?? _cardHold;
    _keys = keys ?? _keys;
    if (!kMobile) desktopToastsHeld.value = _inside;
    if (!_inside && _later.isNotEmpty) {
      final arrived = [..._later];
      _later.clear();
      setState(() => arrived.forEach(_addPending));
    }
    _arm();
  }

  /// F6 goes to the toasts and back, or through the window without any.
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.f6) {
      return false;
    }
    if (_stackFocus.hasFocus) {
      _leaveStack();
      return true;
    }
    final first = _ordered.where(needsYou).firstOrNull ?? _ordered.firstOrNull;
    final node = first == null ? desktopToastFocus : _nodeOf(first);
    if (node == null) {
      return !kMobile &&
          moveDeskRegion(back: HardwareKeyboard.instance.isShiftPressed);
    }
    _before = FocusManager.instance.primaryFocus;
    if (_folded) _unfold();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      node.requestFocus();
      movingByKeyboard.value = true;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  void _leaveStack() {
    final before = _before;
    _before = null;
    before?.context != null ? before!.requestFocus() : _stackFocus.unfocus();
  }

  void _remove(Map<String, dynamic> payload,
      {bool open = false, bool feedback = false}) {
    if (!_pending.any((p) => identical(p, payload))) return;
    if (feedback) HapticFeedback.lightImpact();
    if (!open && (_nodes[payload]?.hasFocus ?? false)) _leaveStack();
    setState(() {
      _forgetHolder(payload);
      _pending.removeWhere((p) => identical(p, payload));
      _afterChange();
    });
    if (open) onNotifTap?.call(payload);
  }

  void _clearAll() {
    HapticFeedback.mediumImpact();
    setState(() {
      _pending.clear();
      _holder = null;
      _cardHold = false;
      _afterChange();
    });
  }

  void _dropRevoked(bool Function(Map<String, dynamic>) match) {
    if (!mounted) return;
    setState(() {
      _later.removeWhere(match);
      _pending.removeWhere((p) => match(p) && !_leaveAnswered(p));
      _afterChange();
    });
  }

  /// Nothing moves under the pointer: a request answered in another place says
  /// so there, without its buttons. True when it stays for that.
  bool _leaveAnswered(Map<String, dynamic> p) {
    // One the user is answering here is not answered somewhere else.
    if (!_inside || !needsYou(p) || identical(_holder, p)) {
      _forgetHolder(p);
      return false;
    }
    _answered[p] = true;
    return true;
  }

  void _forgetHolder(Map<String, dynamic> payload) {
    if (!identical(_holder, payload)) return;
    _holder = null;
    _cardHold = false;
  }

  String _contextLabel(Map<String, dynamic> payload) {
    // Preserve the daemon-facing subtitle used by the notch.
    final kind = payload['kind']?.toString().split('.').last;
    final label = switch (kind) {
      'idle' => 'Finished · standing by',
      'waiting' => '',
      'error' || 'failed' => 'Failed',
      'done' || 'completed' => 'Completed',
      'term' || 'message' => 'New message',
      _ => switch ((payload['destination'] as Map?)?['type']) {
          'task' => 'Task update',
          'conversation' => 'New message',
          _ => '',
        },
    };
    final body = describeAttachments(payload['body']?.toString() ?? '').trim();
    return body.isEmpty ? label : (label.isEmpty ? body : '$label · $body');
  }

  void _forwardToMacNotch(Map<String, dynamic> payload) {
    if (!kMacOS) return;
    MacosNotch.showNotification(
      title: payload['title']?.toString() ?? 'Snippet',
      subtitle: _contextLabel(payload),
      kind: payload['kind']?.toString() ?? '',
      payload: payload,
    );
  }

  void _addPending(Map<String, dynamic> payload) {
    final chat = kMobile ? null : _updatesOf(payload);
    var updates = 1;
    _pending.removeWhere((old) {
      if (chat != null && !_finished(payload) && _updatesOf(old) == chat) {
        updates = (_updates[old] ?? 1) + 1;
        final node = _nodes.remove(old);
        if (node != null) _nodes[payload] = node;
        return true;
      }
      return toastSuperseded(old, payload) && !_leaveAnswered(old);
    });
    if (!kMobile && _finished(payload)) return;
    _updates[payload] = updates;
    _arrival[payload] = nextTransientId();
    _pending.add(payload);
  }

  void _arrive(Map<String, dynamic> payload) {
    if (!_inside) return _addPending(payload);
    _later.add(payload);
    // Its session has moved on, so an older request must not be answered now.
    for (final old in _pending) {
      if (toastSuperseded(old, payload)) _leaveAnswered(old);
    }
  }

  @override
  void initState() {
    super.initState();
    MacosNotch.ensureInitialized();
    WidgetsBinding.instance.addObserver(this);
    _contentEntry = OverlayEntry(builder: _buildContent);
    final initial = foregroundNotifications.drain();
    initial.forEach(_addPending);
    _arm();
    for (final p in initial) {
      _forwardToMacNotch(p);
    }
    callTracker.state.addListener(_callChanged);
    visibleNotificationSession.addListener(_visibilityChanged);
    if (!kMobile) {
      DeskSeam.instance.stage.addListener(_visibilityChanged);
      HardwareKeyboard.instance.addHandler(_onKey);
      WidgetsBinding.instance.addPostFrameCallback(_watchPage);
    }
    _revokedSubscription = foregroundNotifications.revoked.listen(_dropRevoked);
    _subscription = foregroundNotifications.stream.listen((payload) {
      _forwardToMacNotch(payload);
      if (!mounted) return;
      setState(() => _arrive(payload));
      _arm();
    });
  }

  void _callChanged() {
    if (mounted) setState(() {});
  }

  Future<bool> _callAction(CallStatus status, String action) async {
    final instance = await resolveInstanceForPayload({'url': status.url});
    if (instance == null) return false;
    return callTracker.act(
        DaemonClient(instance.url, instance.token), status.callId, action);
  }

  void _visibilityChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _pending.removeWhere((p) {
            final drop = suppressVisibleNotification(p);
            if (drop) _forgetHolder(p);
            return drop;
          });
          _afterChange();
        });
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    callTracker.state.removeListener(_callChanged);
    visibleNotificationSession.removeListener(_visibilityChanged);
    DeskSeam.instance.stage.removeListener(_visibilityChanged);
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (!kMobile) desktopToastsHeld.value = false;
    _subscription?.cancel();
    _revokedSubscription?.cancel();
    for (final t in _timers.values) {
      t.cancel();
    }
    for (final node in _nodes.values) {
      node.dispose();
    }
    _stackFocus.dispose();
    _contentEntry.remove();
    _contentEntry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _contentEntry.markNeedsBuild();
    return Overlay(initialEntries: [_contentEntry]);
  }

  Widget _card(Map<String, dynamic> payload, bool reducedMotion) {
    void open() => _remove(payload, open: true, feedback: true);
    return Dismissible(
      key: _keyOf(payload),
      direction: DismissDirection.horizontal,
      movementDuration: reducedMotion ? Duration.zero : Motion.fast,
      resizeDuration: null,
      onDismissed: (_) => _remove(payload, feedback: true),
      child: NotificationMessageCard(
        payload: payload,
        focusNode: _nodeOf(payload),
        updates: _updates[payload] ?? 1,
        answered: _answered[payload] ?? false,
        onOpen: open,
        onReview: () {
          DeskSeam.instance.requestApprovalFocus(_deskKeyOf(payload));
          open();
        },
        onDismiss: () => _remove(payload, feedback: true),
        onHold: (hold) {
          _holder = hold ? payload : null;
          _setHold(card: hold);
        },
        onSent: () => _remove(payload),
        onFailed: () {
          _undelivered[payload] = true;
          _arm();
        },
      ),
    );
  }

  static String _deskKeyOf(Map<String, dynamic> p) {
    final dest = p['destination'];
    final session = p['session'] ??
        (dest is Map ? dest['session'] ?? dest['id'] : null);
    return 'session:${session ?? ''}';
  }

  /// The vault banner hands off to the focused sheet: the banner leaves and
  /// the request is answered, or left waiting, from there.
  void _reviewVault(Map<String, dynamic> payload) {
    final approval = vaultApprovalOf(payload);
    final nav = widget.navigatorKey?.currentState;
    if (approval == null || nav == null) {
      _remove(payload, open: true, feedback: true);
      return;
    }
    _remove(payload, feedback: true);
    showVaultApprovalSheet(nav.context,
        payload: payload,
        approval: approval,
        onOpenSession: () => onNotifTap?.call(payload));
  }

  /// The full list is open: the heads-up steps aside so it can't cover the
  /// list's own header.
  bool _listOpen = false;

  void _showAll() {
    final nav = widget.navigatorKey?.currentState;
    if (nav == null) return;
    setState(() => _listOpen = true);
    nav
        .push(AppPageRoute<void>(
      builder: (_) => NotificationListPage(
        items: _ordered,
        onOpen: (p) {
          nav.pop();
          _remove(p, open: true);
        },
        onDismiss: _remove,
        onClearAll: _clearAll,
      ),
    ))
        .whenComplete(() {
      if (mounted) setState(() => _listOpen = false);
    });
  }

  Widget _buildContent(BuildContext context) {
    _pending.removeWhere((p) {
      final drop = suppressVisibleNotification(p);
      if (drop) _forgetHolder(p);
      return drop;
    });
    final items = _ordered;
    final call = callTracker.state.value;
    final reducedMotion = reduceMotion(context);
    final banner = call != null
        ? CallPromptCard(
            key: ValueKey('${call.callId}|${call.phase.name}'),
            status: call,
            onAction: (a) => _callAction(call, a))
        : AnimatedSwitcher(
            duration: reducedMotion ? Duration.zero : Motion.open,
            reverseDuration: reducedMotion ? Duration.zero : Motion.close,
            switchInCurve: Motion.enter,
            switchOutCurve: Motion.reverse,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                        begin: const Offset(0, -.08), end: Offset.zero)
                    .animate(animation),
                child: ScaleTransition(
                  alignment: Alignment.topRight,
                  scale: Tween(begin: .96, end: 1.0).animate(animation),
                  child: child,
                ),
              ),
            ),
            child: const SizedBox.shrink(),
          );
    if (kMobile) {
      // One heads-up at a time over the page bar, system style; newer ones
      // replace it and the rest show as a count.
      final head = _listOpen ? null : items.firstOrNull;
      final Widget top = call != null
          ? banner
          : AnimatedSwitcher(
              duration: reducedMotion ? Duration.zero : Motion.open,
              reverseDuration: reducedMotion ? Duration.zero : Motion.close,
              switchInCurve: Motion.enter,
              switchOutCurve: Motion.reverse,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                          begin: const Offset(0, -0.4), end: Offset.zero)
                      .animate(animation),
                  child: child,
                ),
              ),
              child: head == null
                  ? const SizedBox.shrink(key: ValueKey('none'))
                  : Listener(
                      key: ObjectKey(head),
                      onPointerDown: (_) => _setHold(pointer: true),
                      onPointerUp: (_) => _setHold(pointer: false),
                      onPointerCancel: (_) => _setHold(pointer: false),
                      child: PhoneHeadsUp(
                        payload: head,
                        more: items.length - 1,
                        onOpen: () => _remove(head, open: true, feedback: true),
                        onDismiss: () => _remove(head),
                        onHold: (h) => _setHold(card: h),
                        onMore: _showAll,
                        onReview: () => _reviewVault(head),
                      ),
                    ),
            );
      return Stack(children: [
        Positioned.fill(child: widget.child),
        Positioned(
          top: _headsUpTop(context, call != null),
          left: 8,
          right: 8,
          child: top,
        ),
      ]);
    }
    final desktopStack = ListenableBuilder(
      listenable: desktopToastChanges,
      builder: (context, _) => MouseRegion(
        onEnter: (_) => _setHold(pointer: true),
        onExit: (_) {
          _openedByHand = false;
          _setHold(pointer: false);
          WidgetsBinding.instance.ensureVisualUpdate();
        },
        child: Focus(
          focusNode: _stackFocus,
          onFocusChange: (v) => _setHold(keys: v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Offstage(
                offstage: _folded,
                child: ExcludeFocus(
                  excluding: _folded,
                  child: KeyedSubtree(
                    key: _stackKey,
                    child: NotificationStack(
                      items: items,
                      order: (p) => _arrival[p]!,
                      toasts: desktopToasts,
                      keyOf: _keyOf,
                      onClearAll: _clearAll,
                      onShowAll: _showAll,
                      cardBuilder: (payload) => _card(payload, reducedMotion),
                    ),
                  ),
                ),
              ),
              if (_folded)
                NotificationPill(
                    count: items.length + desktopToasts.length,
                    needs: items.any(needsYou),
                    onTap: _unfold),
            ],
          ),
        ),
      ),
    );
    return Stack(children: [
      DesktopToasts(child: widget.child),
      ListenableBuilder(
        listenable: DeskSeam.instance.stage,
        builder: (context, _) {
          final stage = DeskSeam.instance.stage.value;
          final window = MediaQuery.sizeOf(context);
          final reader = stage?.reader ?? Offset.zero & window;
          final available = math.max(0.0, reader.width - 2 * _deskEdge);
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final width = math.min(available, 360.0 * scale.clamp(1.0, 2.0));
          if (width < 280) {
            _deskArea = null;
            return const SizedBox.shrink();
          }
          final right = window.width - reader.right + _deskEdge;
          final top = reader.top + ReaderHeader.height + _deskEdge;
          final tallest = math.max(
              0.0,
              math.min(reader.height * .45,
                  reader.height - ReaderHeader.height - 2 * _deskEdge));
          _deskArea = (stack, call) => Rect.fromLTRB(
              window.width - right - width,
              top + math.min(call.height, tallest),
              window.width - right,
              top + math.min(call.height + stack.height, tallest));
          return Positioned(
            right: right,
            top: top,
            // The fold is only as wide as its pill, so clicks pass beside it.
            width: _folded && call == null ? null : width,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width, maxHeight: tallest),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (n) {
                  final over = n.metrics.maxScrollExtent > 0;
                  if (over != _overflows) setState(() => _overflows = over);
                  return false;
                },
                child: SingleChildScrollView(
                key: const ValueKey('desk-transients'),
                // Clipped only when it scrolls, so the shadows show whole.
                clipBehavior: _overflows ? Clip.hardEdge : Clip.none,
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (call != null)
                        SizedBox(key: _callKey, width: width, child: banner),
                      desktopStack,
                    ]),
              ),
              ),
            ),
          );
        },
      ),
    ]);
  }
}

/// "Show all": the notification list as a pushed page, rows 56 or taller
/// carrying the banner content.
class NotificationListPage extends StatelessWidget {
  const NotificationListPage(
      {super.key,
      required this.items,
      required this.onOpen,
      this.onDismiss,
      this.onClearAll});
  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;
  final void Function(Map<String, dynamic>)? onDismiss;
  final VoidCallback? onClearAll;

  @override
  Widget build(BuildContext context) {
    if (kMobile) {
      return PhoneNotificationList(
          items: items,
          onOpen: onOpen,
          onDismiss: onDismiss,
          onClearAll: onClearAll);
    }
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(children: [
          PhoneBar(
              title: 'Notifications',
              onBack: () => Navigator.maybePop(context)),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: items.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: NotificationBanner(
                    payload: items[i], onTap: () => onOpen(items[i])),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Where the phone's heads-up sits. On an iPhone with the Dynamic Island the
/// pill grows out of the island itself, over the status bar; elsewhere, and
/// for a call, it sits just under the status bar.
double _headsUpTop(BuildContext context, bool call) {
  final inset = MediaQuery.paddingOf(context).top;
  if (!call && !kAndroidLook && inset >= 54) return inset - 48;
  return inset + 6;
}
