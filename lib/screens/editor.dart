import 'package:flutter/material.dart';

import '../mobile_kit/chrome.dart' show MkSheetPage, mkBackButton;
import '../mobile_kit/controls.dart' show MkAction, MkActionCluster;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:re_editor/re_editor.dart';

import '../api.dart';
import '../highlight.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';

/// Editable code view for one file. Loads via /fs/file, edits with re_editor
/// (syntax highlighting + line numbers), saves via /fs/write with optimistic
/// concurrency — if the file changed on disk since open, the user chooses to
/// overwrite or reload. Binary/oversized files are refused (read-only viewer).
class EditorScreen extends StatefulWidget {
  final DaemonClient client;
  final String path;
  final String name;
  final VoidCallback? onClose; // dismiss when hosted in a desktop panel
  const EditorScreen(
      {super.key,
      required this.client,
      required this.path,
      required this.name,
      this.onClose});
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  final CodeLineEditingController _controller = CodeLineEditingController();
  final FocusNode _focus = FocusNode();
  bool _wrap = false;
  String _hash = '';
  String _initial = '';
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _focus.addListener(_onFocus);
    _load();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  // Whether the file arrived with CRLF endings (restored on save).
  bool _crlf = false;

  String _normalized(String s) =>
      s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  String _forSave() {
    final text = _normalized(_controller.text);
    return _crlf ? text.replaceAll('\n', '\r\n') : text;
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  void _onChanged() {
    final d = _normalized(_controller.text) != _initial;
    if (d != _dirty && mounted) setState(() => _dirty = d);
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final f = await widget.client.readFile(widget.path);
      if (!mounted) return;
      if (!f.editable) {
        setState(() {
          _error = f.binary
              ? 'Binary file — not editable.'
              : 'File is too large to edit safely.';
          _loading = false;
        });
        return;
      }
      // The editor normalizes to LF internally: remember the file's dominant
      // line ending so the dirty check compares like-for-like and save restores
      // the original style instead of rewriting every line ending.
      _crlf = f.content.contains('\r\n');
      _initial = _normalized(f.content);
      _hash = f.hash;
      _controller.text = f.content;
      setState(() {
        _loading = false;
        _dirty = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = thrownText(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _save({bool force = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final body = _forSave();
      final saved = _normalized(body);
      final r = await widget.client
          .writeFile(widget.path, body, prevHash: force ? null : _hash);
      if (!mounted) return;
      if (r['ok'] == true) {
        _initial = saved;
        _hash = r['hash'] as String? ?? _hash;
        final dirty = _normalized(_controller.text) != saved;
        setState(() {
          _dirty = dirty;
          _saving = false;
        });
        toast(context, 'Saved');
        return;
      }
      setState(() => _saving = false);
      if (r['conflict'] == true) {
        await _conflictSheet();
      } else {
        toast(context, (r['error'] as String?) ?? 'Save failed', danger: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, thrownText(e), danger: true);
      }
    }
  }

  Future<void> _conflictSheet() async {
    final choice = await showAppSheet<String>(context,
        title: 'File changed on disk',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                'This file was modified on the server since you opened it (likely by the agent). Keep your version, or reload theirs and lose your edits?',
                style: TS.ui()),
            SizedBox(height: S.s16),
            Btn('Overwrite with mine',
                icon: 'check',
                onTap: () => Navigator.pop(context, 'overwrite')),
            SizedBox(height: S.s8),
            Btn('Reload theirs',
                variant: BtnVariant.secondary,
                onTap: () => Navigator.pop(context, 'reload')),
            SizedBox(height: S.s8),
            Btn('Cancel',
                variant: BtnVariant.ghost, onTap: () => Navigator.pop(context)),
          ],
        ));
    if (choice == 'overwrite') {
      await _save(force: true);
    } else if (choice == 'reload') {
      await _load();
    }
  }

  void _exit() => (widget.onClose ?? () => Navigator.pop(context))();

  Future<void> _maybePop() async {
    if (!_dirty) {
      _exit();
      return;
    }
    final discard = await confirmAction(
      context,
      title: 'Discard changes?',
      body: 'You have unsaved edits to this file.',
      confirmLabel: 'Discard',
    );
    if (discard && mounted) _exit();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    Future<void> more(BuildContext anchor) async {
      final pick = await showAppMenu<String>(context, anchor: anchor, items: [
        if (_controller.canRedo)
          appMenuRow<String>(value: 'redo', icon: 'redo', label: 'Redo'),
        appMenuRow<String>(
            value: 'wrap', icon: 'wrap', label: 'Wrap lines', selected: _wrap),
      ]);
      if (!mounted) return;
      if (pick == 'redo' && _controller.canRedo) _controller.redo();
      if (pick == 'wrap') setState(() => _wrap = !_wrap);
    }

    final save = Btn('Save',
        busy: _saving,
        small: true,
        variant: _dirty ? BtnVariant.primary : BtnVariant.secondary,
        disabled: _saving || !_dirty,
        onTap: () => _save());
    final ready = !_loading && _error == null;
    final actions = <Widget>[
      if (ready) ...[
        _UndoRedo(controller: _controller),
        IconBtn('wrap',
            size: 36,
            iconSize: 18,
            active: _wrap,
            tooltip: _wrap ? 'Stop wrapping lines' : 'Wrap lines',
            onTap: () => setState(() => _wrap = !_wrap)),
        SizedBox(width: S.s4),
        save,
        SizedBox(width: S.s8),
      ],
    ];
    // Phone: Undo and More share one pill, as the file viewer's do, then Save.
    final phoneActions = <Widget>[
      if (ready) ...[
        _OnChange(
          controller: _controller,
          builder: (context) => Builder(
            builder: (anchor) => MkActionCluster(actions: [
              MkAction('undo', 'Undo',
                  _controller.canUndo ? _controller.undo : null),
              MkAction('more-horizontal', 'More', () => more(anchor)),
            ]),
          ),
        ),
        const SizedBox(width: 4),
        save,
        const SizedBox(width: 4),
      ],
    ];
    final content = <Widget>[
            if (_saving)
              LinearProgressIndicator(
                  minHeight: 2,
                  backgroundColor: AppColors.surface2,
                  color: AppColors.accent),
            if (_loading)
              const Expanded(child: DeskPageSkeleton())
            else if (_error != null)
              Expanded(
                  child: EmptyState(
                      icon: 'file', title: "Can't edit", body: _error!))
            else ...[
              Expanded(
                child: CodeEditor(
                  controller: _controller,
                  focusNode: _focus,
                  wordWrap: _wrap,
                  padding: EdgeInsets.fromLTRB(S.s4, S.s8, S.s12, S.s32),
                  style: codeEditorStyle(widget.name),
                  indicatorBuilder:
                      (context, editingController, chunkController, notifier) {
                    return Row(children: [
                      DefaultCodeLineNumber(
                          controller: editingController, notifier: notifier),
                      if (kMobile) SizedBox(width: S.s8),
                      if (!kMobile)
                        DefaultCodeChunkIndicator(
                            width: 20,
                            controller: chunkController,
                            notifier: notifier),
                    ]);
                  },
                ),
              ),
              if (kMobile && _focus.hasFocus)
                _KeyBar(controller: _controller, onDone: _focus.unfocus),
            ],
    ];
    return PopScope(
      // Unsaved edits ask before going back, by the arrow or the system back.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybePop();
      },
      child: kMobile
          // Phone: the Settings shell, the file's folder on top of the code.
          ? Scaffold(
              backgroundColor: AppColors.bg,
              body: MkSheetPage(
                title: widget.name,
                leading: mkBackButton(_maybePop),
                trailing:
                    Row(mainAxisSize: MainAxisSize.min, children: phoneActions),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        key: const ValueKey('editor-folder'),
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                        child: Text(_folder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sans(13, color: AppColors.fg3)),
                      ),
                      ...content,
                    ]),
              ),
            )
          : Scaffold(
              backgroundColor: AppColors.pageCanvas,
              body: SafeArea(
                bottom: false,
                child: Column(children: [
                  SnAppBar(
                    title: widget.name,
                    subtitle: _folder,
                    onBack: _maybePop,
                    actions: actions,
                  ),
                  ...content,
                ]),
              ),
            ),
    );
  }

  String get _folder {
    final i = widget.path.lastIndexOf('/');
    if (i <= 0) return widget.path;
    final dir = widget.path.substring(0, i);
    final parts = dir.split('/').where((p) => p.isNotEmpty).toList();
    if (kMobile && parts.isNotEmpty) return parts.last;
    return parts.length <= 2
        ? dir
        : '…/${parts.sublist(parts.length - 2).join('/')}';
  }
}

