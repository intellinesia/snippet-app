import 'diagnostics.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxFlutterInitialize;

import 'drafts.dart';
import 'pins.dart';
import 'ambient/ambient_edge_glow.dart';
import 'notifications.dart';
import 'notification_popovers.dart';
import 'android_reconciliation.dart';
import 'platform.dart';
import 'clock.dart';
import 'screens/adaptive_home.dart';
import 'desk_prefs.dart';
import 'text_size.dart';
import 'theme.dart';
import 'widgets.dart';
import 'response_cache.dart';
import 'memory_budget.dart';
import 'app_activity.dart';
import 'motion_routes.dart' show TapOrigin;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

Widget _buildErrorWidget(FlutterErrorDetails details) {
  return Material(
    color: AppColors.bg,
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(S.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon('alert-triangle', size: 28, color: AppColors.danger),
            SizedBox(height: S.s12),
            Text('This panel could not be displayed',
                textAlign: TextAlign.center, style: TS.sectionTitle()),
            SizedBox(height: S.s6),
            Text('Close it and try again.',
                textAlign: TextAlign.center, style: TS.meta()),
          ],
        ),
      ),
    ),
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  applyMemoryBudget();
  await Diag.init();
  // First-page previews open PDFs before any viewer can initialise pdfrx.
  try {
    await pdfrxFlutterInitialize();
  } catch (error) {
    Diag.crumb('PDF initialisation failed: $error');
  }
  // Keep a build failure inside a tool panel visible and dismissible instead of
  // leaving only the modal barrier over the previous screen.
  ErrorWidget.builder = _buildErrorWidget;
  // Theme and notification setup must never prevent the first frame. A native
  // plugin can be unavailable or permission-gated on a new desktop install;
  // the app remains usable and the feature can be retried from Settings.
  try {
    await ThemeManager.instance.init();
  } catch (_) {}
  await TextSize.instance.load();
  await DeskPrefs.instance.load();
  try {
    await ClockFormat.instance.sync();
  } catch (_) {}
  await Drafts.instance.init();
  await Pins.instance.load();
  await ResponseCache.instance.init();
  if (kCanNotify) {
    try {
      await initNotifications();
      // Mark the app foreground before starting the background watcher. Otherwise
      // the watcher can deliver a notification during startup before the first
      // frame reports the active lifecycle state.
      reportForeground(true);
      await resumeWatchingIfEnabled();
      await scheduleAndroidReconciliation();
    } catch (_) {}
  }
  trackPointer();
  AppActivity.instance.start();
  // Gone quiet: hand freed heap back to the system once.
  AppActivity.instance.addListener(() {
    if (AppActivity.instance.idle) scheduleMemoryRelief();
  });
  // Lets a page grow out of the card that opened it.
  TapOrigin.ensure();
  runApp(const SnippetApp());
}

class SnippetApp extends StatefulWidget {
  const SnippetApp({super.key, @visibleForTesting this.home});
  final Widget? home;
  @override
  State<SnippetApp> createState() => _SnippetAppState();
}

class _SnippetAppState extends State<SnippetApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ThemeManager.instance.addListener(_onThemeChange);
    ClockFormat.instance.addListener(_onClockFormatChange);
    reportForeground(true);
  }

  @override
  void dispose() {
    ThemeManager.instance.removeListener(_onThemeChange);
    ClockFormat.instance.removeListener(_onClockFormatChange);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String? _tokens;

  void _onClockFormatChange() {
    if (mounted) setState(() {});
  }

  void _onThemeChange() {
    if (!mounted) return;
    setState(() {});
    final next = ThemeManager.instance.tokenSignature;
    if (next == _tokens) return;
    _tokens = next;
    rebuildThemeElements(context);
  }

  @override
  void didChangePlatformBrightness() {
    if (kMobile) ThemeManager.instance.syncSystem();
  }

  @override
  void didChangeMetrics() {
    ClockFormat.instance.sync();
  }

  @override
  void didChangeAccessibilityFeatures() {
    ClockFormat.instance.sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg) ClockFormat.instance.sync();
    Diag.lifecycle(state);
    AppActivity.instance.setLifecycle(state);
    trimMemoryForLifecycle(state);
    // iOS goes inactive for a glance at Notification or Control Center while
    // the chat stays on screen; only paused or hidden means it left.
    if (state == AppLifecycleState.inactive &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      return;
    }
    reportForeground(fg);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'snippet',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      scrollBehavior:
          const MaterialScrollBehavior().copyWith(scrollbars: false),
      theme: buildAppTheme(),
      themeAnimationDuration:
          kMobile ? kThemeAnimationDuration : Duration.zero,
      // Deliberately NOT wrapped in WithForegroundTask. That widget is a
      // `WillPopScope`, and `Navigator.maybePop` consults WillPopScope callbacks
      // BEFORE a route's `PopScope` popDisposition. While the watcher service was
      // running it returned false and called minimizeApp(), which swallowed the
      // back event entirely — so back from a session backgrounded the app
      // instead of returning to the chat list. The shell now owns back
      // explicitly and reproduces the minimize-at-root behaviour itself.
      // No hover or long-press tooltips anywhere in the app. Each tooltip's
      // text still reaches screen readers as its semantic label.
      builder: (context, child) => TooltipVisibility(
        visible: false,
        child: _StatusBarStyle(
          child: NotificationPopovers(
            navigatorKey: navigatorKey,
            child: TextSizeScope(
                child: DeskPrefsScope(
                    child: ActivityTickerScope(
                        child: AmbientEdgeGlow(
                            child: child ?? const SizedBox.shrink())))),
          ),
        ),
      ),
      home: widget.home ?? const AdaptiveHome(),
    );
  }
}

/// Status-bar glyphs follow the app theme, not the system appearance, so a
/// dark theme under a light system never gets black glyphs on near-black.
/// Wraps the navigator, so every phone route inherits it; an AppBar still
/// sets its own region over its own area.
///
/// TODO(ios-runner): the Info.plist needs UIViewControllerBasedStatusBarAppearance
/// set to YES (or left out, YES is the default). Older Flutter templates
/// write NO, and then iOS ignores this per-view-controller style.
class _StatusBarStyle extends StatelessWidget {
  const _StatusBarStyle({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return child;
    // Same light/dark split as buildAppTheme's brightness.
    final light = AppColors.bg.computeLuminance() > 0.18;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        // iOS reads statusBarBrightness (the backdrop), Android the icon ink.
        statusBarBrightness: light ? Brightness.light : Brightness.dark,
        statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
      ),
      child: child,
    );
  }
}
