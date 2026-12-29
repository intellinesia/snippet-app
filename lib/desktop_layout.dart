import 'package:flutter/material.dart';
import 'snippet_icons.dart';

import 'mobile_kit.dart' show MkCompactHeader, MkIconButton, kAndroidLook;
import 'platform.dart';
import 'settings_form.dart';
import 'tap_detector.dart';
import 'settings_guard.dart';
import 'theme.dart';
import 'widgets.dart' show EmptyState, EmptyMood;

class MasterDetail extends StatelessWidget {
  const MasterDetail({
    super.key,
    required this.master,
    required this.detail,
    this.masterWidth = 320,
  });

  final Widget master;
  final Widget detail;
  final double masterWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, c) =>
          Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
            width: c.maxWidth.isFinite
                ? masterWidth.clamp(0, c.maxWidth * 0.4).toDouble()
                : masterWidth,
            child: master),
        VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
        Expanded(child: detail),
      ]),
    );
  }
}

class MasterPane extends StatelessWidget {
  const MasterPane({
    super.key,
    required this.title,
    this.actions = const [],
    this.search,
    required this.children,
    this.empty,
  });

  final String title;
  final List<Widget> actions;
  final Widget? search;
  final List<Widget> children;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(S.s16, S.s16, S.s12, S.s8),
        child: Row(children: [
          Expanded(
            child: Text(title,
                style: sans(15, weight: W.strong, color: AppColors.fg1)),
          ),
          ...actions,
        ]),
      ),
      if (search != null)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s12, 0, S.s12, S.s8),
          child: search,
        ),
      Expanded(
        child: children.isEmpty && empty != null
            ? Padding(padding: EdgeInsets.all(S.s16), child: empty)
            : ListView(
                padding: EdgeInsets.fromLTRB(S.s8, 0, S.s8, S.s16),
                children: children,
              ),
      ),
    ]);
  }
}

class DetailEmpty extends StatelessWidget {
  const DetailEmpty(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    return EmptyState(title: message, mood: EmptyMood.resting);
  }
}

class SettingsBack extends StatelessWidget {
  const SettingsBack(this.label, {super.key, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: TapDetector(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: S.s4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(SnippetIcons.caretLeft, size: 16, color: AppColors.fg3),
              SizedBox(width: S.s2),
              Text(label, style: sans(13, color: AppColors.fg3)),
            ]),
          ),
        ),
      ),
    );
  }
}

class SettingsBreadcrumb {
  const SettingsBreadcrumb({
    required this.parent,
    required this.title,
    required this.onBack,
  });

  final String parent;
  final String title;
  final VoidCallback onBack;
}

class SettingsBreadcrumbController extends ChangeNotifier {
  SettingsBreadcrumb? _current;
  Object? _owner;
  List<Widget> _actions = const [];
  Object? _actionsOwner;

  /// Asks before Settings drops an edit on any of its pages.
  final guard = SettingsGuard();
  // Pages clear a frame after they unmount, which can land after the dialog
  // that owns this controller has closed.
  bool _disposed = false;

  SettingsBreadcrumb? get current => _current;

  /// The page's main actions, shown at the right of the desktop header.
  List<Widget> get actions => _actions;

  void setActions(Object owner, List<Widget> actions) {
    if (_disposed || (actions.isEmpty && _actions.isEmpty)) return;
    _actionsOwner = owner;
    _actions = actions;
    notifyListeners();
  }

  void clearActions(Object owner) {
    if (_disposed || _actionsOwner != owner) return;
    _actionsOwner = null;
    _actions = const [];
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void set(Object owner, SettingsBreadcrumb crumb) {
    if (_disposed) return;
    final prev = _current;
    _owner = owner;
    _current = crumb;
    if (prev == null ||
        prev.parent != crumb.parent ||
        prev.title != crumb.title) {
      notifyListeners();
    }
  }

  void clear([Object? owner]) {
    if (_disposed) return;
    if (owner != null && _owner != owner) return;
    if (_current == null) return;
    _owner = null;
    _current = null;
    notifyListeners();
  }
}

/// Set by the desktop Settings page and the phone sheet: they draw the page
/// title and back, so page headers and columns inside give that chrome up.
class SettingsChromeScope extends InheritedWidget {
  const SettingsChromeScope({
    super.key,
    this.breadcrumb,
    required super.child,
  });

  final SettingsBreadcrumbController? breadcrumb;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsChromeScope>() != null;

  /// Desktop Settings: rows lie on the reader itself, with lines between.
  static bool flat(BuildContext context) => !kMobile && of(context);

  static SettingsBreadcrumbController? breadcrumbOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsChromeScope>()
          ?.breadcrumb;

  @override
  bool updateShouldNotify(SettingsChromeScope oldWidget) =>
      breadcrumb != oldWidget.breadcrumb;
}

/// How much room a desktop Settings page has for its controls.
class SettingsFit extends InheritedWidget {
  const SettingsFit({super.key, required this.width, required super.child});
  final double width;

  static Widget wrap(Widget child) => LayoutBuilder(
      builder: (_, box) => SettingsFit(width: box.maxWidth, child: child));

