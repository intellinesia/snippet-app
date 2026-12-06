import 'dart:async';

import 'package:flutter/material.dart';
import 'mobile_kit/tokens.dart' show kAndroidLook;
import 'package:flutter/semantics.dart';

import 'theme.dart';

// Phone dialog kit (spec W2-2, DL-01): one centred, opaque card for confirms
// and prompts. No backdrop blur; buttons 48 high.

/// Open [builder] as a centred card dialog. The card moves up with the
/// keyboard and never exceeds 85 percent of the screen.
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required String label,
  required WidgetBuilder builder,
}) {
  final instant = reduceMotion(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: label,
    barrierColor: AppColors.scrim,
    transitionDuration:
        instant ? const Duration(milliseconds: 1) : Motion.open,
    pageBuilder: (ctx, _, __) => SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(ctx).height -
                      MediaQuery.viewInsetsOf(ctx).bottom) *
                  0.85,
            ),
            child: Semantics(
              scopesRoute: true,
              namesRoute: true,
              label: label,
              explicitChildNodes: true,
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, anim, __, child) => FadeTransition(
      opacity: CurvedAnimation(
          parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse),
      child: child,
    ),
  );
}

/// A 48 high dialog action. On Android a text button aligned to the end of
/// the card; on iOS one half of the alert's bottom row. [primary] is the
/// action the dialog exists for; [danger] colours it as destructive.
class AppDialogButton extends StatelessWidget {
  const AppDialogButton(
    this.label, {
    super.key,
    required this.onTap,
    this.primary = false,
    this.danger = false,
    this.enabled = true,
    this.hint,
    this.autofocus = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool danger;
  final bool enabled;
  final String? hint;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final fg = !enabled
        ? AppColors.fg4
        : danger && primary
            ? AppColors.danger
            : primary || !kAndroidLook
                ? AppColors.fg1
                : AppColors.fg2;
    final android = kAndroidLook;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: enabled ? null : hint,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          autofocus: autofocus,
          onTap: enabled ? onTap : null,
          customBorder: android ? const StadiumBorder() : null,
          splashFactory: NoSplash.splashFactory,
          highlightColor: AppColors.fg1.withValues(alpha: 0.06),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
            padding: EdgeInsets.symmetric(horizontal: android ? 16 : 12),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: sans(android ? 14 : 16, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cancel then confirm. Android: text buttons at the end of the card,
/// stacked at the end when a label would not fit. iOS: an alert's bottom row
/// split by hairlines, stacked (confirm on top) when a label would wrap.
class AppDialogButtons extends StatelessWidget {
  const AppDialogButtons({
    super.key,
    required this.cancel,
    required this.confirm,
  });
  final AppDialogButton cancel;
  final AppDialogButton confirm;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (ctx, c) {
          final android = kAndroidLook;
          final scaler = MediaQuery.textScalerOf(ctx);
          double width(String s) => (TextPainter(
                text: TextSpan(text: s, style: sans(android ? 14 : 16)),
                textDirection: TextDirection.ltr,
                textScaler: scaler,
                maxLines: 1,
              )..layout())
                  .width;
          final line = Container(
              height: AppColors.hairline, color: AppColors.line);
          if (android) {
            final fits = width(cancel.label) + width(confirm.label) + 72 <=
                c.maxWidth;
            if (fits) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [cancel, const SizedBox(width: 8), confirm],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Semantics(sortKey: const OrdinalSortKey(1), child: confirm),
                Semantics(sortKey: const OrdinalSortKey(0), child: cancel),
              ],
            );
          }
          final each = c.maxWidth / 2 - 24;
          if (width(cancel.label) > each || width(confirm.label) > each) {
            // Reading order stays Cancel first; the confirm sits on top visually.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line,
                Semantics(sortKey: const OrdinalSortKey(1), child: confirm),
                line,
                Semantics(sortKey: const OrdinalSortKey(0), child: cancel),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              line,
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: cancel),
                    Container(
                        width: AppColors.hairline, color: AppColors.line),
                    Expanded(child: confirm),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

/// The dialog card: title, optional body, optional middle, then [buttons].
/// Android follows the Material dialog (start-aligned, actions at the end);
/// iOS follows the alert (centred, actions across the bottom).
class AppDialogCard extends StatelessWidget {
  const AppDialogCard({
    super.key,
    required this.title,
    this.body,
    this.middle,
    required this.buttons,
  });
  final String title;
  final String? body;
  final Widget? middle;
  final Widget buttons;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final android = kAndroidLook;
    final align = android ? TextAlign.start : TextAlign.center;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: android ? 400 : 300),
      child: Material(
        color: AppColors.surface2,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(android ? 28 : 14)),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: android
                    ? const EdgeInsets.fromLTRB(24, 24, 24, 0)
                    : const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: align,
                        style: sans(android ? 22 : 17, color: AppColors.fg1)
                            .copyWith(height: android ? 28 / 22 : 22 / 17),
                      ),
                    ),
                    if (body != null && body!.isNotEmpty) ...[
                      SizedBox(height: android ? 16 : 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: Text(
                            body!,
                            textAlign: align,
                            style: sans(android ? 14 : 13,
                                    color: AppColors.fg2)
                                .copyWith(height: android ? 20 / 14 : 18 / 13),
                          ),
                        ),
                      ),
                    ],
                    if (middle != null) ...[
                      const SizedBox(height: 16),
                      middle!
                    ],
                  ],
                ),
              ),
              Padding(
                padding: android
                    ? const EdgeInsets.fromLTRB(16, 20, 16, 16)
                    : const EdgeInsets.only(top: 20),
                child: buttons,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The dialog text field: 48 high, radius 8, surface3 fill, hairline border,
/// 1.5 fg2 ring on focus, no autocorrect or suggestions.
class AppDialogField extends StatefulWidget {
  const AppDialogField({
    super.key,
    required this.controller,
    this.hint,
    this.autofocus = true,
    this.onSubmitted,
    this.minLines = 1,
    this.maxLines = 1,
  });
  final TextEditingController controller;
  final String? hint;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;
  final int minLines;
  final int maxLines;
  @override
  State<AppDialogField> createState() => _AppDialogFieldState();
}

class _AppDialogFieldState extends State<AppDialogField> {
  final _focus = FocusNode();
  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _focus.hasFocus ? AppColors.fg2 : AppColors.line,
            width: _focus.hasFocus ? 1.5 : 1,
          ),
        ),
        child: TextField(
          controller: widget.controller,
          focusNode: _focus,
          autofocus: widget.autofocus,
          autocorrect: false,
          enableSuggestions: false,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          onSubmitted: widget.onSubmitted,
          cursorColor: AppColors.fg1,
          style: sans(15, color: AppColors.fg1),
          decoration: InputDecoration(
            isCollapsed: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: InputBorder.none,
            hintText: widget.hint,
            hintStyle: sans(15, color: AppColors.fg3),
          ),
        ),
      );
}

