import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../error_text.dart';
import '../api.dart';
import '../file_icons.dart';
import '../plain_error.dart';
import '../swr.dart';
import '../desktop_pick.dart';
import '../models.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell_nav.dart';
import 'shell_rail.dart';
import '../pull_refresh.dart';

/// Nesting step for a tree level.
///
/// Measured: a top-level row box sits at x8 and its child at x29 — 21px, not the
/// 20px a round number suggests. That 1px compounds on deep trees, so it is kept
/// exact.
const double kTreeIndentStep = 21;

/// A recursively browsable workspace tree. Each directory is fetched only when
/// first opened, then retained while the panel stays mounted.
///
/// Structure follows the measured reference panel: 26px rows with 12px inner
/// padding, nesting in 20px steps, and a muted filter field inset one surface
/// step into the panel.
///
/// Icons are deliberately monochrome. The previous per-extension palette (six
/// hues across .ts/.tsx/.json/.md/.rs/.dart) made a long listing read as noise;
/// in this shell colour is reserved for state, not file type.
class FileTreeSidebarPanel extends StatefulWidget {
  final Widget? header;
  final bool showHeader;
  const FileTreeSidebarPanel({
    super.key,
    this.header,
    this.showHeader = true,
    required this.client,
    required this.workspacePath,
    required this.onOpenFile,
    this.onHide,
  });

  final DaemonClient client;
  final String workspacePath;
  final void Function(String path, String name) onOpenFile;
  final VoidCallback? onHide;

  @override
  State<FileTreeSidebarPanel> createState() => _FileTreeSidebarPanelState();
}

class _FileTreeSidebarPanelState extends State<FileTreeSidebarPanel> {
  FsListing? _listing;
  bool _loading = true;
  String? _error;
  final Set<String> _expandedFolders = {};
  final Set<String> _loadingFolders = {};
  final Map<String, List<FsEntry>> _childrenByPath = {};
  final Map<String, String> _folderErrors = {};

  /// True while an upload is in flight. Guards the header action so a second
  /// tap cannot start an overlapping batch, and drives the icon's spinner.
  bool _uploading = false;

  late Revalidator _triggers = _watch();
  bool _revalidating = false;
  bool _refreshAgain = false;
  bool _refreshAgainBackground = true;

  Revalidator _watch() => Revalidator(
        client: widget.client,
        on: (e) =>
            const {DeviceEventHub.attachedToolResult, 'idle'}
                .contains(e['kind']) &&
            e['workspace'] == widget.workspacePath,
        onRevalidate: ({required bool force}) {
          if (!mounted || _uploading) return;
          refresh(background: true);
        },
      );

  @override
  void initState() {
    super.initState();
    refresh();
    _triggers;
  }

