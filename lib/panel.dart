import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'glass.dart';

import 'platform.dart';
import 'shell_panel.dart';
import 'api.dart';
import 'media_views.dart';
import 'motion_routes.dart';
import 'theme.dart';

export 'shell_panel.dart'
    show ShellPanelPurpose, ShellPanelScope, ShellRequestScope;

enum PanelStyle { drawer, dialog }

/// Present [builder]'s screen as an overlay whose layout adapts to the window:
/// full-screen when narrow (phone / shrunk window), a right-side drawer or a
/// centered dialog when wide. Because the layout is chosen inside a LayoutBuilder,
/// it re-lays out live when the window crosses the breakpoint while open.
/// [builder] gets a `close` callback to dismiss.
Future<T?> presentScreen<T>(
  BuildContext context, {
  required Widget Function(BuildContext context, VoidCallback close) builder,
  PanelStyle style = PanelStyle.dialog,
  bool dismissible = true,
  double maxWidth = 720,
  double maxHeight = 640,
  ShellPanelPurpose? purpose,
  String panelId = '',
  DaemonClient? originClient,
  String? originSessionId,
  String? title,
  Widget Function(BuildContext context, VoidCallback closeTab)? sidePanel,
  List<String>? iconAgentIds,
}) {
  final host = ShellPanelScope.maybeOf(context);
  // Desktop opens every screen that names a purpose as a tab, never a dialog.
  if (!kMobile && purpose != null && host != null) {
    return host
        .open(ShellPanelRequest(
          purpose: purpose,
          id: panelId,
          client: originClient ?? DaemonScope.maybeOf(context) ?? host.client,
          sessionId: originSessionId ?? host.sessionId,
          title: title,
          sidePanel: sidePanel,
          iconAgentIds: iconAgentIds,
          builder: builder,
        ))
        .then((value) => value as T?);
  }
  if (kMobile) {
    // A page, not a dialog, so it gets the back swipe and the page spring.
    return Navigator.of(context, rootNavigator: true).push<T>(AppPageRoute<T>(
      backSwipe: dismissible,
      builder: (ctx) => _phonePage(builder(ctx, () => Navigator.of(ctx).pop())),
    ));
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: 'panel',
    barrierColor: AppColors.modalScrim,
    transitionDuration: Motion.fast,
    pageBuilder: (ctx, _, __) {
      void close() => Navigator.of(ctx).pop();
      // Host the screen directly; sub-pushes (file viewer, diff) go to the root
      // navigator over the panel, which is fine.
      final content = builder(ctx, close);
      return LayoutBuilder(builder: (lctx, c) {
        final wide = c.maxWidth >= kDesktopBreakpoint;
        if (!wide) {
          return _frame(content, rounded: false, edge: false);
        }
        if (style == PanelStyle.dialog) {
          return Center(
            child: Padding(
              padding: EdgeInsets.all(S.s24),
              child: ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
                  child: _frame(content, rounded: true)),
            ),
          );
        }
        final drawerMax = maxWidth.clamp(460.0, 640.0);
        final drawerW = c.maxWidth < 500
            ? c.maxWidth
            : (c.maxWidth * 0.36).clamp(460.0, drawerMax);
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
              width: drawerW,
              height: double.infinity,
              child: _frame(content, rounded: false, edge: true)),
        );
      });
    },
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(
          parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse);
      final narrow = MediaQuery.sizeOf(ctx).width < kDesktopBreakpoint;
      if (narrow && !reduceMotion(ctx)) {
        // Full-screen on a phone: rise like a sheet instead of a bare fade.
        return SlideTransition(
          position: Tween(begin: const Offset(0, 0.08), end: Offset.zero)
              .animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      }
      final transition = (style == PanelStyle.dialog)
          ? FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                  scale: Tween(begin: 0.98, end: 1.0).animate(curved),
                  child: child),
            )
          : SlideTransition(
              position: Tween(begin: const Offset(1, 0), end: Offset.zero)
                  .animate(curved),
              child: child,
            );
      return style == PanelStyle.dialog
          ? ModalGlass(child: transition)
          : transition;
    },
  );
}

/// Present a SELF-CONTAINED screen (no internal sub-pushes) as a centered modal
/// that returns a value. The screen's own `Navigator.pop(context, value)` closes
/// the modal and yields that value (e.g. AddInstanceScreen returning an Instance).
/// Falls back to a full-screen push on phones.
Future<T?> showModal<T>(
  BuildContext context,
  Widget child, {
  double width = 560,
  double height = 540,
}) {
  final view = View.of(context);
  final windowWidth = view.physicalSize.width / view.devicePixelRatio;
  if (windowWidth < kDesktopBreakpoint) {
    return Navigator.of(context)
        .push<T>(AppPageRoute<T>(builder: (_) => _phonePage(child)));
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'modal',
    barrierColor: AppColors.modalScrim,
    transitionDuration: Motion.fast,
    pageBuilder: (ctx, _, __) => Center(
      child: Padding(
        padding: EdgeInsets.all(S.s24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: height),
          child: _frame(child, rounded: true),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse);
      return ModalGlass(
        child: FadeTransition(
          opacity: curved,
          child: ScaleTransition(
              scale: Tween(begin: 0.98, end: 1.0).animate(curved),
              child: child),
        ),
      );
    },
  );
}

/// A presented phone page keeps clear of the status bar even when the screen
/// has no SafeArea or app bar of its own; inner SafeAreas then see no inset.
Widget _phonePage(Widget child) => ColoredBox(
      color: AppColors.pageBg,
      child: SafeArea(bottom: false, child: child),
    );

// Wide presentations (right drawer / centered dialog) sit on surface1 like
// every other popover, with the hosted Scaffolds re-based onto the same
// surface (single background, no darker strip). Narrow/full-screen keeps the
// plain shell background so phones look exactly as before.
Widget _frame(Widget child, {required bool rounded, bool edge = true}) {
  final panel = rounded || edge;
  final glass = panel && !kMobile;
  final color = !panel
      ? AppColors.bg
      : glass
          ? AppColors.windowBg
          : AppColors.glassSurface;
  final radius = BorderRadius.circular(R.card);
  Widget frost(Widget w) => glass
      ? BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28), child: w)
      : w;

  Widget themedBody = !panel
      ? child
      : Builder(
          builder: (ctx) => Theme(
            data: Theme.of(ctx).copyWith(
                scaffoldBackgroundColor: glass ? Colors.transparent : color,
                appBarTheme: glass
                    ? Theme.of(ctx).appBarTheme.copyWith(
                        backgroundColor: Colors.transparent,
                        surfaceTintColor: Colors.transparent)
                    : null),
            child: child,
          ),
        );

  if (rounded) {
    final card = ClipRRect(
      borderRadius: radius,
      child: frost(Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: AppColors.glassBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: themedBody,
      )),
    );
    // Desktop dialogs lift off the scrim by shadow.
    return kMobile
        ? card
        : DecoratedBox(
            decoration: BoxDecoration(
                borderRadius: radius, boxShadow: AppColors.sheetShadow),
            child: card,
          );
  }

  if (edge) {
    return ClipRect(
      child: frost(Container(
        decoration: BoxDecoration(
          color: color,
          border: Border(left: BorderSide(color: AppColors.glassBorder)),
        ),
        child: themedBody,
      )),
    );
  }

  return themedBody;
}