  static ({double control, bool stacked}) of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<SettingsFit>()?.width;
    return w == null || w >= 600
        ? (control: 240, stacked: false)
        : w >= 470
            ? (control: 172, stacked: false)
            : (control: double.infinity, stacked: true);
  }

  @override
  bool updateShouldNotify(SettingsFit old) => width != old.width;
}

/// Desktop Settings content: one column of 680, centred in the reader.
class SettingsReadingColumn extends StatelessWidget {
  const SettingsReadingColumn({super.key, this.top = 0, required this.children});
  final double top;
  final List<Widget> children;

  static const double side = 32;
  static const double maxWidth = 680;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(side, top, side, 48),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: maxWidth),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children),
          ),
        ),
      );
}

/// The line under a desktop Settings title that says what the page is for.
class SettingsIntro extends StatelessWidget {
  const SettingsIntro(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child:
            Text(text, style: sans(13, height: 19 / 13, color: AppColors.fg3)),
      );
}

/// Puts [actions] in the desktop Settings header while it is shown.
class SettingsHeaderActions extends StatefulWidget {
  const SettingsHeaderActions(
      {super.key, required this.actions, required this.child});
  final List<Widget> actions;
  final Widget child;

  @override
  State<SettingsHeaderActions> createState() => _SettingsHeaderActionsState();
}

class _SettingsHeaderActionsState extends State<SettingsHeaderActions> {
  SettingsBreadcrumbController? _ctrl;

  void _sync() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctrl?.setActions(this, widget.actions);
      });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ctrl = SettingsChromeScope.breadcrumbOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(SettingsHeaderActions old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    final c = _ctrl;
    WidgetsBinding.instance.addPostFrameCallback((_) => c?.clearActions(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Unified desktop nested Settings page: hoists `← Parent / Title` into the
/// modal's single top bar, scrolls the form cleanly, and pins actions in a
/// bottom bar so Save / Cancel / Delete never scroll away.
class SettingsNestedPage extends StatefulWidget {
  const SettingsNestedPage({
    super.key,
    required this.parent,
    required this.title,
    required this.onBack,
    required this.children,
    this.identity,
    this.footerLeft,
    this.footerRight,
  });

  final String parent;
  final String title;
  final VoidCallback onBack;
  final Widget? identity;
  final List<Widget> children;
  final Widget? footerLeft;
  final Widget? footerRight;

  @override
  State<SettingsNestedPage> createState() => _SettingsNestedPageState();
}

class _SettingsNestedPageState extends State<SettingsNestedPage> {
  SettingsBreadcrumbController? _ctrl;

  void _sync() {
    final c = _ctrl;
    if (c == null) return;
    final crumb = SettingsBreadcrumb(
      parent: widget.parent,
      title: widget.title,
      onBack: widget.onBack,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      c.set(this, crumb);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = SettingsChromeScope.breadcrumbOf(context);
    if (next != _ctrl) {
      _ctrl?.clear(this);
      _ctrl = next;
    }
    _sync();
  }

  @override
  void didUpdateWidget(SettingsNestedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parent != widget.parent ||
        oldWidget.title != widget.title ||
        oldWidget.onBack != widget.onBack) {
      _sync();
    }
  }

  @override
  void dispose() {
    final c = _ctrl;
    if (c != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => c.clear(this));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final inDialog = SettingsChromeScope.of(context) && !kMobile;
    final hasFooter = widget.footerLeft != null || widget.footerRight != null;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.identity != null) ...[
          widget.identity!,
          Container(
            margin: const EdgeInsets.only(top: 16, bottom: 20),
            height: 1,
            color: AppColors.line,
          ),
        ],
        ...widget.children,
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: inDialog
              ? SettingsReadingColumn(children: [content])
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: content,
                    ),
                  ),
                ),
        ),
        if (hasFooter)
          Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: EdgeInsets.symmetric(
                horizontal: SettingsReadingColumn.side, vertical: 6),
            decoration: BoxDecoration(
              color: inDialog ? null : AppColors.surface1,
              border: Border(top: BorderSide(color: AppColors.line)),
            ),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(
                    maxWidth: inDialog
                        ? SettingsReadingColumn.maxWidth
                        : double.infinity),
                child: Row(
                  children: [
                    if (widget.footerLeft != null) widget.footerLeft!,
                    const Spacer(),
                    if (widget.footerRight != null) widget.footerRight!,
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Compact identity strip at the top of a nested Settings detail page.
class SettingsIdentityStrip extends StatelessWidget {
  const SettingsIdentityStrip({
    super.key,
    required this.leading,
    required this.title,
    this.badge,
    this.subtitle,
    this.trailing,
  });

  final Widget leading;
  final String title;
  final Widget? badge;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            alignment: Alignment.center,
            child: leading,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(14.5,
                            weight: FontWeight.w600, color: AppColors.fg1)),
                    if (badge != null) badge!,
                  ],
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(11.5, color: AppColors.fg3)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      );
}