class _KeyBar extends StatelessWidget {
  const _KeyBar({required this.controller, required this.onDone});

  final CodeLineEditingController controller;
  final VoidCallback onDone;

  static const _symbols = [
    '{',
    '}',
    '(',
    ')',
    '[',
    ']',
    '<',
    '>',
    '=',
    ';',
    ':',
    '"',
    "'",
    '/',
    '\\',
    '|',
    '&',
    '_',
    '-',
    '+',
    '*',
    '!',
    '?',
    '#',
    r'$',
    '%',
    '`',
    '~',
  ];

  void _tap(VoidCallback action) {
    HapticFeedback.selectionClick();
    action();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      color: AppColors.overlay,
      child: Row(children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding:
                EdgeInsets.symmetric(horizontal: S.s6, vertical: S.s6),
            children: [
              _Key(label: 'Tab', onTap: () => _tap(controller.applyIndent)),
              _Key(
                  icon: 'arrow-left',
                  onTap: () =>
                      _tap(() => controller.moveCursor(AxisDirection.left))),
              _Key(
                  icon: 'arrow-right',
                  onTap: () =>
                      _tap(() => controller.moveCursor(AxisDirection.right))),
              _Key(
                  icon: 'chevron-up',
                  onTap: () =>
                      _tap(() => controller.moveCursor(AxisDirection.up))),
              _Key(
                  icon: 'chevron-down',
                  onTap: () =>
                      _tap(() => controller.moveCursor(AxisDirection.down))),
              Container(
                width: 1,
                margin: EdgeInsets.symmetric(
                    horizontal: S.s6, vertical: S.s6),
                color: AppColors.line,
              ),
              for (final sym in _symbols)
                _Key(
                    label: sym,
                    onTap: () => _tap(() => controller.replaceSelection(sym))),
            ],
          ),
        ),
        _Key(icon: 'keyboard', onTap: () => _tap(onDone)),
        SizedBox(width: S.s6),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({this.label, this.icon, required this.onTap});

