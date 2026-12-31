import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'shell_nav.dart';
import 'session.dart' show TerminalInfo;

/// The phone's terminals. Desktop has its own screen, `DeskTerminalsPage`.
class TerminalsSidebarPanel extends StatelessWidget {
  const TerminalsSidebarPanel({
    super.key,
    required this.workspacePath,
    required this.terminals,
    required this.focus,
    required this.onNewTerminal,
    required this.onOpenTerminal,
    required this.onCloseTerminal,
    this.showHeader = true,
  });

  final String workspacePath;

  /// Live terminals for the active session, published by `SessionScreen`.
  /// Empty when the session has not opened one yet.
  final List<TerminalInfo> terminals;

  /// Index of the focused terminal, or -1 when the drawer is closed.
  final int focus;

  final VoidCallback onNewTerminal;
  final ValueChanged<int> onOpenTerminal;

  /// Destroy a terminal. This — or the + above — is the ONLY way a shell is
  /// created or destroyed; the pane can only minimize it.
  final ValueChanged<String> onCloseTerminal;

  /// False on the phone, where the shared tool header sits above.
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final displayPath =
        workspacePath.trim().isEmpty ? '~/workspace' : workspacePath;

    final folder = lastPathSegment(displayPath, ifEmpty: displayPath);
    final head = showHeader ? <Widget>[
          ShellSectionHeader(
            label: 'Terminals',
            actions: [
              ShellSectionAction(
                icon: 'plus',
                tooltip: 'New terminal',
                onTap: onNewTerminal,
              ),
            ],
          ),
          // The session's working directory, same flat 32px row the file tree
          // and git panels use for their context line.
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: kSidebarContentInset),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: kNavPadH),
              child: Row(children: [
                AppIcon('folder-open', size: 14, color: AppColors.fg3),
                SizedBox(width: S.s8),
                Expanded(
                  child: Text(displayPath,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(12, color: AppColors.fg3)),
                ),
              ]),
            ),
          ),
    ] : <Widget>[];
    if (terminals.isEmpty) {
      return Container(
        color: AppColors.pageBg,
        padding: EdgeInsets.only(top: S.s8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...head,
          Expanded(
            child: EmptyState(
              icon: 'terminal',
              title: 'No terminals open',
              body:
                  'Shells start in $folder and keep running until you close them here.',
              action: Btn('New terminal',
                  small: true, icon: 'plus', onTap: onNewTerminal),
            ),
          ),
        ]),
      );
    }
    return Container(
      color: AppColors.pageBg,
      child: ListView(
        padding: EdgeInsets.only(top: S.s8, bottom: S.s16),
        children: [
          ...head,
          SizedBox(height: S.s6),
          for (var i = 0; i < terminals.length; i++) _phoneRow(i, folder),
          _newButton(),
        ],
      ),
    );
  }

  /// SH-04 phone row: 15/400 title, 14/400 fg3 sub with the state word, a 6
  /// dot (fg1 live, fg4 stopped), pitch 64.
  Widget _phoneRow(int i, String folder) {
    final t = terminals[i];
    return Semantics(
      button: true,
      selected: i == focus,
      label: t.title,
      hint: '$folder, ${t.alive ? 'running' : 'stopped'}',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onOpenTerminal(i),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(15, color: AppColors.fg1)),
                      Text('$folder - ${t.alive ? 'running' : 'stopped'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(14, color: AppColors.fg3)),
                    ]),
              ),
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                    color: t.alive ? AppColors.fg1 : AppColors.fg3,
                    shape: BoxShape.circle),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _newButton() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Semantics(
          button: true,
          label: 'New terminal',
          excludeSemantics: true,
          child: InkWell(
            onTap: onNewTerminal,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.border),
              ),
              alignment: Alignment.center,
              child: Text('New terminal',
                  style: sans(14, weight: W.label, color: AppColors.fg1)),
            ),
          ),
        ),
      );
}
