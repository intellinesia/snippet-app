import 'dart:convert' show jsonEncode;
import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../error_text.dart';
import '../api.dart';
import '../desk/desk_button.dart';
import '../media_views.dart' show DaemonScope;
import '../mobile_kit/chrome.dart' show showMkSheet;
import '../notification_sync.dart' show foregroundNotifications;
import '../plain_error.dart';
import '../platform.dart';
import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';
import 'canvas_chrome.dart';
import '../chat/message_items.dart' show visibleMessageWords;
import '../composer/composer_attachments.dart'
    show ComposerAttachmentController;
import '../open_threads/open_thread.dart' show RequestKeys;
import 'canvas_client.dart';
import 'canvas_desk.dart';
import 'canvas_models.dart';
import 'canvas_pin_thread.dart';
import 'canvas_painter.dart';
import 'canvas_panels.dart';
import 'canvas_threads.dart';
import 'canvas_viewport.dart';
import 'spatial_index.dart';
import 'thumb_cache.dart';

enum _SidePanelMode { none, pins, steps }

/// In-app infinite canvas screen rendered from server PNG thumbnails.
/// A readable reason a canvas failed to load; Retry stays on the error state.
String canvasLoadMessage(Object e) => e is TimeoutException
    ? 'The daemon took too long to send this canvas. Check the connection and retry.'
    : e is SocketException
        ? 'Could not reach the daemon. Check the connection and retry.'
        : thrownText(e);

/// Title for the top bar: the frame under the viewport centre, the only
/// visible frame, else [fallback] (the canvas title) when several compete.
String canvasBarTitle(List<CanvasFrame> frames, Rect world, String fallback) {
  final visible = [
    for (final f in frames)
      if (f.bounds.overlaps(world)) f
  ];
  CanvasFrame? pick;
  for (final f in visible) {
    if (f.bounds.contains(world.center)) pick = f;
  }
  pick ??= visible.length == 1 ? visible.first : null;
  final t = pick?.title.trim() ?? '';
  return t.isEmpty ? fallback : t;
}

class CanvasScreen extends StatefulWidget {
  const CanvasScreen({
    super.key,
    this.client,
    this.daemonClient,
    this.initialFrameId,
    this.initialElId,
    this.initialRev,
    this.canvasId,
    this.title,
    this.onClose,
  });

  /// Explicit client override (useful in tests).
  final CanvasClient? client;

  /// Active daemon client used to construct [DaemonCanvasClient].
  final DaemonClient? daemonClient;

  final String? initialFrameId;
  final String? initialElId;
  final int? initialRev;

  /// Canvas to open; null opens the workspace canvas.
  final String? canvasId;

  /// Display title for the phone top bar; falls back to "Canvas".
  final String? title;

  /// Set when hosted as a shell tab: closes the tab instead of popping a route.
  final VoidCallback? onClose;

  @override
  State<CanvasScreen> createState() => _CanvasScreenState();
}