  final String? label;
  final String? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: S.s2),
      child: Material(
        color: AppColors.hover,
        borderRadius: BorderRadius.circular(R.sm),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(R.sm),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 36),
            padding: EdgeInsets.symmetric(horizontal: S.s8),
            alignment: Alignment.center,
            child: icon != null
                ? AppIcon(icon!, size: 16, color: AppColors.fg1)
                : Text(label!, style: TS.code(AppColors.fg1)),
          ),
        ),
      ),
    );
  }
}

/// Rebuilds when the editor's text changes, after the frame when the change
/// comes while the frame is being built, as the editor's own changes can.
class _OnChange extends StatefulWidget {
  const _OnChange({required this.controller, required this.builder});
  final CodeLineEditingController controller;
  final WidgetBuilder builder;

  @override
  State<_OnChange> createState() => _OnChangeState();
}

class _OnChangeState extends State<_OnChange> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _UndoRedo extends StatefulWidget {
  const _UndoRedo({required this.controller});
  final CodeLineEditingController controller;

  @override
  State<_UndoRedo> createState() => _UndoRedoState();
}

class _UndoRedoState extends State<_UndoRedo> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(_UndoRedo old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconBtn('undo',
          size: 36,
          iconSize: 18,
          tooltip: 'Undo',
          onTap: c.canUndo ? c.undo : null),
      IconBtn('redo',
            size: 36,
            iconSize: 18,
            tooltip: 'Redo',
            onTap: c.canRedo ? c.redo : null),
    ]);
  }
}