/// Confirm dialog. With [typedName] the confirm stays disabled until the
/// field equals the name (trimmed, case sensitive). [action] runs on confirm;
/// returning an error string keeps the dialog open and shows it under the field.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  bool danger = false,
  String? typedName,
  Future<String?> Function()? action,
}) async {
  final r = await showAppDialog<bool>(
    context,
    label: title,
    builder: (_) => _ConfirmCard(
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      danger: danger,
      typedName: typedName,
      action: action,
    ),
  );
  return r == true;
}

class _ConfirmCard extends StatefulWidget {
  const _ConfirmCard({
    required this.title,
    required this.body,
    required this.confirmLabel,
    this.danger = false,
    this.typedName,
    this.action,
  });
  final String title;
  final String body;
  final String confirmLabel;
  final bool danger;
  final String? typedName;
  final Future<String?> Function()? action;
  @override
  State<_ConfirmCard> createState() => _ConfirmCardState();
}

class _ConfirmCardState extends State<_ConfirmCard> {
  final _c = TextEditingController();
  String? _error;
  bool _busy = false;

  bool get _ok =>
      widget.typedName == null || _c.text.trim() == widget.typedName!.trim();

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (!_ok || _busy) return;
    final a = widget.action;
    if (a == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() => _busy = true);
    final err = await a();
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final typed = widget.typedName != null;
    return AppDialogCard(
      title: widget.title,
      body: widget.body,
      middle: typed
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Type ${widget.typedName} to confirm',
                  style: sans(
                    12.5,
                    color: AppColors.fg1,
                  ),
                ),
                const SizedBox(height: 8),
                AppDialogField(controller: _c, onSubmitted: (_) => _confirm()),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: sans(12, color: AppColors.fg2)),
                ],
              ],
            )
          : (_error != null
              ? Text(_error!, style: sans(12, color: AppColors.fg2))
              : null),
      buttons: AppDialogButtons(
        cancel: AppDialogButton(
          'Cancel',
          autofocus: !typed,
          onTap: () => Navigator.pop(context, false),
        ),
        confirm: AppDialogButton(
          widget.confirmLabel,
          primary: true,
          danger: widget.danger,
          enabled: _ok && !_busy,
          hint: 'Type the name to enable',
          onTap: _confirm,
        ),
      ),
    );
  }
}

/// Text prompt: field prefilled and fully selected; the verb is disabled when
/// the text is empty or unchanged. Returns trimmed text or null.
Future<String?> showPromptDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  required String verb,
  int minLines = 1,
  int maxLines = 1,
  bool allowEmpty = false,
}) {
  return showAppDialog<String>(
    context,
    label: title,
    builder: (_) => _PromptCard(
      title: title,
      initial: initial,
      hint: hint,
      verb: verb,
      minLines: minLines,
      maxLines: maxLines,
      allowEmpty: allowEmpty,
    ),
  );
}

class _PromptCard extends StatefulWidget {
  const _PromptCard({
    required this.title,
    required this.initial,
    this.hint,
    required this.verb,
    required this.minLines,
    required this.maxLines,
    this.allowEmpty = false,
  });
  final String title;
  final String initial;
  final String? hint;
  final String verb;
  final int minLines;
  final int maxLines;
  final bool allowEmpty;
  @override
  State<_PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends State<_PromptCard> {
  late final _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _ok {
    final t = _c.text.trim();
    return (t.isNotEmpty || widget.allowEmpty) &&
        (widget.initial.isEmpty || t != widget.initial.trim());
  }

  void _done() {
    if (_ok) Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) => AppDialogCard(
        title: widget.title,
        middle: AppDialogField(
          controller: _c,
          hint: widget.hint,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          onSubmitted: widget.maxLines > 1 ? null : (_) => _done(),
        ),
        buttons: AppDialogButtons(
          cancel:
              AppDialogButton('Cancel', onTap: () => Navigator.pop(context)),
          confirm: AppDialogButton(
            widget.verb,
            primary: true,
            enabled: _ok,
            hint: 'Enter a new value to enable',
            onTap: _done,
          ),
        ),
      );
}