  @override
  void dispose() {
    _triggers.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FileTreeSidebarPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspacePath != widget.workspacePath ||
        oldWidget.client != widget.client) {
      _expandedFolders.clear();
      _loadingFolders.clear();
      _childrenByPath.clear();
      _folderErrors.clear();
      _listing = null;
      _loading = true;
      _error = null;
      _triggers.dispose();
      _triggers = _watch();
      refresh();
    }
  }

  /// Search opens as a POPOVER anchored under its button, not a centered dialog.
  ///
  /// An inline field would spend a slab of the panel's height on something used
  /// occasionally and push the tree down; a dialog takes over the whole window
  /// and puts the results nowhere near the control that asked for them.
  Future<void> _openFileSearch(BuildContext anchor) => showFileSearchDialog(
        context,
        anchor: anchor,
        client: widget.client,
        root: widget.workspacePath,
        onOpen: widget.onOpenFile,
      );

  Future<void> refresh({bool background = false}) async {
    if (_revalidating) {
      _refreshAgain = true;
      _refreshAgainBackground = _refreshAgainBackground && background;
      return;
    }
    _revalidating = true;
    try {
      var runBackground = background;
      do {
        _refreshAgain = false;
        _refreshAgainBackground = true;
        await _refreshOnce(background: runBackground);
        runBackground = _refreshAgainBackground;
      } while (_refreshAgain && mounted);
    } finally {
      _revalidating = false;
    }
  }

  Future<void> _refreshOnce({required bool background}) async {
    final client = widget.client;
    final workspacePath = widget.workspacePath;
    if (!background && mounted) {
      setState(() {
        if (_listing == null) _loading = true;
        _error = null;
      });
    }
    try {
      final res = await client.fs(
        workspacePath.isEmpty ? null : workspacePath,
      );
      if (!mounted ||
          client != widget.client ||
          workspacePath != widget.workspacePath) {
        return;
      }

      final expandedList = _expandedFolders.toList();
      final folderResults = await Future.wait(
        expandedList.map((path) async {
          try {
            final listing = await client.fs(path);
            return MapEntry<String, List<FsEntry>?>(path, listing.entries);
          } catch (_) {
            return MapEntry<String, List<FsEntry>?>(path, null);
          }
        }),
      );

      if (!mounted ||
          client != widget.client ||
          workspacePath != widget.workspacePath) {
        return;
      }

      setState(() {
        _listing = res;
        _error = null;
        for (final entry in folderResults) {
          if (entry.value != null) {
            _childrenByPath[entry.key] = entry.value!;
            _folderErrors.remove(entry.key);
          } else {
            _expandedFolders.remove(entry.key);
            _childrenByPath.remove(entry.key);
          }
        }
      });
    } catch (e) {
      if (!background && mounted) {
        setState(() => _error = thrownText(e));
      }
    } finally {
      if (!background && mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _toggleFolder(FsEntry entry) async {
    if (!entry.isDir) return;
    final path = entry.path;
    if (_expandedFolders.contains(path)) {
      setState(() => _expandedFolders.remove(path));
      return;
    }

    setState(() {
      _expandedFolders.add(path);
      _folderErrors.remove(path);
    });
    if (_childrenByPath.containsKey(path)) return;

    setState(() => _loadingFolders.add(path));
    final client = widget.client;
    final workspacePath = widget.workspacePath;
    try {
      final listing = await client.fs(path);
      if (!mounted ||
          client != widget.client ||
          workspacePath != widget.workspacePath) {
        return;
      }
      setState(() => _childrenByPath[path] = listing.entries);
    } catch (e) {
      if (mounted) setState(() => _folderErrors[path] = thrownText(e));
    } finally {
      if (mounted) setState(() => _loadingFolders.remove(path));
    }
  }

  String get _createDir => _listing?.path ?? widget.workspacePath;

  // Make a new item visible: open the folder it landed in.
  void _reveal(String dir) {
    if (dir != _createDir) _expandedFolders.add(dir);
  }

  Future<void> _newFile([String? into]) async {
    final dir = into ?? _createDir;
    final name = await promptText(context,
        title: 'New file', hint: 'name, e.g. notes.md', saveLabel: 'Create');
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    try {
      await widget.client.writeFile('$dir/$trimmed', '');
      if (!mounted) return;
      _reveal(dir);
      await refresh();
      if (mounted) toast(context, 'Created $trimmed');
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  Future<void> _newFolder([String? into]) async {
    final dir = into ?? _createDir;
    final name = await promptText(context,
        title: 'New folder', hint: 'folder name', saveLabel: 'Create');
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    try {
      await widget.client.mkdir('$dir/$trimmed');
      if (!mounted) return;
      _reveal(dir);
      await refresh();
      if (mounted) toast(context, 'Created $trimmed');
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  /// Upload files from this machine into the folder being browsed.
  ///
  /// Lands in the directory currently LISTED (`_createDir`), so an upload goes
  /// where you are looking rather than always to the workspace root.
  Future<void> _uploadFiles([String? into]) async {
    if (_uploading) return;
    List<PickedLocalFile> picked;
    try {
      picked = await pickLocalFiles();
    } catch (e) {
      if (mounted) {
        toast(context, 'Could not open the file picker: ${thrownText(e)}', danger: true);
      }
      return;
    }
    if (picked.isEmpty || !mounted) return;

    // Capture the destination ONCE: `_createDir` is derived from the listing,
    // and the listing is refreshed below, so reading it per iteration could send
    // later files somewhere else mid-upload.
    final dir = into ?? _createDir;
    setState(() => _uploading = true);
    var uploaded = 0;
    try {
      for (final f in picked) {
        try {
          await widget.client
              .uploadFile(await f.readAsBytes(), name: f.name, dir: dir);
          uploaded++;
        } catch (e) {
          if (mounted) toast(context, '${f.name}: ${thrownText(e)}', danger: true);
        }
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
    if (!mounted) return;
    if (uploaded > 0) {
      _reveal(dir);
      await refresh();
      if (mounted) {
        toast(context, 'Uploaded $uploaded file${uploaded == 1 ? '' : 's'}');
      }
    }
  }

  Future<void> _delete(FsEntry e) async {
    final ok = await confirmAction(
      context,
      title: 'Delete ${e.name}?',
      body: e.isDir
          ? 'Permanently deletes this folder and its contents from the machine.'
          : 'Permanently deletes this file from the machine.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    try {
      await widget.client.deletePath(e.path);
      if (!mounted) return;
      _expandedFolders.remove(e.path);
      _childrenByPath.remove(e.path);
      await refresh();
      if (mounted) toast(context, 'Deleted ${e.name}');
    } catch (err) {
      if (mounted) toast(context, "Couldn't delete ${e.name}: ${thrownText(err)}", danger: true);
    }
  }

  Future<void> _rename(FsEntry e) async {
    final name = await promptText(context,
        title: 'Rename', initial: e.name, saveLabel: 'Rename');
    final trimmed = name?.trim();
    if (!mounted || trimmed == null || trimmed.isEmpty || trimmed == e.name) {
      return;
    }
    if (trimmed.contains('/')) {
      toast(context, 'A name cannot contain /', danger: true);
      return;
    }
    final slash = e.path.lastIndexOf('/');
    final parent = slash > 0 ? e.path.substring(0, slash) : '';
    try {
      await widget.client.renamePath(e.path, '$parent/$trimmed');
      if (!mounted) return;
      _expandedFolders.remove(e.path);
      _childrenByPath.remove(e.path);
      await refresh();
      if (mounted) toast(context, 'Renamed to $trimmed');
    } catch (err) {
      if (mounted) {
        toast(context, "Couldn't rename ${e.name}: ${thrownText(err)}", danger: true);
      }
    }
  }

  String _relative(String path) {
    final root = _listing?.path ?? widget.workspacePath;
    return root.isNotEmpty && path.startsWith('$root/')
        ? path.substring(root.length + 1)
        : path;
  }

  /// Right-click menu for a row, or for the empty panel when [e] is null.
  Future<void> _contextMenu(FsEntry? e, Offset point) async {
    final dir = e == null ? _createDir : (e.isDir ? e.path : null);
    final choice = await showAppMenu<String>(
      context,
      point: point,
      minWidth: 200,
      maxWidth: 240,
      items: [
        if (e != null && !e.isDir)
          appMenuItem(value: 'open', label: 'Open', icon: 'file-text'),
        if (dir != null) ...[
          appMenuItem(value: 'file', label: 'New file', icon: 'file-plus'),
          appMenuItem(value: 'folder', label: 'New folder', icon: 'folder-plus'),
          appMenuItem(
              value: 'upload',
              label: 'Upload files',
              icon: 'upload',
              enabled: !_uploading),
        ],
        if (e != null) ...[
          const PopupMenuDivider(),
          appMenuItem(value: 'rename', label: 'Rename', icon: 'edit'),
          appMenuItem(value: 'copy', label: 'Copy path', icon: 'copy'),
          appMenuItem(
              value: 'copyRel', label: 'Copy relative path', icon: 'copy'),
          const PopupMenuDivider(),
          appMenuItem(
              value: 'delete', label: 'Delete', icon: 'trash', danger: true),
        ],
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        widget.onOpenFile(e!.path, e.name);
      case 'file':
        await _newFile(dir);
      case 'folder':
        await _newFolder(dir);
      case 'upload':
        await _uploadFiles(dir);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: e!.path));
        if (mounted) toast(context, 'Copied path');
      case 'copyRel':
        await Clipboard.setData(ClipboardData(text: _relative(e!.path)));
        if (mounted) toast(context, 'Copied relative path');
      case 'rename':
        await _rename(e!);
      case 'delete':
        await _delete(e!);
    }
  }

  /// The "+" menu, anchored under its own button.
  ///
  /// This was a modal sheet — a full barrier and a centered card for two items,
  /// which read as leaving the panel rather than adding to it. `below` because
  /// the button sits at the top of the window, `alignEnd` because it is at the
  /// right end of the header.
  Future<void> _openAddMenu(BuildContext anchor) async {
    final choice = await showAppMenu<String>(
      context,
      anchor: anchor,
      below: true,
      alignEnd: true,
      minWidth: 200,
      maxWidth: 240,
      items: [
        appMenuItem(
          value: 'file',
          label: 'New file',
          icon: 'file-plus',
          height: 36,
        ),
        appMenuItem(
          value: 'folder',
          label: 'New folder',
          icon: 'folder-plus',
          height: 36,
        ),
      ],
    );
    if (!mounted) return;
    if (choice == 'file') await _newFile();
    if (choice == 'folder') await _newFolder();
  }

  Widget _desktopHeader() => Container(
        height: PaneRow.height,
        padding: EdgeInsets.fromLTRB(S.of(18), 0, S.s8, 0),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.paneLine, width: AppColors.hairline)),
        ),
        child: Row(children: [
          if (widget.header != null)
            Expanded(child: widget.header!)
          else
            Expanded(
              child: Text('File Tree',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(PaneRow.label, color: AppColors.fg3)),
            ),
          Builder(
            builder: (ctx) => IconBtn('search',
                size: 26,
                iconSize: 13,
                tooltip: 'Search files',
                onTap: () => _openFileSearch(ctx)),
          ),
          IconBtn('upload',
              size: 26,
              iconSize: 13,
              tooltip: 'Upload files',
              active: _uploading,
              onTap: _uploading ? null : _uploadFiles),
          Builder(
            builder: (ctx) => IconBtn('plus',
                size: 26,
                iconSize: 13,
                tooltip: 'New file or folder',
                onTap: _listing == null ? null : () => _openAddMenu(ctx)),
          ),
          if (widget.onHide != null)
            IconBtn('chevron-right',
                size: 26,
                iconSize: 13,
                tooltip: 'Hide files',
                onTap: widget.onHide),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final wsName = widget.workspacePath.isEmpty
        ? 'Workspace'
        : lastPathSegment(widget.workspacePath, ifEmpty: 'Workspace');
    final entries = _listing?.entries ?? const <FsEntry>[];

    final tree = PullToRefresh(
      onRefresh: refresh,
      child: Container(
        color: kMobile ? AppColors.pageBg : Colors.transparent,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Horizontal insets belong to each child (the section header carries
          // its own), so the list itself only manages the top and tail.
          padding: EdgeInsets.only(top: kMobile ? S.s8 : 0, bottom: S.s16),
          children: [
            if (widget.showHeader)
              kMobile ? ShellSectionHeader(
                label: 'File Tree',
                leading: widget.header,
                actions: [
                // `Builder` gives each menu a context that anchors to its OWN
                // button: `Element.findRenderObject` walks DOWN to the button's
                // box, so the popover opens under the control that summoned it
                // rather than at the panel's corner.
                Builder(
                  builder: (ctx) => ShellSectionAction(
                    small: true,
                    icon: 'search',
                    tooltip: 'Search files',
                    onTap: () => _openFileSearch(ctx),
                  ),
                ),
                Builder(
                  builder: (ctx) => ShellSectionAction(
                    small: true,
                    icon: 'upload',
                    tooltip: 'Upload files',
                    // Enabled before the first listing arrives: `_createDir` falls
                    // back to the workspace root, so an upload is valid even while
                    // the tree is still loading. Tinted while busy — accent is the
                    // state channel, and "uploading" is a state.
                    active: _uploading,
                    onTap: _uploading ? null : _uploadFiles,
                  ),
                ),
                Builder(
                  builder: (ctx) => ShellSectionAction(
                    small: true,
                    icon: 'plus',
                    tooltip: 'New file or folder',
                    onTap: _listing == null ? null : () => _openAddMenu(ctx),
                  ),
                ),
                if (widget.onHide != null)
                  ShellSectionAction(
                    small: true,
                    icon: 'chevron-right',
                    tooltip: 'Hide files',
                    onTap: widget.onHide,
                  ),
              ],
            ) : _desktopHeader(),
            if (kMobile) _workspaceRow(wsName) else SizedBox(height: S.s2),
            if (_loading && _listing == null)
              Padding(
                padding: EdgeInsets.symmetric(vertical: S.s24),
                child: Center(
                  child: Spinner(size: 18),
                ),
              )
            else if (_error != null)
              _rootError()
            else if (entries.isEmpty)
              kMobile
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(
                          S.s20, S.of(18), S.s20, S.of(18)),
                      child: Text('Empty directory', style: TS.meta()),
                    )
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 32),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text('Empty directory',
                              style: sans(12.5,
                                  weight: W.label, color: AppColors.fg3)),
                          const SizedBox(height: 4),
                          Text('This folder has no files yet',
                              textAlign: TextAlign.center,
                              style: sans(12,
                                  color: Color.lerp(AppColors.fg3,
                                      AppColors.panelBg, 0.4))),
                        ]),
                      ),
                    )
            else
              ..._buildRows(entries, depth: 0),
          ],
        ),
      ),
    );
    if (kMobile) return tree;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: (d) => _contextMenu(null, d.globalPosition),
      child: tree,
    );
  }

  List<Widget> _buildRows(
    List<FsEntry> entries, {
    required int depth,
  }) {
    final rows = <Widget>[];
    for (final entry in entries) {
      final expanded = _expandedFolders.contains(entry.path);
      final children = _childrenByPath[entry.path] ?? const <FsEntry>[];
      rows.add(FileTreeRow(
        entry: entry,
        depth: depth,
        expanded: expanded,
        loading: _loadingFolders.contains(entry.path),
        hasError: _folderErrors.containsKey(entry.path),
        onTap: () => entry.isDir
            ? _toggleFolder(entry)
            : widget.onOpenFile(entry.path, entry.name),
        onMenu: kMobile ? null : (at) => _contextMenu(entry, at),
      ));
      if (expanded && children.isNotEmpty) {
        rows.addAll(_buildRows(children, depth: depth + 1));
      }
      if (expanded && _folderErrors.containsKey(entry.path)) {
        rows.add(Padding(
          padding: EdgeInsets.only(
              left: kSidebarContentInset +
                  kNavPadH +
                  (depth + 1) * kTreeIndentStep,
              right: kSidebarContentInset,
              top: S.s2,
              bottom: S.s6),
          child: Text('Could not load folder',
              style: sans(11, color: AppColors.danger)),
        ));
      }
    }
    return rows;
  }

  /// Workspace selector: a flat 32px row, not a bordered card. The reference
  /// keeps this level quiet — the tree below it is the content.
  Widget _workspaceRow(String wsName) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kSidebarContentInset),
        child: Container(
          height: kNavRowHeight,
          padding: const EdgeInsets.symmetric(horizontal: kNavPadH),
          child: Row(children: [
            AppIcon('folder-open', size: 14, color: AppColors.fg3),
            SizedBox(width: S.s8),
            Expanded(
              child: Text(wsName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TS.label(AppColors.fg1)),
            ),
          ]),
        ),
      );

  Widget _rootError() => Padding(
        padding: EdgeInsets.fromLTRB(S.s20, S.of(18), S.s20, S.of(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ErrorText(_error!, style: sans(12, color: AppColors.danger, height: 1.4)),
          SizedBox(height: S.of(10)),
          Btn('Retry', small: true, onTap: refresh),
        ]),
      );
}

