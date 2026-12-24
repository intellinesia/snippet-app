import 'package:flutter/widgets.dart';

import '../crew_status.dart';
import '../models.dart';
import '../needs_you.dart' show sessionStoppedStatus;
import 'desk_faces.dart';
import 'desk_frame.dart';
import 'desk_rail.dart';
import 'desk_tip.dart' show deskShortcut;

/// What the shell gives the rail and list.
class DeskNavHost {
  const DeskNavHost({
    required this.shape,
    required this.place,
    required this.onSearch,
    required this.onNew,
    required this.onTasks,
    required this.onPullRequests,
    required this.onArtifacts,
    required this.onWakes,
    required this.onTerminal,
    required this.onSettings,
    this.onShowList,
    required this.onInbox,
    required this.onPicked,
    required this.inNewTab,
    required this.inThisTab,
    required this.tabChoice,
    this.list,
  });

  final DeskShape shape;

  /// The page the active tab shows: 'tasks', 'prs', 'artifacts', 'wakes',
  /// 'terminal', 'settings' or ''.
  final String place;

  /// The list of a page the shell itself puts over the tabs.
  final WidgetBuilder? list;
  final VoidCallback onSearch;
  final void Function(BuildContext anchor) onNew;
  final VoidCallback onTasks;
  final VoidCallback onPullRequests;
  final VoidCallback onArtifacts;
  final VoidCallback onWakes;
  final void Function(BuildContext anchor) onTerminal;
  final VoidCallback onSettings;

  /// Null while the open page fills the window.
  final VoidCallback? onShowList;

  /// Brings up the inbox list, whatever page is open.
  final VoidCallback onInbox;

  /// A row was opened: a list over the reader closes.
  final VoidCallback onPicked;

  /// Runs an open so that it lands in a tab of its own.
  final void Function(VoidCallback open) inNewTab;

  /// Runs an open so that it reuses the active tab.
  final void Function(VoidCallback open) inThisTab;

  /// The one of those two the click asked for, kept for an open that waits.
  final void Function(VoidCallback open) Function() tabChoice;

  /// A tool leaves the list, so one open over the reader closes first.
  void _leave(VoidCallback open) {
    onPicked();
    open();
  }

  List<DeskRailTool> get tools => [
        for (final (id, icon, label, open) in [
          ('tasks', 'tasks', 'Tasks', onTasks),
          ('prs', 'pull-request', 'Pull requests', onPullRequests),
          ('artifacts', 'artifacts', 'Artifacts', onArtifacts),
          ('wakes', 'wakes', 'Wakes', onWakes),
        ])
          DeskRailTool(id, icon, label, (_) => _leave(open),
              selected: place == id),
        DeskRailTool('terminal', 'terminal', 'Terminal', (anchor) {
          onPicked();
          onTerminal(anchor);
        }, selected: place == 'terminal'),
        DeskRailTool(
            'settings', 'filter', 'Settings', (_) => _leave(onSettings),
            shortcut: deskShortcut(','), selected: place == 'settings'),
      ];
}

/// Pinned first, newest pin on top, then by name.
int deskFaceOrder(int? pinA, String nameA, int? pinB, String nameB) {
  if (pinA != pinB) {
    if (pinA == null) return 1;
    if (pinB == null) return -1;
    return pinB.compareTo(pinA);
  }
  return nameA.toLowerCase().compareTo(nameB.toLowerCase());
}

DeskBadge deskCrewBadge(CrewEntry? crew) => switch (crew?.state) {
      // Stopped, with nothing asked.
      CrewState.needsYou
          when crew!.lead != null &&
              crew.lead!.attention == null &&
              sessionStoppedStatus(crew.lead!.status) =>
        DeskBadge.error,
      CrewState.needsYou => DeskBadge.needsYou,
      CrewState.working => DeskBadge.working,
      _ => DeskBadge.none,
    };

/// A group asks for you only through an ask raised in its own thread.
DeskBadge deskGroupBadge(GroupSummary g, Iterable<CoordinationAgent> agents) {
  final asks = agents.any((a) =>
      a.needsYouItems?.any((i) => i.threadId == g.id && !i.chatOnly) ?? false);
  if (asks) return DeskBadge.needsYou;
  return g.replying.isEmpty ? DeskBadge.none : DeskBadge.working;
}