/// Registers a breadcrumb in the Settings dialog's top bar around a custom
/// full-height child (e.g. a split file browser that manages its own scroll).
class SettingsBreadcrumbHost extends StatefulWidget {
  const SettingsBreadcrumbHost({
    super.key,
    required this.parent,
    required this.title,
    required this.onBack,
    required this.child,
  });

  final String parent;
  final String title;
  final VoidCallback onBack;
  final Widget child;

  @override
  State<SettingsBreadcrumbHost> createState() => _SettingsBreadcrumbHostState();
}

class _SettingsBreadcrumbHostState extends State<SettingsBreadcrumbHost> {
  SettingsBreadcrumbController? _ctrl;

  void _sync() {
    final c = _ctrl;
    if (c == null) return;
    final crumb = SettingsBreadcrumb(
      parent: widget.parent,
      title: widget.title,
      onBack: widget.onBack,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      c.set(this, crumb);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = SettingsChromeScope.breadcrumbOf(context);
    if (next != _ctrl) {
      _ctrl?.clear(this);
      _ctrl = next;
    }
    _sync();
  }

  @override
  void didUpdateWidget(SettingsBreadcrumbHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parent != widget.parent ||
        oldWidget.title != widget.title ||
        oldWidget.onBack != widget.onBack) {
      _sync();
    }
  }

  @override
  void dispose() {
    final c = _ctrl;
    if (c != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => c.clear(this));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class SettingsHeader extends StatelessWidget {
  const SettingsHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.back,
    this.compact = false,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? back;
  final bool compact;
  final VoidCallback? onBack;

  /// Inside the overlay a page's own top header keeps only its description
  /// and actions; a sub-view header with its own back stays whole.
  Widget? _hosted(BuildContext context) {
    if (!SettingsChromeScope.of(context) || back != null || onBack != null) {
      return null;
    }
    final sub = subtitle ?? '';
    if (!kMobile) {
      return SettingsHeaderActions(
        actions: actions,
        child: sub.isEmpty ? const SizedBox.shrink() : SettingsIntro(sub),
      );
    }
    if (sub.isEmpty && actions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Expanded(
          child: Text(sub,
              style:
                  sans(kMobile ? 13 : 12, height: 1.45, color: AppColors.fg3)),
        ),
        for (final a in actions) ...[SizedBox(width: S.s8), a],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hosted = _hosted(context);
    if (hosted != null) return hosted;
    if (compact && kMobile) {
      // The same bar as Settings and the tab roots: back, the compact
      // title, actions at the top right.
      final android = kAndroidLook;
      final backBtn = MkIconButton(
          icon: android ? 'arrow-left' : 'chevron-left',
          label: 'Back',
          onTap: onBack ?? () => Navigator.maybePop(context));
      return MkCompactHeader(
        title: title,
        leading: backBtn,
        trailing: actions.isEmpty
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: actions),
      );
    }
    if (compact) {
      // Design language v7: 56 tall, 40 back circle, centred 17/600 title.
      return SizedBox(
        height: Grouped.headerHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Grouped.gutter),
          child: Stack(alignment: Alignment.center, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 56),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Grouped.pageTitleStyle(),
              ),
            ),
            Row(children: [
              GroupedCircleButton(
                icon: 'chevron-left',
                tooltip: 'Back',
                onTap: onBack ?? () => Navigator.maybePop(context),
              ),
              const Spacer(),
              ...actions,
            ]),
          ]),
        ),
      );
    }
    return Padding(
      // Desktop: flush with the editorial column, matching section labels below.
      padding: kMobile
          ? const EdgeInsets.fromLTRB(0, 4, 0, 8)
          : const EdgeInsets.fromLTRB(0, 0, 0, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (back != null) ...[back!, SizedBox(height: S.s8)],
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: kMobile
                      ? sans(24, weight: FontWeight.w600, color: AppColors.fg1)
                      : sans(16,
                          weight: FontWeight.w500,
                          height: 1.3,
                          color: AppColors.fg1)),
            ),
            for (final a in actions) ...[SizedBox(width: S.s8), a],
          ]),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            SizedBox(height: S.s4),
            Text(subtitle!,
                style: kMobile
                    ? Grouped.subStyle()
                    : sans(12.5, height: 1.45, color: AppColors.fg3)),
          ],
        ],
      ),
    );
  }
}

class SettingsColumn extends StatelessWidget {
  const SettingsColumn(
      {super.key, required this.children, this.deskMaxWidth = 720});
  final List<Widget> children;
  // Tables (Wakes) need more measure than prose settings.
  final double deskMaxWidth;

  @override
  Widget build(BuildContext context) {
    if (SettingsChromeScope.flat(context)) {
      return SettingsReadingColumn(children: children);
    }
    // One centred column: 680 on phone, one 720 measure on desktop.
    return SingleChildScrollView(
      padding: kMobile
          ? const EdgeInsets.fromLTRB(24, 24, 24, 40)
          : const EdgeInsets.fromLTRB(32, 28, 32, 48),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxWidth: kMobile ? Grouped.contentMaxWidth - 48 : deskMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}