/// One file-tree row; public so the phone layout can be measured in tests.
class FileTreeRow extends StatelessWidget {
  const FileTreeRow({
    super.key,
    required this.entry,
    required this.depth,
    required this.expanded,
    required this.loading,
    required this.hasError,
    required this.onTap,
    this.onMenu,
  });

  final FsEntry entry;
  final int depth;
  final bool expanded;
  final bool loading;
  final bool hasError;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) {
    if (!kMobile) return _desk();
    return _phone();
  }

  /// SH-04 phone row: 48 tall, 14 indent per level, 20 icon fg2, 13/400 name,
  /// modified files 13/500 with a trailing M, folders a 16 chevron at the end.
  Widget _phone() {
    final modified = entry.gitStatus != null &&
        fsGitStatusMeta(entry.gitStatus) != null;
    return Semantics(
      button: true,
      label: entry.name,
      hint: modified ? 'Modified' : null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: EdgeInsets.only(left: 16 + depth * 14.0, right: 16),
            child: Row(children: [
              hasError
                  ? AppIcon('folder', size: 20, color: AppColors.danger)
                  : FileGlyph(entry.name,
                      isDir: entry.isDir, open: expanded, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13,
                        weight: modified ? W.label : W.body,
                        color: AppColors.fg1)),
              ),
              if (modified) ...[
                const SizedBox(width: 8),
                Text('M', style: sans(11, color: AppColors.fg3)),
              ],
              if (entry.isDir) ...[
                const SizedBox(width: 8),
                loading
                    ? const SizedBox(
                        width: 16, height: 16, child: Spinner(size: 12))
                    : DisclosureChevron(
                        open: expanded, size: 16, color: AppColors.fg3),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

extension on FileTreeRow {
  Widget _desk() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: S.s8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(R.sm),
        child: InkWell(
          onTap: onTap,
          onSecondaryTapUp:
              onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          borderRadius: BorderRadius.circular(R.sm),
          child: Container(
            height: 26,
            padding: EdgeInsets.only(
                left: S.of(6.0) + depth * kTreeIndentStep, right: S.s8),
            child: Row(children: [
              SizedBox(
                width: 12,
                child: entry.isDir
                    ? (loading
                        ? const Center(child: Spinner(size: 10))
                        : DisclosureChevron(
                            open: expanded,
                            size: 11,
                            color: hasError ? AppColors.danger : AppColors.fg3))
                    : null,
              ),
              SizedBox(width: S.of(5)),
              hasError
                  ? AppIcon('folder', size: 14, color: AppColors.danger)
                  : FileGlyph(entry.name,
                      isDir: entry.isDir, open: expanded, size: 14),
              SizedBox(width: S.s8),
              Expanded(
                child: Text(entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(13,
                        color: entry.isDir ? AppColors.fg2 : AppColors.fg3)),
              ),
              if (entry.gitStatus != null) ...[
                const SizedBox(width: 6),
                FsGitStatusLabel(entry.gitStatus),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

Color fileTint(String name) => fileIconFor(name).$2;

// ---------------------------------------------------------------------------
// File search popover.
// ---------------------------------------------------------------------------

/// One matched file.
class _FileHit {
  final String name;
  final String path;
  const _FileHit(this.name, this.path);
}

/// File search: a popover anchored under its button on desktop, a bottom sheet
/// on mobile.
///
/// Anchored rather than centered so the results appear at the control that asked
/// for them, matching every other desktop popover in the shell. Matches come
/// from a bounded walk of the workspace, cached for the lifetime of the popover
/// so typing filters locally instead of re-fetching the tree on every keystroke.
Future<void> showFileSearchDialog(
  BuildContext context, {
  /// The control this popover belongs to. Desktop anchors to it; without one
  /// (or if it has no box) the popover falls back to the window's top-left.
  BuildContext? anchor,
  required DaemonClient client,
  required String root,
  required void Function(String path, String name) onOpen,
}) {
  final view = View.of(context);
  final desktop =
      view.physicalSize.width / view.devicePixelRatio >= kDesktopBreakpoint;
  Widget body() => _FileSearch(client: client, root: root, onOpen: onOpen);
  if (desktop) {
    // Sized to the sidebar it belongs to, not a wide centered card. This is a
    // popover on a sidebar control: 640px of centered card dwarfed the panel,
    // and even a 380px column overhung it. Basing the width on `kSidebarWidth`
    // keeps the popover inside the very column whose button opened it — and it
    // still fits the narrower compact-window drawer, whose minimum is 280.
    final width = kSidebarWidth - 24;
    final screen = MediaQuery.sizeOf(context);
    var left = 16.0;
    var top = 96.0;
    final box = anchor?.findRenderObject() as RenderBox?;
    if (box != null) {
      final origin = box.localToGlobal(Offset.zero);
      // Right-aligned to the button (both actions sit at the header's right
      // end), and clamped so it can never leave the window.
      left = (origin.dx + box.size.width - width).clamp(
          12.0, (screen.width - width - 12).clamp(12.0, double.infinity));
      top = origin.dy + box.size.height + 6;
    }
    // Capped well below the window: at the previous 460px this could fill most
    // of a laptop viewport, which is the opposite of a compact popover. With the
    // 26px result rows this shows roughly ten matches, and the list scrolls past
    // that rather than growing the card.
    final maxHeight = (screen.height - top - 16).clamp(200.0, 340.0);
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'file search',
      // Transparent: this is a popover beside the panel, not a modal over it.
      // A dimmed barrier would black out the tree you are searching.
      barrierColor: Colors.transparent,
      transitionDuration: Motion.quick,
      pageBuilder: (ctx, _, __) => Stack(children: [
        Positioned(
          left: left,
          top: top,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: _fileSearchFrame(body()),
          ),
        ),
      ]),
      transitionBuilder: (ctx, anim, _, child) {
        final c = CurvedAnimation(
            parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse);
        return FadeTransition(
          opacity: c,
          child: ScaleTransition(
            // Grows from its top-right, i.e. out of the button it is anchored to.
            alignment: Alignment.topRight,
            scale: Tween(begin: 0.97, end: 1.0).animate(c),
            child: child,
          ),
        );
      },
    );
  }
  return showModalBottomSheet(
    sheetAnimationStyle: sheetMotion,
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) {
      final mq = MediaQuery.of(context);
      final available = mq.size.height - mq.viewInsets.bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: available * 0.85),
          child: AppSheetSurface(child: body()),
        ),
      );
    },
  );
}

Widget _fileSearchFrame(Widget child) => Material(
      color: AppColors.overlay,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.lg),
          side: BorderSide(color: AppColors.line)),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

class _FileSearch extends StatefulWidget {
  const _FileSearch(
      {required this.client, required this.root, required this.onOpen});
  final DaemonClient client;
  final String root;
  final void Function(String path, String name) onOpen;
  @override
  State<_FileSearch> createState() => _FileSearchState();
}

class _FileSearchState extends State<_FileSearch> {
  final _ctrl = TextEditingController();
  Timer? _debounce;

  /// True while the ONE crawl is running.
  ///
  /// Deliberately not tied to the query. An earlier version guarded the walk
  /// with a run id bumped per query, so every keystroke aborted the crawl
  /// in flight — and because the result is CACHED, the index stayed truncated
  /// for the life of the popover and later searches silently missed files.
  /// Typing now filters what has already arrived; the crawl runs to completion
  /// on its own.
  bool _crawling = false;

  /// Every file discovered by the crawl. Null until it has been started, so
  /// opening the popover does not crawl the whole tree.
  List<_FileHit>? _all;

  List<_FileHit> _hits = const [];

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onQuery);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onQuery() {
    // Filter against what the crawl has ALREADY found, so typing is instant even
    // mid-walk, then debounce the START of the crawl (once).
    _applyFilter();
    if (_all != null || _crawling) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), _startCrawl);
  }

  /// Filter whatever `_all` currently holds against the live query.
  void _applyFilter() {
    final q = _ctrl.text.trim().toLowerCase();
    final all = _all;
    final next = (q.isEmpty || all == null)
        ? const <_FileHit>[]
        : all.where((h) => h.name.toLowerCase().contains(q)).take(80).toList();
    if (mounted) setState(() => _hits = next);
  }

  /// Crawl the workspace ONCE, to completion.
  ///
  /// Bounded so a huge repo (or a slow tunnel) cannot hang the popover.
  Future<void> _startCrawl() async {
    if (_crawling || _all != null) return;
    setState(() => _crawling = true);

    final all = <_FileHit>[];
    var wave = <String>[widget.root];
    var dirs = 0;
    var visited = 0;
    const maxDirs = 200;
    const maxEntries = 6000;
    // Directories fetched at once. High enough that a real repo finishes in a
    // few rounds, low enough not to flood the daemon (or a tunnel).
    const maxConcurrent = 24;

    // Breadth-first, one LEVEL per round, each round fired CONCURRENTLY.
    //
    // This used to await one directory at a time, so a 200-directory workspace
    // cost 200 sequential round trips — the whole reason search felt slow. That
    // is latency-bound rather than CPU-bound, so overlapping the requests is the
    // fix rather than a faster walk.
    while (wave.isNotEmpty && dirs < maxDirs && visited < maxEntries) {
      final batch = wave.take(maxConcurrent).toList();
      wave = wave.skip(batch.length).toList();
      dirs += batch.length;

      final listings = await Future.wait(batch.map((dir) async {
        try {
          return await widget.client.fs(dir.isEmpty ? null : dir);
        } catch (_) {
          // One unreadable directory must not abort the whole walk.
          return null;
        }
      }));
      if (!mounted) return;

      var grew = false;
      for (final listing in listings) {
        if (listing == null) continue;
        visited += listing.entries.length;
        for (final e in listing.entries) {
          if (e.isDir) {
            wave.add(e.path);
          } else {
            all.add(_FileHit(e.name, e.path));
            grew = true;
          }
        }
      }

      // Publish each completed round, so matches appear while it is still
      // walking instead of only at the end.
      if (grew) {
        _all = all;
        _applyFilter();
      }
    }

    if (!mounted) return;
    _all = all;
    setState(() => _crawling = false);
    _applyFilter();
  }

  String _dirLabel(String path) {
    final i = path.lastIndexOf('/');
    if (i <= 0) return '';
    final dir = path.substring(0, i);
    return lastPathSegment(dir, ifEmpty: dir);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final typed = _ctrl.text.trim();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // Compact header. The previous 14/12/10 padding around a 14px field made
      // the search row taller than any row in the panel it opens from.
      Padding(
        padding: EdgeInsets.fromLTRB(S.s12, S.of(9), S.s12, S.s8),
        child: Row(children: [
          AppIcon('search', size: 14, color: AppColors.fg3),
          SizedBox(width: S.s8),
          Expanded(
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              cursorColor: AppColors.accent,
              style: sans(13, color: AppColors.fg1),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: 'Search files',
                hintStyle: sans(13, color: AppColors.fg3),
              ),
            ),
          ),
          if (_crawling) Spinner(size: 12),
        ]),
      ),
      // A sub-pixel seam, not a drawn rule. The language separates by surface
      // step and hairline; a 1px `Divider` made this popover read heavier than
      // the panel it belongs to. Same token the pane strips use.
      Container(height: kPaneHairline, color: kPaneSeamColor),
      Flexible(
        child: typed.isEmpty
            ? Padding(
                padding: EdgeInsets.all(S.s12),
                child: Center(
                    child:
                        Text('Type to search the workspace', style: TS.meta())),
              )
            : (_hits.isEmpty && !_crawling
                ? Padding(
                    padding: EdgeInsets.all(S.s12),
                    child: Center(
                        child: Text('No matching files', style: TS.meta())),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.symmetric(vertical: S.s4),
                    children: [for (final h in _hits) _row(h)],
                  )),
      ),
    ]);
  }

  /// One result, at the sidebar's own row height (26px) so the list matches the
  /// tree it is searching rather than reading as a separate, roomier surface.
  Widget _row(_FileHit h) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.pop(context);
            widget.onOpen(h.path, h.name);
          },
          child: Container(
            height: kNavRowHeight,
            padding: EdgeInsets.symmetric(horizontal: S.s12),
            child: Row(children: [
              AppIcon('file', size: 13, color: AppColors.fg3),
              SizedBox(width: S.s8),
              Expanded(
                  child: Text(h.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg1))),
              Text(_dirLabel(h.path), style: mono(10, color: AppColors.fg3)),
            ]),
          ),
        ),
      );
}