class _CanvasScreenState extends State<CanvasScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  CanvasClient? _client;
  bool _ownsClient = false;
  late final CanvasViewportController _viewport;
  final CanvasSpatialIndex _index = CanvasSpatialIndex(cellSize: 1024.0);
  late final ThumbLruCache<ui.Image> _thumbCache;
  late CanvasPngCache _pngCache;

  late final AnimationController _animController;
  Matrix4? _animFrom;
  Matrix4? _animTo;

  CanvasSnapshot? _snapshot;
  bool _loading = true;
  String? _error;

  CanvasTool _tool = CanvasTool.select;
  bool _isInteracting = false;
  Size _viewportSize = Size.zero;
  bool _didInitialFit = false;
  int _paintVersion = 0;

  // Selection state.
  String? _selectedFrameId;
  CanvasElementRect? _selectedElement;
  final Map<String, List<CanvasElementRect>> _layouts = {};
  final Map<String, Future<List<CanvasElementRect>?>> _inFlightLayouts = {};
  final Map<String, DateTime> _failedLayouts = {};

  // Pins state.
  List<CanvasPin> _pins = const <CanvasPin>[];
  String? _selectedPinId;
  CanvasPinFilter _pinFilter = CanvasPinFilter.open;
  PendingPinAnchor? _pendingPin;

  // Desktop pin threads: the card open on the canvas and unsent words.
  String? _openPinId;
  bool _reanswering = false;
  bool _takeFocus = false;
  bool _offeredQuestion = false;
  final Map<String, CanvasDraft> _drafts = {};

  /// A comment that may have been saved goes out again under its key.
  final _commentKeys = RequestKeys();

  DaemonClient? get _daemon => switch (_client) {
        DaemonCanvasClient(:final daemon) => daemon,
        _ => widget.daemonClient,
      };

  CanvasDraft _draft(String id) => _drafts.putIfAbsent(id, () {
        final daemon = _daemon;
        return CanvasDraft(
            items: daemon == null
                ? null
                : ComposerAttachmentController(
                    client: daemon,
                    onToast: (message, {bool danger = false}) {
                      if (mounted) _showToast(message);
                    },
                    takesItems: true));
      });

  void _dropDraft(String id) => _drafts.remove(id)?.items?.clear();

  static String _commentSignature(
          String text, List<MessageAttachment> items) =>
      jsonEncode([text, for (final a in items) a.toSend()]);
  CanvasPinMemory? _memory;
  Timer? _pinPoll;

  /// Threads raise no event, so an open question is asked after.
  static const _pinPollEvery = Duration(seconds: 15);
  _SidePanelMode _panelMode = _SidePanelMode.none;

  // Chrome and orientation state.
  final _keys = FocusNode();
  final _headerKey = GlobalKey();
  final _framesKey = GlobalKey();
  final _zoomKey = GlobalKey();
  final _moreKey = GlobalKey();
  bool _mapShown = true;
  bool _framesShown = false;
  String? _menu;
  String? _line;
  Timer? _lineTimer;
  final _pointer = ValueNotifier<Offset?>(null);

  // Steps history state.
  List<CanvasOpBatch> _ops = const <CanvasOpBatch>[];
  String? _revertingBatchId;
  int? _previewRev;
  String? _selectedStepId;

  // Thumbnail fetch queue.
  final Set<ThumbCacheKey> _inFlightThumbs = <ThumbCacheKey>{};
  final Map<ThumbCacheKey, DateTime> _failedThumbs = {};
  final Map<ThumbCacheKey, int> _thumbFailures = {};
  static const int _maxThumbAttempts = 3;
  static const int _maxConcurrentThumbFetches = 6;
  static const Duration _retryCooldown = Duration(seconds: 15);
  final List<_ThumbFetchJob> _pendingThumbQueue = <_ThumbFetchJob>[];
  final List<_ThumbFetchJob> _pendingUpgrades = <_ThumbFetchJob>[];
  static const Duration _upgradeDelay = Duration(milliseconds: 150);
  Timer? _upgradeTimer;
  Timer? _retryTimer;
  Set<ThumbCacheKey>? _lastQueuedKeys;

  // Trackpad / pinch gesture state.
  Offset _lastFocal = Offset.zero;
  double _lastScale = 1.0;
  double _lastTrackpadScale = 1.0;
  Offset? _lastTapDownPos;

  // Visibility-aware live refresh state.
  StreamSubscription<CanvasRevEvent>? _revSub;
  StreamSubscription<void>? _reconnectSub;
  bool _wasTickerEnabled = true;
  bool _appResumed = true;
  bool _staleWhileHidden = false;
  final Set<String> _pendingInvalidations = <String>{};
  int _canvasLoadSeq = 0;
  int _pinsLoadSeq = 0;
  int _opsLoadSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _viewport = CanvasViewportController();
    _thumbCache = ThumbLruCache<ui.Image>(
      maxBytes: kMobile
          ? ThumbLruCache.phoneBudgetBytes
          : ThumbLruCache.desktopBudgetBytes,
      onEvict: (_, img) => img.dispose(),
    );
    _animController = AnimationController(
      vsync: this,
      duration: Motion.open,
    )..addListener(_onAnimTick);

    if (widget.client != null) {
      _attachClient(widget.client!, owns: false);
    } else if (widget.daemonClient != null) {
      _attachClient(
          DaemonCanvasClient(widget.daemonClient!, canvasId: widget.canvasId),
          owns: true);
    } else {
      _loading = false;
      _error = 'Connect to a daemon to view Canvas.';
    }

    if (_client != null) {
      _loadCanvas(fitAfterLoad: true);
      _loadPins();
      _loadOps();
    }
  }

  void _attachClient(CanvasClient client, {required bool owns}) {
    _revSub?.cancel();
    _reconnectSub?.cancel();
    if (_ownsClient) {
      _client?.dispose();
    }
    _client = client;
    _ownsClient = owns;
    // Keyed by the daemon, so reopening a canvas reuses what it downloaded.
    _pngCache = CanvasPngCache.of(
      client is DaemonCanvasClient ? client.daemon : client,
      maxBytes: kMobile
          ? CanvasPngCache.phoneBudgetBytes
          : CanvasPngCache.desktopBudgetBytes,
    );
    _revSub = client.revEvents.listen(_onRevEvent);
    _reconnectSub = client.onReconnected.listen((_) => _onReconnected());
  }

  bool _tryAttachDaemonFromScope() {
    if (_client != null) return true;
    final daemon = widget.daemonClient ??
        DaemonScope.maybeOf(context) ??
        DaemonScope.current;
    if (daemon == null) return false;
    _attachClient(DaemonCanvasClient(daemon, canvasId: widget.canvasId),
        owns: true);
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final becameVisible = !_wasTickerEnabled && tickerEnabled;
    _wasTickerEnabled = tickerEnabled;

    if (_client == null && _tryAttachDaemonFromScope()) {
      _loadCanvas(fitAfterLoad: true);
      _loadPins();
      _loadOps();
      return;
    }
    if (becameVisible && _staleWhileHidden) {
      _flushStaleRefresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed && !_appResumed && _staleWhileHidden) {
      _flushStaleRefresh();
    }
    _appResumed = resumed;
  }

  void _flushStaleRefresh() {
    _staleWhileHidden = false;
    for (final id in _pendingInvalidations) {
      _layouts.remove(id);
      _failedLayouts.remove(id);
    }
    _pendingInvalidations.clear();
    _resetThumbFailures();
    _paintVersion++;
    _loadCanvas();
    _loadPins();
    _loadOps();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revSub?.cancel();
    _reconnectSub?.cancel();
    _animController.dispose();
    _keys.dispose();
    _pointer.dispose();
    _lineTimer?.cancel();
    _pinPoll?.cancel();
    _viewport.dispose();
    for (final draft in _drafts.values) {
      draft.items?.dispose();
    }
    _upgradeTimer?.cancel();
    _retryTimer?.cancel();
    _thumbCache.clear();
    if (_ownsClient) {
      _client?.dispose();
    }
    super.dispose();
  }

  /// Width this screen is laid out in. It can be a narrow shell pane, so
  /// layout follows it rather than the window.
  double _contentWidth = 1200;

  /// Docked side panels (pins, steps) need room beside the canvas.
  bool _isDesktopPanelLayout(BuildContext context) =>
      !kMobile && _contentWidth >= 900;

  /// Native Android/iOS use touch chrome. Narrow desktop panes remain pointer
  /// surfaces: they never fall into the phone bottom-toolbar mode.
  bool _isPhoneLayout(BuildContext context) => kMobile;

  void _onAnimTick() {
    final from = _animFrom;
    final to = _animTo;
    if (from == null || to == null) return;
    final t = Motion.enter.transform(_animController.value);
    final next = Matrix4.identity();
    for (var i = 0; i < 16; i++) {
      next.storage[i] = ui.lerpDouble(from.storage[i], to.storage[i], t)!;
    }
    _viewport.setTransform(next);
  }

  void _animateTo(Matrix4 target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _animController.stop();
      _animFrom = null;
      _animTo = null;
      _viewport.setTransform(target);
      return;
    }
    _animFrom = _viewport.transform.clone();
    _animTo = target.clone();
    _animController
      ..reset()
      ..forward();
  }

  AnimationStyle _sheetMotionFor(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : sheetMotion;

  Future<void> _loadCanvas({bool fitAfterLoad = false}) async {
    if (_client == null && !_tryAttachDaemonFromScope()) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Connect to a daemon to view Canvas.';
        });
      }
      return;
    }
    final client = _client!;
    final seq = ++_canvasLoadSeq;
    setState(() {
      _loading = _snapshot == null;
      _error = null;
    });
    try {
      final snap = await client.fetchCanvas();
      if (!mounted || seq != _canvasLoadSeq) return;
      if (_pngCache.noteRev(snap.canvasId, snap.rev)) _thumbCache.clear();
      _index.rebuild(snap.frames);
      final liveIds = {for (final f in snap.frames) f.id};
      _layouts.removeWhere((id, _) => !liveIds.contains(id));
      _failedLayouts.removeWhere((id, _) => !liveIds.contains(id));
      if (_selectedFrameId != null && !liveIds.contains(_selectedFrameId)) {
        _selectedFrameId = null;
        _selectedElement = null;
      }
      _paintVersion++;
      setState(() {
        _snapshot = snap;
        _loading = false;
      });
      if (!kMobile && _memory != null) _afterPins();
      if (fitAfterLoad || !_didInitialFit) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _viewportSize.isEmpty) return;
          _fitInitialTarget();
        });
      }
    } catch (e) {
      if (!mounted || seq != _canvasLoadSeq) return;
      setState(() {
        _error = canvasLoadMessage(e);
        _loading = false;
      });
    }
  }

  Future<void> _loadPins() async {
    final client = _client;
    if (client == null) return;
    final seq = ++_pinsLoadSeq;
    try {
      final list = await client.fetchPins();
      if (!mounted || seq != _pinsLoadSeq) return;
      _paintVersion++;
      setState(() => _pins = list);
      if (!kMobile) unawaited(_settlePins());
      for (final p in list) {
        if (p.elId != null && p.elId!.isNotEmpty) {
          _ensureLayoutLoaded(p.frameId);
        }
      }
    } catch (_) {}
  }

  Future<void> _settlePins() async {
    if (_memory == null) {
      final memory =
          CanvasPinMemory(widget.canvasId ?? 'workspace');
      await memory.load();
      try {
        await loadCanvasHand();
      } catch (_) {}
      if (!mounted) return;
      _memory ??= memory;
      _paintVersion++;
      setState(() {});
    }
    _pinMemory.settle(_pins);
    _afterPins();
  }

  late final _unsaved = CanvasPinMemory('');
  CanvasPinMemory get _pinMemory => _memory ?? _unsaved;

  CanvasThread? get _openThread {
    final pin = _pins.where((p) => p.id == _openPinId).firstOrNull;
    return pin == null ? null : _pinMemory.thread(pin);
  }

  List<CanvasPin> get _toAnswer => [
        for (final p in _pins)
          if (_pinMemory.thread(p).needsYou) p,
      ];

  void _afterPins() {
    final open = _openThread;
    if (open != null) _pinMemory.markRead(open);
    _pinPoll?.cancel();
    if (_pins.any((p) => _pinMemory.thread(p).waiting)) {
      _pinPoll = Timer(_pinPollEvery, _pollPins);
    }
    if (_offeredQuestion || _index.length == 0) return;
    _offeredQuestion = true;
    final first = _toAnswer.firstOrNull;
    if (first != null &&
        widget.initialFrameId == null &&
        _pendingPin == null &&
        _panelMode == _SidePanelMode.none) {
      _openThreadCard(first, focus: false);
    }
  }

  void _pollPins() {
    if (_wasTickerEnabled && _appResumed) {
      _loadPins();
    } else {
      _staleWhileHidden = true;
    }
    // A failed or skipped look is followed by another.
    _pinPoll = Timer(_pinPollEvery, _pollPins);
  }

  /// Replaces one pin; a list already on its way is older than this.
  void _putPin(CanvasPin pin) {
    _pinsLoadSeq++;
    _paintVersion++;
    setState(() {
      _pins = [
        for (final p in _pins)
          if (p.id == pin.id) pin else p,
        if (!_pins.any((p) => p.id == pin.id)) pin,
      ];
    });
    if (!kMobile) _afterPins();
  }

  Future<void> _loadOps({int since = 0}) async {
    final client = _client;
    if (client == null) return;
    final seq = ++_opsLoadSeq;
    try {
      final list = await client.fetchOps(since: since);
      if (!mounted || seq != _opsLoadSeq) return;
      setState(() => _ops = list);
    } catch (_) {}
  }

  void _onRevEvent(CanvasRevEvent event) {
    final cid = widget.canvasId;
    if (cid != null && event.canvasId != null && event.canvasId != cid) return;
    if (!(_wasTickerEnabled && _appResumed)) {
      _staleWhileHidden = true;
      _pendingInvalidations.addAll(event.frameIds);
      return;
    }
    for (final id in event.frameIds) {
      _layouts.remove(id);
      _failedLayouts.remove(id);
    }
    _paintVersion++;
    _loadCanvas();
    _loadPins();
    _loadOps();
  }

  void _onReconnected() {
    if (!(_wasTickerEnabled && _appResumed)) {
      _staleWhileHidden = true;
      return;
    }
    _resetThumbFailures();
    _failedLayouts.clear();
    _loadCanvas();
    _loadPins();
    _loadOps();
  }

  Future<void> _fitInitialTarget() async {
    _didInitialFit = true;
    final snap = _snapshot;
    final requestedRev = widget.initialRev;
    if (requestedRev != null && snap != null && snap.rev != requestedRev) {
      _showToast('Showing latest r${snap.rev} (link was r$requestedRev)');
    }
    final targetId = widget.initialFrameId;
    if (targetId != null && targetId.isNotEmpty) {
      final frame = _index.frameById(targetId);
      if (frame != null) {
        setState(() => _selectedFrameId = frame.id);
        _viewport.fitRect(frame.bounds, _viewportSize, padding: _fitPadding());
        final rects = await _ensureLayoutLoaded(frame.id);
        if (!mounted || _selectedFrameId != frame.id) return;
        final initialEl = widget.initialElId;
        if (initialEl != null && initialEl.isNotEmpty && rects != null) {
          final match = rects.where((r) => r.id == initialEl).firstOrNull;
          if (match != null) {
            setState(() => _selectedElement = match);
          }
        }
        return;
      }
    }
    _fitToContent(animate: false);
  }

  EdgeInsets _fitPadding() {
    final isPhone = _isPhoneLayout(context);
    return isPhone
        ? const EdgeInsets.fromLTRB(24, 136, 24, 112)
        : EdgeInsets.fromLTRB(48, 44, 48 + _panelCover, 48);
  }

  void _fitToContent({bool animate = true}) {
    final bounds = _index.contentBounds;
    if (bounds == null || _viewportSize.isEmpty) return;
    final target = _viewport.computeFitTransform(
      bounds,
      _viewportSize,
      padding: _fitPadding(),
      maxFitScale: 1.5,
    );
    if (animate) {
      _animateTo(target);
    } else {
      _viewport.setTransform(target);
    }
  }

  void _fitFrame(CanvasFrame frame, {bool animate = true}) {
    if (_viewportSize.isEmpty) return;
    final target = _viewport.computeFitTransform(
      frame.bounds,
      _viewportSize,
      padding: _fitPadding(),
      maxFitScale: 2.5,
    );
    if (animate) {
      _animateTo(target);
    } else {
      _viewport.setTransform(target);
    }
  }

  void _zoomAtCenter(double factor) {
    if (_viewportSize.isEmpty) return;
    _animController.stop();
    _viewport.zoomAt(factor, _viewportSize.center(Offset.zero));
  }

  void _setTool(CanvasTool tool) {
    setState(() => _tool = tool);
    if (kMobile || tool != CanvasTool.pin) return;
    // Without a pointer over the canvas the pin starts on the chosen frame.
    _pointer.value ??= _keyboardSpot;
  }

  Offset get _keyboardSpot {
    final id = _selectedFrameId;
    final frame = id == null ? null : _index.frameById(id);
    final seen = Offset.zero & _viewportSize;
    final at = frame == null
        ? null
        : seen.intersect(Rect.fromPoints(
            _viewport.worldToScreen(frame.bounds.topLeft),
            _viewport.worldToScreen(frame.bounds.bottomRight)));
    return at == null || at.width <= 0 || at.height <= 0
        ? seen.center
        : at.center;
  }

  bool get _placing =>
      !kMobile && _tool == CanvasTool.pin && _pendingPin == null;

  bool _movePin(KeyEvent event) {
    if (!_placing || event is KeyUpEvent) return false;
    final key = event.logicalKey;
    final at = _pointer.value ?? _keyboardSpot;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) unawaited(_placePin(at));
      return true;
    }
    final step = HardwareKeyboard.instance.isShiftPressed ? 40.0 : 8.0;
    final by = switch (key) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (by == null) return false;
    final to = at + by;
    _pointer.value = Offset(to.dx.clamp(0, _viewportSize.width),
        to.dy.clamp(0, _viewportSize.height));
    return true;
  }

  Future<void> _placePin(Offset at) async {
    final world = _viewport.screenToWorld(at);
    final frame = _index.hitTestFrame(world.dx, world.dy);
    if (frame == null) {
      _showToast('Pins go on a frame.');
      return;
    }
    await _startPinAt(frame, world);
  }

  /// How much of the canvas an open panel hides, on panes too narrow to dock it.
  double get _panelCover => !kMobile &&
          _panelMode != _SidePanelMode.none &&
          _contentWidth < 900 &&
          _contentWidth - kCanvasPanelWidth >= 300
      ? kCanvasPanelWidth
      : 0;

  Future<T?> _openMenu<T>(
    String name,
    GlobalKey button, {
    required double width,
    required List<CanvasMenuItem<T>> items,
    String? search,
    bool alignEnd = false,
  }) async {
    final overlay = Navigator.of(context, rootNavigator: true)
        .overlay
        ?.context
        .findRenderObject() as RenderBox?;
    Rect? place(GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      return box == null || overlay == null
          ? null
          : box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    }

    final header = place(_headerKey);
    if (header == null || _menu != null) return null;
    setState(() => _menu = name);
    final picked = await showCanvasMenu<T>(
      context,
      // Narrow, loading and offline headers have no frame count.
      button: place(button) ?? header.deflate(16),
      headerBottom: header.bottom,
      width: width,
      items: items,
      search: search,
      alignEnd: alignEnd,
    );
    if (!mounted) return null;
    setState(() => _menu = null);
    return picked;
  }

  Future<void> _openFrames() async {
    final open = <String, int>{};
    for (final p in _pins) {
      if (!p.isResolved) open[p.frameId] = (open[p.frameId] ?? 0) + 1;
    }
    final current = _deskFrameIndex;
    final picked = await _openMenu<Object>(
      'frames',
      _framesKey,
      width: 300,
      search: 'Find a frame',
      items: [
        for (final (i, f) in _index.frames.indexed)
          CanvasMenuItem(f, f.title.isEmpty ? f.id : f.title,
              selected: i == current,
              note: switch (open[f.id]) {
                null => null,
                1 => '1 pin',
                final n => '$n pins',
              }),
        CanvasMenuItem('map', 'Show map',
            icon: _mapShown ? 'check' : null, footer: true),
      ],
    );
    if (picked is CanvasFrame) _jumpToFrame(picked);
    if (picked == 'map') setState(() => _mapShown = !_mapShown);
  }

  Future<void> _openZoom() async {
    final act = await _openMenu<VoidCallback>('zoom', _zoomKey,
        width: 196,
        items: [
          CanvasMenuItem(() => _zoomAtCenter(1.2), 'Zoom in', note: '+'),
          CanvasMenuItem(() => _zoomAtCenter(1 / 1.2), 'Zoom out', note: '-'),
          CanvasMenuItem(_fitToContent, 'Fit everything', note: 'F'),
        ]);
    act?.call();
  }

  Future<void> _openMore() async {
    final open = _pins.where((p) => !p.isResolved).length;
    final width = _contentWidth / desktopTextScale(context);
    final act = await _openMenu<VoidCallback>('more', _moreKey,
        width: CanvasHeader.tight(width, _toAnswer.length) ? 196 : 150,
        alignEnd: true,
        items: [
          if (CanvasHeader.tight(width, _toAnswer.length)) ...[
            CanvasMenuItem(_openFrames, 'Frames', note: '${_index.length}'),
            CanvasMenuItem(_fitToContent, 'Fit everything', note: 'F'),
          ],
          CanvasMenuItem(_openPinsPanel, 'Pins',
              note: _toAnswer.isNotEmpty
                  ? '${_toAnswer.length} to answer'
                  : open == 0
                      ? null
                      : '$open'),
          CanvasMenuItem(_openStepsPanel, 'Steps'),
        ]);
    act?.call();
  }

  /// The picked frame while it is in view, else the one in the middle.
  int get _deskFrameIndex {
    final id = _selectedFrameId;
    final picked = id == null ? null : _index.frameById(id);
    if (picked != null &&
        !_viewportSize.isEmpty &&
        picked.bounds.overlaps(_viewport.worldViewport(_viewportSize))) {
      return _index.frames.indexWhere((f) => f.id == id);
    }
    return _currentFrameIndex;
  }

  /// Loading or offline, said where the frame count goes.
  String? get _headerNotice {
    if (_error != null) {
      return _snapshot == null ? null : 'Offline, showing a saved copy';
    }
    if (_snapshot == null) return _loading ? 'Loading frames' : null;
    if (_index.length == 0) return 'No frames';
    if (_framesShown || _viewportSize.isEmpty) return null;
    final wanted = _lastQueuedKeys ??
        {
          for (final f in _index.query(_viewport.worldViewport(_viewportSize)))
            ThumbCacheKey(
                frameId: f.id,
                rev: canvasEffectiveRev(f, _previewRev),
                scale: 1,
                theme: _thumbTheme),
        };
    if (wanted.isEmpty) return null;
    final done = wanted
        .where((k) =>
            _thumbCache.hasContent(k) || _failedThumbs.keys.any(k.sameContent))
        .length;
    if (done < wanted.length) {
      return 'Loading $done of ${wanted.length} frames';
    }
    _framesShown = true;
    return null;
  }

  void _jumpToFrame(CanvasFrame frame) {
    setState(() {
      _selectedFrameId = frame.id;
      _selectedElement = null;
      _selectedPinId = null;
    });
    _fitFrame(frame);
    _ensureLayoutLoaded(frame.id);
  }

  CanvasFrame? _frameAtViewportCenter() {
    if (_viewportSize.isEmpty) return null;
    final world = _viewport.worldViewport(_viewportSize);
    final visible = [
      for (final f in _index.frames)
        if (f.bounds.overlaps(world)) f,
    ];
    for (final frame in visible) {
      if (frame.bounds.contains(world.center)) return frame;
    }
    return visible.length == 1 ? visible.first : null;
  }

  int get _currentFrameIndex {
    final current = _frameAtViewportCenter() ??
        (_selectedFrameId == null ? null : _index.frameById(_selectedFrameId!));
    if (current == null) return -1;
    return _index.frames.indexWhere((f) => f.id == current.id);
  }

  void _stepFrame(int delta) {
    if (_index.frames.isEmpty) return;
    final current = kMobile ? _currentFrameIndex : _deskFrameIndex;
    final next =
        current < 0 ? 0 : (current + delta).clamp(0, _index.frames.length - 1);
    _jumpToFrame(_index.frames[next]);
  }

  Future<void> _addPinFromSelection() async {
    final id = _selectedFrameId;
    final frame = id == null ? _frameAtViewportCenter() : _index.frameById(id);
    if (frame == null) {
      _setTool(CanvasTool.pin);
      _showToast('Tap the canvas to place the pin.');
      return;
    }
    final el = _selectedElement;
    final world = el != null && el.w > 0 && el.h > 0
        ? Offset(frame.x + el.x + el.w / 2, frame.y + el.y + el.h / 2)
        : frame.bounds.center;
    await _startPinAt(frame, world);
  }

  Future<void> _showMobileInspectorSheet() async {
    final frame =
        _selectedFrameId == null ? null : _index.frameById(_selectedFrameId!);
    if (frame == null) return;
    await showModalBottomSheet<void>(
      sheetAnimationStyle: _sheetMotionFor(context),
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (sheetCtx) => AppSheetSurface(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetCtx).height * 0.56,
          child: SafeArea(
            top: false,
            child: Column(children: [
              Padding(
                padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s8, S.s4),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      _selectedElement?.id ?? frame.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(18, weight: W.label, color: AppColors.fg1),
                    ),
                  ),
                  CanvasCloseButton(
                      onPressed: () => Navigator.of(sheetCtx).pop()),
                ]),
              ),
              Expanded(
                child: CanvasInspectorView(
                  frame: frame,
                  element: _selectedElement,
                  framePins: [
                    for (final p in _pins)
                      if (p.frameId == frame.id) p
                  ],
                  onCopyLink: () {
                    Navigator.of(sheetCtx).pop();
                    _copyShareLink();
                  },
                  onAddPin: () {
                    Navigator.of(sheetCtx).pop();
                    _addPinFromSelection();
                  },
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<List<CanvasElementRect>?> _ensureLayoutLoaded(
    String frameId, {
    bool respectCooldown = false,
  }) {
    final cached = _layouts[frameId];
    if (cached != null) return Future.value(cached);
    final inFlight = _inFlightLayouts[frameId];
    if (inFlight != null) return inFlight;
    final client = _client;
    if (client == null) return Future.value(null);
    if (respectCooldown) {
      final failedAt = _failedLayouts[frameId];
      if (failedAt != null &&
          DateTime.now().difference(failedAt) < _retryCooldown) {
        return Future.value(null);
      }
    }

    final frame = _index.frameById(frameId);
    final future = () async {
      try {
        final rects = await client.fetchLayout(frameId, rev: frame?.rev);
        if (!mounted) return rects;
        _failedLayouts.remove(frameId);
        _paintVersion++;
        setState(() => _layouts[frameId] = rects);
        return rects;
      } catch (_) {
        _failedLayouts[frameId] = DateTime.now();
        return null;
      } finally {
        _inFlightLayouts.remove(frameId);
      }
    }();
    _inFlightLayouts[frameId] = future;
    return future;
  }

  /// Theme identity of the content on show. A step made under an earlier theme
  /// is keyed by the revision that set it.
  String get _thumbTheme {
    final live = _snapshot?.theme ?? '';
    final preview = _previewRev;
    if (preview == null) return live;
    var known = 0;
    var latest = 0;
    var atPreview = 0;
    for (final batch in _ops) {
      known = math.max(known, batch.rev);
      if (!batch.changes.any((c) => c.op == 'set_tokens')) continue;
      latest = math.max(latest, batch.rev);
      if (batch.rev <= preview) atPreview = math.max(atPreview, batch.rev);
    }
    // History that lags the canvas cannot say which theme the step had.
    if (known < (_snapshot?.rev ?? 0)) return 'step$preview';
    return atPreview == latest ? live : 'r$atPreview';
  }

  void _onVisibleFrames(List<CanvasFrame> visible, double wantedScale) {
    final snap = _snapshot;
    if (snap == null) return;
    var area = 0.0;
    for (final f in visible) {
      area += f.w * f.h;
    }
    final budget = _thumbCache.visibleBudgetBytes;
    final scale = fitThumbScale(wantedScale, area, budget);
    final theme = _thumbTheme;
    final keys = <ThumbCacheKey>{};
    var bytes = 0.0;
    for (final f in visible) {
      bytes += f.w * f.h * scale * scale * 4;
      if (bytes > budget) break;
      keys.add(ThumbCacheKey(
        frameId: f.id,
        rev: canvasEffectiveRev(f, _previewRev),
        scale: scale,
        theme: theme,
      ));
    }

    if (!setEquals(keys, _lastQueuedKeys)) {
      _lastQueuedKeys = keys;
      final now = DateTime.now();
      _pendingThumbQueue.clear();
      _pendingUpgrades.clear();
      for (final key in keys) {
        final failedAt = _failedThumbs[key];
        if (_thumbCache.containsKey(key) ||
            _inFlightThumbs.contains(key) ||
            (failedAt != null && now.difference(failedAt) < _retryCooldown)) {
          continue;
        }
        final job = _ThumbFetchJob(
          canvasId: snap.canvasId,
          key: key,
          // The canvas revision, not the frame's: it also pins the theme.
          rev: _previewRev ?? snap.rev,
        );
        (_thumbCache.hasContent(key) ? _pendingUpgrades : _pendingThumbQueue)
            .add(job);
      }
      if (_pendingThumbQueue.isNotEmpty) scheduleMicrotask(_pumpThumbQueue);
      // Frames already showing wait for the zoom to settle, so a gesture does
      // not load every scale it passes through.
      _upgradeTimer?.cancel();
      _upgradeTimer = _pendingUpgrades.isEmpty
          ? null
          : Timer(_upgradeDelay, () {
              _pendingThumbQueue.addAll(_pendingUpgrades);
              _pendingUpgrades.clear();
              _pumpThumbQueue();
            });
    }

    final zoom = _viewport.scale;
    for (final frame in visible) {
      if (frame.w * zoom > 400 &&
          !_layouts.containsKey(frame.id) &&
          !_inFlightLayouts.containsKey(frame.id)) {
        scheduleMicrotask(
          () => _ensureLayoutLoaded(frame.id, respectCooldown: true),
        );
      }
    }
  }

  void _pumpThumbQueue() {
    if (!mounted) return;
    while (_inFlightThumbs.length < _maxConcurrentThumbFetches &&
        _pendingThumbQueue.isNotEmpty) {
      final job = _pendingThumbQueue.removeAt(0);
      if (_thumbCache.containsKey(job.key) || !_inFlightThumbs.add(job.key)) {
        continue;
      }
      _loadThumb(job);
    }
  }

  Future<void> _loadThumb(_ThumbFetchJob job) async {
    final key = job.key;
    try {
      final source = _pngCache.lookup(job.canvasId, key) ??
          await _fetchPng(_client!, _pngCache, job);
      if (!mounted) return;
      await _decodeThumb(key, source.png, source.scale);
      if (!mounted) return;
      if (key.scale > kCanvasMinFetchScale) {
        final mini = ThumbCacheKey(
          frameId: key.frameId,
          rev: key.rev,
          scale: kCanvasMiniScale,
          theme: key.theme,
        );
        if (!_thumbCache.containsKey(mini)) {
          await _decodeThumb(mini, source.png, source.scale);
          if (!mounted) return;
        }
      }
      _failedThumbs.remove(key);
      _thumbFailures.remove(key);
    } catch (_) {
      if (!mounted) return;
      _failedThumbs[key] = DateTime.now();
      final failures = _thumbFailures[key] = (_thumbFailures[key] ?? 0) + 1;
      // The previous render only stands in while its update is on the way.
      if (_isCurrent(key)) _thumbCache.dropOtherContent(key);
      _viewport.markNeedsPaint();
      if (failures < _maxThumbAttempts) {
        _retryTimer ??= Timer(_retryCooldown, () {
          _retryTimer = null;
          _failedThumbs
              .removeWhere((k, _) => _thumbFailures[k]! < _maxThumbAttempts);
          _requeueThumbs();
        });
      }
    } finally {
      _inFlightThumbs.remove(key);
      _pumpThumbQueue();
    }
  }

  static Future<({Uint8List png, double scale})> _fetchPng(
      CanvasClient client, CanvasPngCache pngs, _ThumbFetchJob job) async {
    final key = job.key;
    final scale = math.max(key.scale, kCanvasMinFetchScale);
    final png = await client.fetchThumbPng(key.frameId, scale, rev: job.rev);
    pngs.put(
      job.canvasId,
      ThumbCacheKey(
          frameId: key.frameId, rev: key.rev, scale: scale, theme: key.theme),
      png,
    );
    return (png: png, scale: scale);
  }

  /// Whether [key] is what the live canvas shows for its frame right now.
  bool _isCurrent(ThumbCacheKey key) =>
      _previewRev == null &&
      key.rev == _index.frameById(key.frameId)?.rev &&
      key.theme == _snapshot?.theme;

  Future<void> _decodeThumb(
      ThumbCacheKey key, Uint8List png, double pngScale) async {
    final ratio = key.scale / pngScale;
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(png),
      getTargetSize: ratio >= 1
          ? null
          : (w, _) => ui.TargetImageSize(width: math.max(1, (w * ratio).round())),
    );
    final ui.Image image;
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
    if (!mounted) {
      image.dispose();
      return;
    }
    final evictions = _thumbCache.evictionCount;
    _thumbCache.put(key, image, image.width * image.height * 4);
    if (_isCurrent(key)) _thumbCache.dropOtherContent(key);
    // An eviction may have taken a frame on screen: check again on paint.
    if (_thumbCache.evictionCount != evictions) _lastQueuedKeys = null;
    _viewport.markNeedsPaint();
  }

  /// Looks again for missing thumbnails on the next paint.
  void _requeueThumbs() {
    _lastQueuedKeys = null;
    _viewport.markNeedsPaint();
  }

  void _resetThumbFailures() {
    _failedThumbs.clear();
    _thumbFailures.clear();
    _lastQueuedKeys = null;
    _paintVersion++;
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    _animController.stop();
    if (event is PointerScaleEvent) {
      _viewport.zoomAt(event.scale, event.localPosition);
      return;
    }
    if (event is PointerScrollEvent) {
      final isModifierZoom = HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      final isTrackpad = event.kind == PointerDeviceKind.trackpad;
      if (isTrackpad && !isModifierZoom) {
        _viewport.panBy(-event.scrollDelta);
      } else {
        final factor = math.exp(-event.scrollDelta.dy * 0.0022);
        _viewport.zoomAt(factor, event.localPosition);
      }
    }
  }

  void _handlePointerPanZoomStart(PointerPanZoomStartEvent event) {
    _animController.stop();
    _lastTrackpadScale = 1.0;
    if (!_isInteracting) {
      setState(() => _isInteracting = true);
    }
  }

  void _handlePointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (event.localPanDelta != Offset.zero) {
      _viewport.panBy(event.localPanDelta);
    }
    if (_lastTrackpadScale > 0 && event.scale > 0) {
      final stepScale = event.scale / _lastTrackpadScale;
      if ((stepScale - 1.0).abs() > 1e-4) {
        _lastTrackpadScale = event.scale;
        _viewport.zoomAt(stepScale, event.localPosition);
      }
    }
  }

  void _handlePointerPanZoomEnd(PointerPanZoomEndEvent event) {
    if (_isInteracting) {
      setState(() => _isInteracting = false);
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _animController.stop();
    _lastFocal = details.localFocalPoint;
    _lastScale = 1.0;
    if (!_isInteracting) {
      setState(() => _isInteracting = true);
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final focalDelta = details.localFocalPoint - _lastFocal;
    _lastFocal = details.localFocalPoint;
    if (focalDelta != Offset.zero) {
      _viewport.panBy(focalDelta);
    }
    if (_lastScale > 0 && details.scale > 0) {
      final stepScale = details.scale / _lastScale;
      if ((stepScale - 1.0).abs() > 1e-4) {
        _lastScale = details.scale;
        _viewport.zoomAt(stepScale, details.localFocalPoint);
      }
    }
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_isInteracting) {
      setState(() => _isInteracting = false);
    }
  }

  CanvasPin? _hitTestPin(Offset screenPos) {
    if (!kMobile && canvasPinsByName(_viewport.scale)) {
      for (final frame in _index.frames) {
        final mark = canvasPinMarkRect(frame, _viewport);
        if (mark == null || !mark.inflate(4).contains(screenPos)) continue;
        final open = [
          for (final p in _pins)
            if (p.frameId == frame.id && !p.isResolved) p
        ];
        return open.where((p) => _pinMemory.thread(p).needsYou).firstOrNull ??
            open.firstOrNull;
      }
      return null;
    }
    final hitRadius = kMobile
        ? math.max(12.0, 22.0 * canvasChromeScale(_viewport.scale))
        : 18.0;
    for (var i = _pins.length - 1; i >= 0; i--) {
      final pin = _pins[i];
      final frame = _index.frameById(pin.frameId);
      if (frame == null || (!kMobile && _pinHidden(pin))) continue;
      final anchor = pinWorldAnchor(pin, frame, _layouts);
      final screenAnchor = _viewport.worldToScreen(anchor);
      if ((screenAnchor - screenPos).distance <= hitRadius) {
        return pin;
      }
    }
    return null;
  }

  /// Settled pins leave the canvas unless the panel lists them.
  bool get _showResolved =>
      _panelMode == _SidePanelMode.pins && _pinFilter != CanvasPinFilter.open;

  bool _pinHidden(CanvasPin pin) =>
      pin.isResolved && !_showResolved && pin.id != _selectedPinId;

  void _activateFrameFromSemantics(CanvasFrame frame) {
    setState(() {
      _selectedFrameId = frame.id;
      _selectedElement = null;
      _selectedPinId = null;
    });
    unawaited(_ensureLayoutLoaded(frame.id));
    if (kMobile) unawaited(_showMobileInspectorSheet());
  }

  Future<void> _handleTapUp(TapUpDetails details) async {
    if (!kMobile && _pendingPin == null) {
      _keys.requestFocus();
      if (_openPinId != null) _closeThread();
    }
    final pos = details.localPosition;
    final hitPin = _hitTestPin(pos);
    if (hitPin != null) {
      if (!kMobile && canvasPinsByName(_viewport.scale)) {
        _focusPin(hitPin);
      } else {
        _openPinThread(hitPin);
      }
      return;
    }

    final world = _viewport.screenToWorld(pos);
    final frame = _index.hitTestFrame(world.dx, world.dy);
    if (frame == null) {
      setState(() {
        _selectedFrameId = null;
        _selectedElement = null;
        _selectedPinId = null;
      });
      return;
    }

    if (_tool == CanvasTool.pin) {
      await _startPinAt(frame, world);
      return;
    }
    if (_tool == CanvasTool.hand) {
      return;
    }

    final screenFrameW = frame.w * _viewport.scale;
    setState(() {
      _selectedFrameId = frame.id;
      _selectedPinId = null;
      if (screenFrameW <= 400) {
        _selectedElement = null;
      }
    });

    if (screenFrameW > 400) {
      await _selectElementAt(frame, world, openInspector: true);
    } else if (kMobile) {
      await _showMobileInspectorSheet();
    }
  }

  Future<void> _selectElementAt(CanvasFrame frame, Offset worldPos,
      {bool openInspector = false}) async {
    final local = Offset(worldPos.dx - frame.x, worldPos.dy - frame.y);
    final rects = await _ensureLayoutLoaded(frame.id);
    if (!mounted || _selectedFrameId != frame.id) return;
    if (rects != null && rects.isNotEmpty) {
      final hit = hitTestCanvasElements(rects, local);
      setState(() {
        _selectedElement = hit;
      });
      if (hit != null && openInspector && kMobile) {
        await _showMobileInspectorSheet();
      }
      return;
    }
    final client = _client;
    if (client == null) return;
    try {
      final elId = await client.hitTestRemote(frame.id, local.dx, local.dy);
      if (!mounted ||
          _selectedFrameId != frame.id ||
          elId == null ||
          elId.isEmpty) {
        return;
      }
      setState(() {
        _selectedElement = CanvasElementRect(
          id: elId,
          x: 0,
          y: 0,
          w: frame.w,
          h: frame.h,
        );
      });
    } catch (_) {}
  }

  void _handleDoubleTap() {
    final pos = _lastTapDownPos;
    if (pos == null) return;
    final world = _viewport.screenToWorld(pos);
    final frame = _index.hitTestFrame(world.dx, world.dy);
    if (frame == null) {
      _fitToContent();
      return;
    }
    setState(() {
      _selectedFrameId = frame.id;
      _selectedElement = null;
    });
    _fitFrame(frame);
    _ensureLayoutLoaded(frame.id);
  }

  Future<void> _handleLongPress(LongPressStartDetails details) async {
    final world = _viewport.screenToWorld(details.localPosition);
    final frame = _index.hitTestFrame(world.dx, world.dy);
    if (frame == null) return;
    await _startPinAt(frame, world);
  }

  Future<void> _startPinAt(CanvasFrame frame, Offset worldPos) async {
    final local = Offset(worldPos.dx - frame.x, worldPos.dy - frame.y);
    final rects = await _ensureLayoutLoaded(frame.id);
    if (!mounted) return;
    final el = rects != null ? hitTestCanvasElements(rects, local) : null;

    double dx;
    double dy;
    if (el != null && el.w > 0 && el.h > 0) {
      dx = ((local.dx - el.x) / el.w).clamp(0.0, 1.0);
      dy = ((local.dy - el.y) / el.h).clamp(0.0, 1.0);
    } else {
      dx = (local.dx / math.max(1.0, frame.w)).clamp(0.0, 1.0);
      dy = (local.dy / math.max(1.0, frame.h)).clamp(0.0, 1.0);
    }

    final anchor = PendingPinAnchor(
      frame: frame,
      element: el,
      dx: dx,
      dy: dy,
    );
    setState(() {
      _selectedFrameId = frame.id;
      _selectedElement = el;
      _pendingPin = anchor;
      _openPinId = null;
    });

    if (kMobile) {
      await _showPinComposerSheet(anchor);
    } else if (!_isDesktopPanelLayout(context)) {
      // A covering panel would hide the note.
      setState(() => _panelMode = _SidePanelMode.none);
    }
  }

  Future<bool> _submitPendingPin(
      PendingPinAnchor anchor, CanvasDraft draft, String text,
      {bool? asks}) async {
    final client = _client;
    if (client == null) {
      _showToast('Connect to a daemon to place pins.');
      return false;
    }
    final items = draft.items?.outgoing(text) ?? const <MessageAttachment>[];
    try {
      final created = await client.createPin(
        frameId: anchor.frame.id,
        elId: anchor.element?.id,
        dx: anchor.dx,
        dy: anchor.dy,
        text: text,
        items: items,
        idempotencyKey: _commentKeys.take(
            'new',
            jsonEncode([
              anchor.frame.id,
              anchor.element?.id,
              anchor.dx,
              anchor.dy,
              _commentSignature(text, items)
            ])),
      );
      _commentKeys.settle('new');
      if (!mounted) return false;
      if (asks != null) _pinMemory.setAsks(created, asks);
      setState(() {
        _selectedPinId = kMobile ? created.id : null;
        _pendingPin = null;
        _tool = CanvasTool.select;
      });
      _putPin(created);
      // A comment is done; a question stays open to say it is waiting.
      if (asks == true) _openThreadCard(created, focus: false);
      return true;
    } catch (e) {
      if (!mounted) return false;
      if (kMobile || items.isNotEmpty) {
        _showToast('Could not save pin: ${thrownText(e)}');
      }
      return false;
    }
  }

  Future<void> _sendPinReply(CanvasPin pin, String text) async {
    final client = _client;
    if (client == null) {
      _showToast('Connect to a daemon to reply to pins.');
      return;
    }
    final draft = _drafts[pin.id];
    final items = draft?.items?.outgoing(text) ?? const <MessageAttachment>[];
    try {
      // A thread takes the new message alone. Services without threads show
      // one reply body, so earlier words go with it.
      final existing = pin.reply?.trim() ?? '';
      final next = pin.comments.isNotEmpty
          ? text
          : existing.isEmpty
              ? 'You: $text'
              : '$existing\n\nYou: $text';
      final updated = await client.patchPin(pin.id,
          reply: next,
          items: items,
          idempotencyKey:
              _commentKeys.take(pin.id, _commentSignature(next, items)));
      _commentKeys.settle(pin.id);
      draft?.items?.clear();
      if (!mounted) return;
      _putPin(updated);
    } catch (e) {
      if (!mounted) return;
      if (kMobile || items.isNotEmpty) {
        _showToast('Could not post pin reply: ${thrownText(e)}');
      }
      rethrow;
    }
  }

  Future<bool> _togglePinResolve(CanvasPin pin) async {
    final client = _client;
    if (client == null) return false;
    final nextStatus = pin.isResolved ? 'open' : 'resolved';
    try {
      final updated = await client.patchPin(pin.id, status: nextStatus);
      if (!mounted) return false;
      _putPin(updated);
      return true;
    } catch (e) {
      if (mounted && kMobile) {
        _showToast('Could not update pin: ${thrownText(e)}');
      }
      return false;
    }
  }

  Future<bool> _editPin(CanvasPin pin, String text) async {
    try {
      final updated = await _client!.patchPin(pin.id, text: text);
      if (!mounted) return false;
      _pinMemory.setAsks(updated, _pinMemory.thread(pin).asks);
      _putPin(updated);
      _keys.requestFocus();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _replyOnCard(CanvasPin pin, String text) async {
    try {
      if (_client == null) return false;
      await _sendPinReply(pin, text);
      _reanswering = false;
      _dropDraft(pin.id);
      _keys.requestFocus();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _openThreadCard(CanvasPin pin,
      {bool focus = true, bool makeRoom = true}) {
    final frame = _index.frameById(pin.frameId);
    setState(() {
      _openPinId = pin.id;
      _selectedPinId = pin.id;
      if (frame != null) _selectedFrameId = frame.id;
      _selectedElement = null;
      _pendingPin = null;
      _reanswering = false;
      _takeFocus = focus;
      _line = null;
      // A covering panel would hide the card.
      if (!_isDesktopPanelLayout(context) && _panelCover == 0) {
        _panelMode = _SidePanelMode.none;
      }
    });
    _pinMemory.markRead(_pinMemory.thread(pin));
    if (makeRoom && frame != null) _makeRoom(frame);
  }

  void _closeThread() {
    setState(() {
      _openPinId = null;
      _selectedPinId = null;
      _reanswering = false;
    });
    _keys.requestFocus();
  }

  /// The next question for you, coming back round to the first.
  void _nextQuestion() {
    final waiting = _toAnswer;
    if (waiting.isEmpty) return;
    final after = _pins.indexWhere((p) => p.id == _selectedPinId);
    final next = waiting.firstWhere((p) => _pins.indexOf(p) > after,
        orElse: () => waiting.first);
    _showThread(next);
  }

  /// Opens a pin's card and brings its frame into view when it is out of it.
  void _showThread(CanvasPin pin) {
    _openThreadCard(pin, makeRoom: false);
    final frame = _index.frameById(pin.frameId);
    if (frame == null || _viewportSize.isEmpty) return;
    final at = _viewport.worldToScreen(pinWorldAnchor(pin, frame, _layouts));
    final seen = Rect.fromLTWH(
        0, 0, _viewportSize.width - _panelCover, _viewportSize.height);
    if (canvasPinsByName(_viewport.scale) || !seen.contains(at)) {
      final room = _pinMemory.thread(pin).needsYou && _viewportSize.height > 560
          ? 300.0
          : 0.0;
      _animateTo(_viewport.computeFitTransform(frame.bounds, _viewportSize,
          padding: _fitPadding() + EdgeInsets.only(bottom: room),
          maxFitScale: 2.5));
    } else {
      _makeRoom(frame);
    }
  }

  final _cardKey = GlobalKey();

  /// Moves the canvas up when an answer's card would cover the frame it is
  /// about and the frame would still be in view.
  void _makeRoom(CanvasFrame frame) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _cardKey.currentContext?.size;
      if (!mounted || card == null || _openThread?.needsYou != true) return;
      final top = _viewport.worldToScreen(frame.bounds.topLeft).dy;
      final bottom = _viewport.worldToScreen(frame.bounds.bottomLeft).dy;
      final need = bottom + 28 + card.height + 12 - _viewportSize.height;
      if (need <= 0 || top - need < 36) return;
      _animateTo(_viewport.transform.clone()..storage[13] -= need);
    });
  }

  void _focusPin(CanvasPin pin) {
    if (!kMobile) {
      _showThread(pin);
      return;
    }
    final frame = _index.frameById(pin.frameId);
    setState(() {
      _selectedPinId = pin.id;
      if (frame != null) _selectedFrameId = frame.id;
    });
    _openPinThread(pin);
    if (frame != null) {
      _fitFrame(frame);
    }
  }

  Widget _pinThreadBody(CanvasPin pin, {VoidCallback? onChanged}) {
    final frame = _index.frameById(pin.frameId);
    final at = pin.createdAt;
    final pinRev = at == null ? 0 : canvasRevAt(_ops, at);
    final touching = pinRev > 0
        ? canvasStepsTouching(_ops, pin.frameId, pinRev)
        : const <CanvasOpBatch>[];
    final changed = touching.isNotEmpty && frame != null;
    return PinThreadView(
      pin: pin,
      frameTitle:
          frame == null || frame.title.isEmpty ? pin.frameId : frame.title,
      client: _client,
      beforeRev: changed ? pinRev : null,
      afterRev: changed ? frame.rev : null,
      revertBusy: _revertingBatchId != null,
      onRevert: changed
          ? () => _confirmAndRevert(touching.first, onBusyChanged: onChanged)
          : null,
      onApprove: () async {
        await _togglePinResolve(pin);
        onChanged?.call();
      },
      draft: _draft(pin.id),
      daemon: _daemon,
      onPostReply: (text) async {
        await _sendPinReply(pin, text);
        onChanged?.call();
      },
    );
  }

  void _openPinThread(CanvasPin pin) {
    if (!kMobile) {
      _openThreadCard(pin);
      return;
    }
    setState(() {
      _selectedPinId = pin.id;
      _pendingPin = null;
    });
    showModalBottomSheet<void>(
      sheetAnimationStyle: _sheetMotionFor(context),
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (sheetCtx) => AppSheetSurface(child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          final live = _pins.where((p) => p.id == pin.id).firstOrNull ?? pin;
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.75,
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(S.s16, S.s12, S.s8, S.s8),
                    child: Row(
                      children: [
                        Text('Pin thread',
                            style: sans(15,
                                weight: W.label, color: AppColors.fg1)),
                        const Spacer(),
                        CanvasCloseButton(
                            onPressed: () => Navigator.of(sheetCtx).pop()),
                      ],
                    ),
                  ),
                  Divider(height: 1, thickness: 1, color: AppColors.border),
                  Expanded(
                    child: _pinThreadBody(live, onChanged: () {
                      if (sheetCtx.mounted) setSheetState(() {});
                    }),
                  ),
                ],
              ),
            ),
          );
        },
      )),
    );
  }

  void _openPinsPanel() {
    if (!kMobile) {
      setState(() {
        _openPinId = null;
        _panelMode = _panelMode == _SidePanelMode.pins
            ? _SidePanelMode.none
            : _SidePanelMode.pins;
      });
    } else {
      _showPinsSheet();
    }
  }

  Future<void> _openStepsPanel() async {
    await _loadOps();
    if (!mounted) return;
    if (!kMobile) {
      setState(() {
        _panelMode = _panelMode == _SidePanelMode.steps
            ? _SidePanelMode.none
            : _SidePanelMode.steps;
      });
    } else {
      await _showStepsSheet();
    }
  }

  Future<void> _confirmAndRevert(
    CanvasOpBatch batch, {
    VoidCallback? onBusyChanged,
  }) async {
    final client = _client;
    if (client == null || _revertingBatchId != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.modalScrim,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(10)),
          side: BorderSide(
              color: kMobile ? AppColors.border : AppColors.paneLine),
        ),
        title: Text(kMobile ? 'Revert step?' : 'Undo this step?',
            style: sans(16,
                weight: W.title,
                color: Color.lerp(AppColors.fg1, AppColors.fg2, 0.3))),
        content: Text(
          kMobile
              ? 'Revert "${batch.label.isNotEmpty ? batch.label : batch.batchId}" (r${batch.rev})?'
              : 'Step ${batch.rev}${batch.label.isEmpty ? '' : ', ${batch.label}'}. Undoing adds a new step, so nothing is lost.',
          style: sans(13, color: AppColors.fg2),
        ),
        actions: [
          SizedBox(
            height: kMobile ? kTapTarget : 32,
            child: TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(false),
              child: Text('Cancel', style: sans(13, color: AppColors.fg2)),
            ),
          ),
          SizedBox(
            height: kMobile ? kTapTarget : 32,
            child: TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(true),
              child: Text(kMobile ? 'Revert' : 'Undo step',
                  style: sans(13, weight: W.label, color: AppColors.danger)),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _revertingBatchId = batch.batchId);
    onBusyChanged?.call();
    try {
      final nextRev = await client.revertBatch(batch.batchId);
      if (!mounted) return;
      await _refreshAfterHistoryChange();
      if (!mounted) return;
      final now = nextRev > 0 ? nextRev : (_snapshot?.rev ?? 0);
      _showToast(kMobile
          ? 'Reverted. Canvas is now at r$now'
          : 'Step ${batch.rev} undone, as step $now');
    } catch (e) {
      if (!mounted) return;
      _showToast(
          '${kMobile ? 'Revert failed' : 'Could not undo the step'}: ${thrownText(e)}');
    } finally {
      if (mounted) setState(() => _revertingBatchId = null);
      onBusyChanged?.call();
    }
  }

  Future<void> _refreshAfterHistoryChange() async {
    _previewRev = null;
    _selectedStepId = null;
    _layouts.clear();
    _resetThumbFailures();
    _failedLayouts.clear();
    _paintVersion++;
    await _loadCanvas();
    await _loadOps();
    await _loadPins();
  }

  /// Shows the canvas as it was at [batch]; null returns to the latest.
  void _previewStep(CanvasOpBatch? batch) {
    final rev = batch?.rev;
    final latest = _snapshot?.rev ?? 0;
    setState(() {
      _previewRev = (rev == null || rev >= latest) ? null : rev;
      _selectedStepId = batch?.batchId;
      _paintVersion++;
    });
  }

  Future<void> _restorePreview() async {
    final client = _client;
    final target = _previewRev;
    if (client == null || target == null || _revertingBatchId != null) return;
    final newer = [
      for (final b in _ops)
        if (b.rev > target) b,
    ]..sort((a, b) => b.rev.compareTo(a.rev));
    if (newer.isEmpty) {
      _previewStep(null);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.modalScrim,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: AppColors.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(10)),
          side: BorderSide(
              color: kMobile ? AppColors.border : AppColors.paneLine),
        ),
        title: Text(kMobile ? 'Restore r$target?' : 'Restore step $target?',
            style: sans(16,
                weight: W.title,
                color: Color.lerp(AppColors.fg1, AppColors.fg2, 0.3))),
        content: Text(
          'This undoes ${newer.length} ${newer.length == 1 ? 'step' : 'steps'} as new steps. Nothing is lost.',
          style: sans(13, color: AppColors.fg2),
        ),
        actions: [
          SizedBox(
            height: kMobile ? kTapTarget : 32,
            child: TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(false),
              child: Text('Cancel', style: sans(13, color: AppColors.fg2)),
            ),
          ),
          SizedBox(
            height: kMobile ? kTapTarget : 32,
            child: TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(true),
              child: Text('Restore',
                  style: sans(13, weight: W.label, color: AppColors.danger)),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _revertingBatchId = newer.first.batchId);
    try {
      for (final b in newer) {
        await client.revertBatch(b.batchId);
        if (!mounted) return;
      }
      await _refreshAfterHistoryChange();
      if (!mounted) return;
      final now = _snapshot?.rev ?? 0;
      _showToast(kMobile
          ? 'Restored r$target. Canvas is now at r$now'
          : 'Step $target restored, as step $now');
    } catch (e) {
      if (!mounted) return;
      await _refreshAfterHistoryChange();
      if (mounted) _showToast('Restore stopped: ${thrownText(e)}');
    } finally {
      if (mounted) setState(() => _revertingBatchId = null);
    }
  }

  Widget _previewBanner() {
    final rev = _previewRev!;
    final batch = _ops.where((b) => b.rev == rev).firstOrNull;
    final detail = batch == null
        ? ''
        : ' · ${batch.author}${batch.label.isEmpty ? '' : ' · ${batch.label}'}';
    return Container(
      constraints: const BoxConstraints(maxWidth: 620),
      padding: EdgeInsets.fromLTRB(S.s12, S.s8, S.s8, S.s8),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(9)),
        border: Border.all(color: AppColors.accentLine, width: 1),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon('eye', size: 15, color: AppColors.accent),
        SizedBox(width: S.s8),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Revision preview r$rev · not live',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, weight: W.label, color: AppColors.fg1)),
              Text('Live canvas unchanged$detail',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(11, color: AppColors.fg3)),
            ],
          ),
        ),
        SizedBox(width: S.s8),
        SizedBox(
          height: kMobile ? kTapTarget : 32,
          child: OutlinedButton(
            onPressed: _restorePreview,
            child: Text('Review restore',
                style: sans(12, weight: W.label, color: AppColors.fg2)),
          ),
        ),
        SizedBox(width: S.s4),
        SizedBox(
          height: kMobile ? kTapTarget : 32,
          child: TextButton(
            onPressed: () => _previewStep(null),
            child: Text('Exit preview',
                style: sans(12, weight: W.label, color: AppColors.accent)),
          ),
        ),
      ]),
    );
  }

  String? _canvasShareLink() {
    final snap = _snapshot;
    if (snap == null || _index.frames.isEmpty) return null;
    final frame = (_selectedFrameId != null
            ? _index.frameById(_selectedFrameId!)
            : null) ??
        (kMobile ? null : _frameAtViewportCenter()) ??
        _index.frames.first;

    final el = _selectedFrameId == frame.id ? _selectedElement : null;
    final baseTitle = frame.title.isNotEmpty ? frame.title : frame.id;
    final title =
        (el != null && el.id.isNotEmpty) ? '$baseTitle (${el.id})' : baseTitle;
    final rev = frame.rev > 0 ? frame.rev : snap.rev;
    return formatCanvasMarkdownLink(
      title: title,
      canvasId: snap.canvasId,
      frameId: frame.id,
      elId: el?.id,
      rev: rev,
    );
  }

  Future<void> _copyShareLink() async {
    final link = _canvasShareLink();
    if (link == null) {
      _showToast('Nothing to share yet');
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    final frame = RegExp(r'^\[(.*)\]\(').firstMatch(link)?.group(1) ?? '';
    _showToast(kMobile
        ? 'Copied link: $link'
        : 'Link to ${frame.replaceAll(r'\[', '[').replaceAll(r'\]', ']')} copied');
  }

  Future<void> _showShareSheet() async {
    final link = _canvasShareLink();
    if (link == null) {
      _showToast('Nothing to share yet');
      return;
    }
    // Show the frame name and the short canvas: token, not markdown source.
    final parts = RegExp(r'^\[(.*)\]\((.*)\)$').firstMatch(link);
    final frameName =
        (parts?.group(1) ?? link).replaceAll(r'\[', '[').replaceAll(r'\]', ']');
    final token = parts?.group(2);
    await _canvasSheet(
      (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Share canvas',
                        style: sans(18, weight: W.label, color: AppColors.fg1)),
                    Text(_topTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(12, color: AppColors.fg2)),
                  ]),
            ),
            CanvasCloseButton(onPressed: () => Navigator.of(sheetCtx).pop()),
          ]),
          SizedBox(height: S.s12),
          Container(
            padding: EdgeInsets.all(S.s12),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(R.md),
            ),
            child: Row(children: [
              AppIcon('link', size: 16, color: AppColors.fg2),
              SizedBox(width: S.s8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(frameName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(14, weight: W.label, color: AppColors.fg1)),
                    if (token != null)
                      Text(token,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mono(12, color: AppColors.fg2)),
                  ],
                ),
              ),
            ]),
          ),
          SizedBox(height: S.s12),
          Row(children: [
            Expanded(
              child: SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: link));
                    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                    _showToast('Copied canvas link');
                  },
                  icon: AppIcon('copy', size: 16, color: AppColors.fg1),
                  label: Text('Copy link', style: sans(14, color: AppColors.fg1)),
                ),
              ),
            ),
            SizedBox(width: S.s8),
            Expanded(
              child: SizedBox(
                height: 48,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    SharePlus.instance
                        .share(ShareParams(text: link, subject: _topTitle));
                  },
                  icon: AppIcon('share', size: 16, color: AppColors.accentFg),
                  label: Text('Share',
                      style: sans(14, color: AppColors.accentFg)),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.accentFg,
                  ),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  /// [capped] sheets stop at 9/16 of the screen and scroll inside.
  Future<void> _canvasSheet(WidgetBuilder builder, {bool capped = false}) =>
      showMkSheet<void>(context, scrollable: !capped, builder: builder);

  Widget _sheetHeader(String title, BuildContext sheetCtx) => Row(children: [
        Expanded(
          child: Text(title,
              style: sans(15, weight: W.label, color: AppColors.fg1)),
        ),
        CanvasCloseButton(onPressed: () => Navigator.of(sheetCtx).pop()),
      ]);

  void _showToast(String message) {
    message = shownError(message);
    // Phones raise it in the shared top band, never over the canvas surface.
    if (kMobile) {
      // "Could not save pin: detail" becomes a title line and a body line.
      final cut = message.indexOf(': ');
      foregroundNotifications.add({
        'title': cut > 0 ? message.substring(0, cut) : message,
        if (cut > 0) 'body': message.substring(cut + 2),
        'kind': 'canvas.notice',
      });
      return;
    }
    _lineTimer?.cancel();
    _lineTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _line = null);
    });
    setState(() => _line = message);
  }

  Future<void> _showPinComposerSheet(PendingPinAnchor anchor) async {
    final key = 'new:${anchor.frame.id}:${anchor.element?.id ?? ''}';
    final draft = _draft(key);
    void close(BuildContext sheet) {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(sheet).pop();
    }

    await showModalBottomSheet<void>(
      sheetAnimationStyle: _sheetMotionFor(context),
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (sheetCtx) => AppSheetSurface(
          child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(S.s16, S.s12, S.s8, 0),
                child: Row(
                  children: [
                    Text('New pin',
                        style: sans(15, weight: W.label, color: AppColors.fg1)),
                    const Spacer(),
                    CanvasCloseButton(onPressed: () => close(sheetCtx)),
                  ],
                ),
              ),
              PinComposerView(
                anchor: anchor,
                draft: draft,
                onCancel: () => close(sheetCtx),
                onSubmit: (text) async {
                  final saved = await _submitPendingPin(anchor, draft, text);
                  if (saved) _dropDraft(key);
                  if (saved && sheetCtx.mounted) close(sheetCtx);
                  return saved;
                },
              ),
            ],
          ),
        ),
      )),
    );
    if (mounted) {
      setState(() => _pendingPin = null);
    }
  }

  Future<void> _showPinsSheet() async {
    await _canvasSheet(
      capped: true,
      (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final titles = {for (final f in _index.frames) f.id: f.title};
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetHeader('Pins (${_pins.length})', sheetCtx),
              Flexible(
                child: PinsListView(
                  fitContent: true,
                  pins: _pins,
                  frameTitles: titles,
                  selectedPinId: _selectedPinId,
                  onSelectPin: (pin) {
                    Navigator.of(sheetCtx).pop();
                    _focusPin(pin);
                  },
                  onToggleResolve: (pin) async {
                    await _togglePinResolve(pin);
                    setSheetState(() {});
                  },
                  filter: _pinFilter,
                  onFilterChanged: (filter) {
                    setState(() => _pinFilter = filter);
                    setSheetState(() {});
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showStepsSheet() async {
    await _canvasSheet(
      capped: true,
      (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetHeader('Steps (${_ops.length})', sheetCtx),
            Flexible(
              child: StepsHistoryView(
                fitContent: true,
                ops: _ops,
                currentRev: _snapshot?.rev ?? 0,
                revertingBatchId: _revertingBatchId,
                frameTitles: {for (final f in _index.frames) f.id: f.title},
                previewRev: _previewRev,
                onPreview: (batch) {
                  Navigator.of(sheetCtx).pop();
                  _previewStep(batch);
                },
                onRevert: (batch) => _confirmAndRevert(
                  batch,
                  onBusyChanged: () {
                    if (sheetCtx.mounted) setSheetState(() {});
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileBarButton({
    required String icon,
    required String label,
    required VoidCallback onTap,
    bool circular = false,
  }) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: circular ? AppColors.surface2 : Colors.transparent,
        shape: circular ? const CircleBorder() : null,
        borderRadius: circular ? null : BorderRadius.circular(22),
        child: InkWell(
          onTap: onTap,
          customBorder: circular ? const CircleBorder() : null,
          borderRadius: circular ? null : BorderRadius.circular(22),
          child: SizedBox(
            width: 44,
            height: 44,
            child: AppIcon(icon, size: 18, color: AppColors.fg1),
          ),
        ),
      ),
    );
  }

  Widget _mobileAppBar() {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final compactIos = ios && MediaQuery.sizeOf(context).width < 380;
    final title = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          ios ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(_topTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(ios ? 17 : 18, weight: W.label, color: AppColors.fg1)),
        if (_snapshot != null)
          Text('${_index.length} frames · rev ${_snapshot!.rev}',
              maxLines: 1, style: sans(11, color: AppColors.fg3)),
      ],
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: EdgeInsets.symmetric(horizontal: S.s8, vertical: S.s8),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(children: [
        _mobileBarButton(
          icon: 'arrow-left',
          label: 'Back from canvas',
          circular: ios,
          onTap: () {
            if (widget.onClose != null) {
              widget.onClose!();
            } else {
              Navigator.of(context).maybePop();
            }
          },
        ),
        SizedBox(width: S.s8),
        Expanded(
          child: ios
              ? Center(child: title)
              : Align(alignment: Alignment.centerLeft, child: title),
        ),
        if (!compactIos)
          _mobileBarButton(
            icon: 'share',
            label: 'Share canvas',
            circular: ios,
            onTap: _showShareSheet,
          ),
        if (compactIos)
          _mobileBarButton(
            icon: 'more-horizontal',
            label: 'More canvas actions',
            circular: ios,
            onTap: _showMobileCanvasOptions,
          ),
      ]),
    );
  }

  Future<void> _showMobileCanvasOptions() async {
    await showModalBottomSheet<void>(
      sheetAnimationStyle: _sheetMotionFor(context),
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (sheetCtx) => AppSheetSurface(
        child: SafeArea(
          top: false,
          child: Material(
            color: Colors.transparent,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: AppIcon('share', size: 18, color: AppColors.fg1),
                title: Text('Share canvas',
                    style: sans(15, color: AppColors.fg1)),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _showShareSheet();
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _emptyCanvasState() {
    if (!kMobile) {
      return const Positioned.fill(
        child: CanvasEmpty(
            'No frames yet', 'Pages appear here as an agent adds them.'),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Container(
          padding: EdgeInsets.all(S.s24),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(kMobile ? R.lg : R.of(10)),
            border: Border.all(
                color: AppColors.paneLine, width: AppColors.hairline),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppIcon('grid', size: 28, color: AppColors.accent),
            SizedBox(height: S.s16),
            Text('No frames yet',
                style: sans(16, weight: W.label, color: AppColors.fg1)),
            SizedBox(height: S.s8),
            Text(
              'Frames created by agents will appear here. The map stays available even when the canvas is empty.',
              textAlign: TextAlign.center,
              style: sans(12, color: AppColors.fg3),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          _contentWidth = c.maxWidth.isFinite ? c.maxWidth : 1200;
          return _buildBody(context);
        },
      );

  Widget _buildBody(BuildContext context) {
    final isPhone = _isPhoneLayout(context);
    final isDesktopPanel = _isDesktopPanelLayout(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final openPins = _pins.where((p) => !p.isResolved).length;

    final canvasViewport = LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size != _viewportSize) {
          final previous = _viewportSize;
          _viewportSize = size;
          // A side panel opening or closing resizes the canvas from the right:
          // move by half the change so the content stays centred in what is visible.
          if (_didInitialFit && !previous.isEmpty && !size.isEmpty) {
            final shift = Offset(
              (size.width - previous.width) / 2,
              (size.height - previous.height) / 2,
            );
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _viewport.panBy(shift);
            });
          }
          if (!_didInitialFit && _snapshot != null && !size.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_didInitialFit) _fitInitialTarget();
            });
          }
        }

        return Stack(
          children: [
            Positioned.fill(
              child: Listener(
                onPointerSignal: _handlePointerSignal,
                onPointerPanZoomStart: _handlePointerPanZoomStart,
                onPointerPanZoomUpdate: _handlePointerPanZoomUpdate,
                onPointerPanZoomEnd: _handlePointerPanZoomEnd,
                child: MouseRegion(
                  cursor: switch (_tool) {
                    CanvasTool.select => MouseCursor.defer,
                    CanvasTool.pin => SystemMouseCursors.none,
                    CanvasTool.hand => _isInteracting
                        ? SystemMouseCursors.grabbing
                        : SystemMouseCursors.grab,
                  },
                  onHover: (e) => _pointer.value = e.localPosition,
                  onExit: (_) => _pointer.value = null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _lastTapDownPos = d.localPosition,
                    onTapUp: _handleTapUp,
                    onDoubleTapDown: (d) => _lastTapDownPos = d.localPosition,
                    onDoubleTap: _handleDoubleTap,
                    onLongPressStart: _handleLongPress,
                    onScaleStart: _handleScaleStart,
                    onScaleUpdate: _handleScaleUpdate,
                    onScaleEnd: _handleScaleEnd,
                    // Frames pan past the surface edge; clip so they never paint
                    // over the top-band toast above the page.
                    child: ClipRect(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: size,
                          painter: InfiniteCanvasPainter(
                            viewport: _viewport,
                            index: _index,
                            cache: _thumbCache,
                            devicePixelRatio: dpr,
                            isInteracting: _isInteracting,
                            isPhone: isPhone,
                            paintVersion: _paintVersion,
                            previewRev: _previewRev,
                            theme: _thumbTheme,
                            selectedFrameId: _selectedFrameId,
                            selectedElement: _selectedElement,
                            pins: _pins,
                            selectedPinId: _selectedPinId,
                            looks: isPhone ? const {} : _pinLooks,
                            showResolved: isPhone || _showResolved,
                            failedFrameIds:
                                isPhone ? const {} : _failedFrameIds,
                            layouts: _layouts,
                            onVisibleFrames: _onVisibleFrames,
                            onTapPin: _openPinThread,
                            onTapFrame: _activateFrameFromSemantics,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_loading && isPhone) _loadingCanvasState(size),
            if (_error != null && _snapshot == null) _errorBanner(),
            if (isPhone && _error != null && _snapshot != null)
              Positioned(
                top: S.s8,
                left: S.s12,
                right: S.s12,
                child: Center(child: _offlineCachedBanner()),
              ),
            if (!_loading &&
                _error == null &&
                _snapshot != null &&
                _index.length == 0)
              _emptyCanvasState(),
            if (isPhone && _previewRev != null)
              Positioned(
                top: S.s8,
                left: S.s12,
                right: S.s12,
                child: Center(child: _previewBanner()),
              ),
            if (!isPhone) ..._deskOverlays(size),
            if (isPhone)
              Positioned(
                left: 0,
                right: 0,
                bottom: _phoneDockBottom(context),
                child: CanvasMobileDock(
                  pinCount: _pins.length,
                  openPins: openPins,
                  onPins: _openPinsPanel,
                  onSteps: _openStepsPanel,
                  onAddPin: () {
                    _setTool(CanvasTool.pin);
                    _showToast('Tap the canvas to place the pin.');
                  },
                ),
              ),
          ],
        );
      },
    );

    final canvasArea = isPhone
        ? Column(children: [
            _mobileAppBar(),
            ListenableBuilder(
              listenable: _viewport,
              builder: (context, _) {
                final current = _frameAtViewportCenter();
                final title = current == null
                    ? (_index.length == 1
                        ? _index.frames.first.title
                        : 'All frames')
                    : (current.title.isEmpty ? current.id : current.title);
                return CanvasMobileOrientationBar(
                  ios: Theme.of(context).platform == TargetPlatform.iOS,
                  frames: _index.frames,
                  contentBounds: _index.contentBounds,
                  viewport: _viewport,
                  viewportSize: _viewportSize,
                  selectedFrameId: _selectedFrameId,
                  currentTitle: title,
                  currentIndex: _currentFrameIndex,
                  onPrevious: _index.length > 1 ? () => _stepFrame(-1) : null,
                  onNext: _index.length > 1 ? () => _stepFrame(1) : null,
                  onFit: _fitToContent,
                );
              },
            ),
            Expanded(child: canvasViewport),
          ])
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListenableBuilder(
                key: _headerKey,
                listenable: _viewport,
                builder: (context, _) => CanvasHeader(
                  title: _topTitle,
                  frameCount: _index.length,
                  zoom: _viewport.scale,
                  openPins: openPins,
                  toAnswer: _toAnswer.length,
                  tool: _tool,
                  onTool: _setTool,
                  notice: _headerNotice,
                  onRetry: _error != null && _snapshot != null ? _retry : null,
                  open: _menu ??
                      (_panelMode == _SidePanelMode.none
                          ? null
                          : _panelMode.name),
                  framesKey: _framesKey,
                  zoomKey: _zoomKey,
                  moreKey: _moreKey,
                  onBack: widget.onClose == null
                      ? () => Navigator.of(context).maybePop()
                      : null,
                  onFrames: _openFrames,
                  onZoom: _openZoom,
                  onMore: _openMore,
                  onPins: _openPinsPanel,
                  onSteps: _openStepsPanel,
                  onShare: _copyShareLink,
                ),
              ),
              Expanded(
                child: Stack(children: [
                  Positioned.fill(
                    right: isDesktopPanel && _panelMode != _SidePanelMode.none
                        ? kCanvasPanelWidth
                        : 0,
                    child: canvasViewport,
                  ),
                  if (_panelMode != _SidePanelMode.none)
                    Positioned(
                      top: 0,
                      right: 0,
                      bottom: 0,
                      width: math.min(kCanvasPanelWidth, _contentWidth),
                      child: _deskPanel(over: !isDesktopPanel),
                    ),
                ]),
              ),
            ],
          );

    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.escape): _escape,
      const SingleActivator(LogicalKeyboardKey.keyV): () =>
          _setTool(CanvasTool.select),
      const SingleActivator(LogicalKeyboardKey.keyP): () =>
          _setTool(CanvasTool.pin),
      const SingleActivator(LogicalKeyboardKey.keyH): () =>
          _setTool(CanvasTool.hand),
      const SingleActivator(LogicalKeyboardKey.keyF): _fitToContent,
      const SingleActivator(LogicalKeyboardKey.keyN): () {
        if (!kMobile) _nextQuestion();
      },
      const SingleActivator(LogicalKeyboardKey.slash): () {
        if (!kMobile) _openFrames();
      },
      for (final key in [
        LogicalKeyboardKey.equal,
        LogicalKeyboardKey.numpadAdd
      ])
        SingleActivator(key): () => _zoomAtCenter(1.2),
      for (final key in [
        LogicalKeyboardKey.minus,
        LogicalKeyboardKey.numpadSubtract
      ])
        SingleActivator(key): () => _zoomAtCenter(1 / 1.2),
    };

    return Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: (_, event) {
        // A note is typed over the canvas: its letters are not shortcuts.
        final typing = primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null;
        for (final MapEntry(key: activator, value: act) in shortcuts.entries) {
          if (typing && act != _escape) continue;
          if (!activator.accepts(event, HardwareKeyboard.instance)) continue;
          act();
          return KeyEventResult.handled;
        }
        // Only from the canvas itself: a focused button keeps its own keys.
        return _keys.hasPrimaryFocus && _movePin(event)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        // Phone: the canvas runs under the home indicator; only the dock
        // clears it.
        body: SafeArea(bottom: !isPhone, child: canvasArea),
      ),
    );
  }

  void _escape() {
    if (_pendingPin != null) {
      _cancelNote();
    } else if (_openPinId != null) {
      _closeThread();
    } else if (!kMobile && _tool != CanvasTool.select) {
      _setTool(CanvasTool.select);
    } else if (_panelMode != _SidePanelMode.none) {
      _closePanel();
    } else if (_previewRev != null) {
      _previewStep(null);
    } else if (widget.onClose == null) {
      Navigator.of(context).maybePop();
    }
  }

  void _cancelNote() {
    setState(() => _pendingPin = null);
    _keys.requestFocus();
  }

  void _closePanel() {
    setState(() => _panelMode = _SidePanelMode.none);
    _keys.requestFocus();
  }

  void _retry() {
    _resetThumbFailures();
    _failedLayouts.clear();
    _loadCanvas();
    _loadPins();
    _loadOps();
  }

  Map<String, CanvasPinLook> get _pinLooks => {
        for (final p in _pins) p.id: _pinMemory.look(_pinMemory.thread(p)),
      };

  /// Frames with nothing to show after every attempt.
  Set<String> get _failedFrameIds => {
        for (final MapEntry(:key, :value) in _thumbFailures.entries)
          if (value >= _maxThumbAttempts && _isBlank(key.frameId)) key.frameId,
      };

  bool _isBlank(String frameId) {
    final frame = _index.frameById(frameId);
    return frame != null &&
        _thumbCache.bestAvailable(frameId,
                rev: canvasEffectiveRev(frame, _previewRev),
                theme: _thumbTheme,
                preferredScale: 1,
                allowOlder: _previewRev == null) ==
            null;
  }

  void _retryFrame(String id) {
    _failedThumbs.removeWhere((k, _) => k.frameId == id);
    _thumbFailures.removeWhere((k, _) => k.frameId == id);
    _lastQueuedKeys = null;
    _paintVersion++;
    setState(() {});
  }

  Widget _frameFailure(CanvasFrame frame) {
    final at = _viewport.worldToScreen(frame.bounds.topLeft);
    final w = frame.w * _viewport.scale, h = frame.h * _viewport.scale;
    if (w < 190 || h < 90) return const SizedBox.shrink();
    return Positioned(
      left: at.dx,
      top: at.dy,
      width: w,
      height: h,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text("Couldn't load this frame",
              textAlign: TextAlign.center,
              style: sans(15,
                  height: 22 / 15, weight: W.label, color: AppColors.fg1)),
          const SizedBox(height: 10),
          DeskButton('Retry', onTap: () => _retryFrame(frame.id)),
        ]),
      ),
    );
  }

  Widget _composerCard(PendingPinAnchor pending) {
    final draft = _draft('');
    final at = _viewport.worldToScreen(_pendingWorld(pending));
    final asks = draft.asks ?? readsAsQuestion(draft.text);
    return Stack(children: [
      Positioned(
        left: at.dx - CanvasPinDot.size / 2,
        top: at.dy - CanvasPinDot.size / 2,
        child: IgnorePointer(
          child: CanvasPinDot(_pins.length + 1,
              look: asks ? CanvasPinLook.question : CanvasPinLook.comment,
              current: true),
        ),
      ),
      Positioned.fill(
        child: CanvasPinCard(
          at: at,
          child: CanvasComposer(
            draft: draft,
            onKind: (now) {
              if (now != asks) setState(() {});
            },
            onSubmit: (text, asks) async {
              final saved =
                  await _submitPendingPin(
                      _pendingPin!, draft, text, asks: asks);
              if (saved && mounted) {
                _dropDraft('');
                _keys.requestFocus();
              }
              return saved;
            },
          ),
        ),
      ),
    ]);
  }

  Widget _threadCard(CanvasThread thread) {
    final pin = thread.pin;
    final frame = _index.frameById(pin.frameId);
    if (frame == null) return const SizedBox.shrink();
    final waiting = _toAnswer;
    final answering = thread.needsYou || _reanswering;
    final draft = _draft(pin.id);
    final place = waiting.indexWhere((p) => p.id == pin.id);
    return CanvasPinCard(
      at: _viewport.worldToScreen(pinWorldAnchor(pin, frame, _layouts)),
      width: answering || thread.answeredByYou ? 360 : 340,
      clear: answering || thread.answeredByYou
          ? Rect.fromPoints(_viewport.worldToScreen(frame.bounds.topLeft),
              _viewport.worldToScreen(frame.bounds.bottomRight))
          : null,
      cardKey: _cardKey,
      child: answering
          ? CanvasAnswerCard(
              key: ValueKey('answer-${pin.id}-${thread.messages.length}'),
              thread: thread,
              draft: draft,
              client: _daemon,
              place: place < 0 || waiting.length < 2
                  ? null
                  : '${place + 1} of ${waiting.length}',
              takeFocus: _takeFocus,
              onAnswer: (text) => _replyOnCard(pin, text),
              onChoice: (choice) {
                final id = choice.frameId;
                if (id != null && _index.frameById(id) != null) {
                  setState(() => _selectedFrameId = id);
                }
              },
              onClose: _closeThread,
            )
          : CanvasThreadCard(
              key: ValueKey('thread-${pin.id}'),
              thread: thread,
              draft: draft,
              client: _daemon,
              onReply: (text) => _replyOnCard(pin, text),
              onEdit: (text) => _editPin(pin, text),
              onToggleResolve: () => _togglePinResolve(pin),
              onClose: _closeThread,
              onChange: thread.answeredByYou && !pin.isResolved
                  ? () => setState(() {
                        final said = visibleMessageWords(thread.last.text);
                        _reanswering = true;
                        _takeFocus = true;
                        final at = pin.options
                            .indexWhere((c) => said.endsWith('. ${c.label}'));
                        draft
                          ..choice = at < 0 ? null : at
                          ..text = at < 0 ? said : '';
                      })
                  : null,
              onNext: thread.answeredByYou && waiting.isNotEmpty
                  ? _nextQuestion
                  : null,
            ),
    );
  }

  List<Widget> _deskOverlays(Size size) {
    final cover = _panelCover;
    final width = size.width - cover;
    final pending = _pendingPin;
    final thread = pending == null ? _openThread : null;
    // The narrowest panes have room for the map or a card, not both.
    final map = _mapShown &&
        _index.length > 0 &&
        !(CanvasHeader.folds(size.width) && thread != null);
    final failed = _failedFrameIds;
    // The next step sits beside the map, or above it when there is no room.
    final beside = width - CanvasMapDock.width - 28 >= 240;
    return [
      if (failed.isNotEmpty)
        Positioned.fill(
          child: ListenableBuilder(
            listenable: _viewport,
            builder: (_, __) => Stack(clipBehavior: Clip.hardEdge, children: [
              for (final id in failed)
                if (_index.frameById(id) case final CanvasFrame frame)
                  _frameFailure(frame),
            ]),
          ),
        ),
      if (map)
        Positioned(
          left: 16,
          bottom: 16,
          child: MouseRegion(
            child: ListenableBuilder(
              listenable: _viewport,
              builder: (_, __) => CanvasMapDock(
                frames: _index.frames,
                contentBounds: _index.contentBounds,
                viewport: _viewport,
                viewportSize: _viewportSize,
                current: _deskFrameIndex,
                onStep: _stepFrame,
              ),
            ),
          ),
        ),
      if (_tool == CanvasTool.pin && pending == null) ...[
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder(
              valueListenable: _pointer,
              builder: (_, at, __) => at == null
                  ? const SizedBox.shrink()
                  : Stack(children: [
                      Positioned(
                        // The needle's point, not the icon's corner.
                        left: at.dx - scaledChrome(context, 10),
                        top: at.dy - scaledChrome(context, 17.3),
                        child: AppIcon('pin', size: 20, color: AppColors.fg1),
                      ),
                    ]),
            ),
          ),
        ),
        Positioned(
          left: map && beside && width < 720 ? CanvasMapDock.width + 28 : 12,
          right: cover + 12,
          bottom: map && !beside ? 168 : 12,
          child: const IgnorePointer(
              child: Center(child: CanvasLine('Click where the pin should go'))),
        ),
      ],
      if (pending != null || thread != null)
        Positioned.fill(
          right: cover,
          child: ListenableBuilder(
            listenable: _viewport,
            builder: (_, __) =>
                pending != null ? _composerCard(pending) : _threadCard(thread!),
          ),
        ),
      if (_previewRev != null)
        Positioned(
          top: 12,
          left: 12,
          right: cover + 12,
          child: Center(
            child: CanvasStepBanner(
              step: _previewRev!,
              latest: _snapshot?.rev ?? 0,
              onRestore: _revertingBatchId == null ? _restorePreview : null,
              onLatest: () => _previewStep(null),
            ),
          ),
        ),
      if (_line != null)
        Positioned(
          top: _previewRev == null ? 12 : 64,
          left: 12,
          right: cover + 12,
          child: IgnorePointer(child: Center(child: CanvasLine(_line!))),
        ),
    ];
  }

  Offset _pendingWorld(PendingPinAnchor a) {
    final el = a.element;
    return a.frame.bounds.topLeft +
        (el != null && el.w > 0 && el.h > 0
            ? Offset(el.x + a.dx * el.w, el.y + a.dy * el.h)
            : Offset(a.dx * a.frame.w, a.dy * a.frame.h));
  }

  Widget _deskPanel({required bool over}) {
    final pins = _panelMode == _SidePanelMode.pins;
    return CanvasPanel(
      title: pins ? 'Pins' : 'Steps',
      over: over,
      onClose: _closePanel,
      child: pins
          ? CanvasPinsList(
              pins: _pins,
              memory: _pinMemory,
              frameTitles: {
                for (final f in _index.frames)
                  f.id: f.title.isEmpty ? f.id : f.title,
              },
              selectedPinId: _selectedPinId,
              filter: _pinFilter,
              onFilter: (f) => setState(() => _pinFilter = f),
              onSelect: _focusPin,
            )
          : CanvasStepsList(
              steps: _ops,
              latest: _snapshot?.rev ?? 0,
              selectedId: _selectedStepId,
              undoingId: _revertingBatchId,
              onSelect: _previewStep,
              onUndo: _confirmAndRevert,
            ),
    );
  }

  /// The chat composer's bottom rule, so the dock sits where the pill does.
  double _phoneDockBottom(BuildContext context) =>
      math.max(26, MediaQuery.paddingOf(context).bottom - 8);

  Widget _loadingCanvasState(Size size) {
    final compact = size.width < 620;
    final cardW = compact ? size.width * 0.48 : size.width * 0.24;
    final cardH = compact ? size.height * 0.30 : size.height * 0.32;
    final secondW = compact ? size.width * 0.38 : size.width * 0.19;
    final secondH = compact ? size.height * 0.24 : size.height * 0.27;
    return Semantics(
      liveRegion: true,
      label: 'Loading canvas. Orientation preserved.',
      child: IgnorePointer(
        child: Stack(children: [
          Positioned(
            left: S.s16,
            top: S.s12,
            child: Text('Rendering server frames',
                style: sans(11, weight: W.label, color: AppColors.fg3)),
          ),
          Positioned(
            left: compact ? size.width * 0.08 : size.width * 0.10,
            top: compact ? size.height * 0.17 : size.height * 0.16,
            child: _CanvasSkeletonFrame(
                width: cardW, height: cardH, title: 'Home'),
          ),
          Positioned(
            left: compact ? size.width * 0.48 : size.width * 0.42,
            top: compact ? size.height * 0.22 : size.height * 0.20,
            child: _CanvasSkeletonFrame(
                width: secondW, height: secondH, title: 'Pricing'),
          ),
          if (!compact)
            Positioned(
              left: size.width * 0.68,
              top: size.height * 0.26,
              child: _CanvasSkeletonFrame(
                  width: size.width * 0.20,
                  height: size.height * 0.30,
                  title: 'Checkout'),
            ),
          Positioned(
            left: S.s16,
            bottom: _phoneDockBottom(context) + 72,
            child: Text('Static skeleton · no motion',
                style: sans(10, color: AppColors.fg3)),
          ),
        ]),
      ),
    );
  }

  Widget _offlineCachedBanner() {
    return Semantics(
      liveRegion: true,
      label: 'Offline. Showing saved canvas. Live canvas unchanged.',
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        padding: EdgeInsets.symmetric(horizontal: S.s12, vertical: S.s8),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(8)),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('wifi-off', size: 15, color: AppColors.run),
          SizedBox(width: S.s8),
          Flexible(
            child: Text(
              'Offline · showing saved canvas',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(12, weight: W.label, color: AppColors.fg1),
            ),
          ),
          SizedBox(width: S.s8),
          TextButton(
            onPressed: _retry,
            style: TextButton.styleFrom(
              minimumSize: Size(0, kMobile ? 44 : 28),
              padding: EdgeInsets.symmetric(horizontal: S.s8),
            ),
            child: Text('Retry',
                style: sans(12, weight: W.label, color: AppColors.accent)),
          ),
        ]),
      ),
    );
  }

  Widget _errorBanner() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          padding: EdgeInsets.all(S.s16),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(10)),
            border: Border.all(
                color: kMobile ? AppColors.border : AppColors.paneLine),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Canvas unavailable',
                  style: sans(14,
                      weight: W.label,
                      color: Color.lerp(AppColors.fg1, AppColors.fg2, 0.3))),
              SizedBox(height: S.s6),
              ErrorText(_error!,
                  style: sans(12, color: AppColors.fg3),
                  textAlign: TextAlign.center),
              SizedBox(height: S.s12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: kMobile ? kTapTarget : 32,
                    child: TextButton(
                      onPressed: () {
                        _resetThumbFailures();
                        _failedLayouts.clear();
                        _loadCanvas(fitAfterLoad: true);
                        _loadPins();
                        _loadOps();
                      },
                      child: Text('Retry',
                          style: sans(13,
                              weight: W.label, color: AppColors.accent)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _topTitle {
    final t = widget.title?.trim();
    return (t == null || t.isEmpty) ? 'Canvas' : t;
  }
}

class _CanvasSkeletonFrame extends StatelessWidget {
  const _CanvasSkeletonFrame({
    required this.width,
    required this.height,
    required this.title,
  });

  final double width;
  final double height;
  final String title;

  @override
  Widget build(BuildContext context) {
    final barWidths = [0.70, 0.52, 0.62, 0.44];
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(kMobile ? R.md : R.of(7)),
        border:
            Border.all(color: kMobile ? AppColors.border : AppColors.paneLine),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          height: 24,
          width: double.infinity,
          padding: EdgeInsets.symmetric(horizontal: S.s8),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.vertical(
                top: Radius.circular(kMobile ? R.md : R.of(7))),
          ),
          child: Text(title, style: sans(11, color: AppColors.fg3)),
        ),
        SizedBox(height: S.s12),
        for (var i = 0; i < barWidths.length; i++) ...[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: S.s12),
            child: Container(
              width: math.max(24, width * barWidths[i]),
              height: 8,
              decoration: BoxDecoration(
                color: AppColors.surface3,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          if (i != barWidths.length - 1) SizedBox(height: S.s12),
        ],
      ]),
    );
  }
}

class _ThumbFetchJob {
  const _ThumbFetchJob({
    required this.canvasId,
    required this.key,
    required this.rev,
  });
  final String canvasId;
  final ThumbCacheKey key;

  /// Canvas revision to render at.
  final int rev;
}
