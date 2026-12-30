import 'package:flutter/widgets.dart';

/// Where the reader stands and what is beside it.
typedef DeskStage = ({Rect reader, bool listShown, bool toolOpen});

/// What the desktop list and the reader tell each other, so neither imports the
/// other. Item keys are `session:<id>`, `agent:<id>` or `group:<id>`.
class DeskSeam {
  DeskSeam._();
  static final DeskSeam instance = DeskSeam._();

  /// Whether the tab strip is on show. A page's header then hands its
  /// buttons to the strip, so tabs and header share one row.
  final ValueNotifier<bool> stripOn = ValueNotifier(false);

  /// The buttons of the header on show, for the strip to carry.
  final ValueNotifier<({Object owner, List<Widget> leading, List<Widget> actions})?>
      header = ValueNotifier(null);

  /// Where an open side panel sits, in window coordinates. The reader leaves
  /// a gap before it, so the chat and the panel read as two cards.
  final ValueNotifier<Rect?> panel = ValueNotifier(null);

  /// Keys of the list as shown, top to bottom. The list writes it.
  final ValueNotifier<List<String>> order = ValueNotifier(const []);

  /// A rail tool's own list, shown in place of the inbox while [place] is the
  /// open tool ('tasks', 'prs', 'wakes', 'terminal'). The tool's page sets it.
  final ValueNotifier<({String place, WidgetBuilder list})?> toolList =
      ValueNotifier(null);

  /// The tool whose page wants the list hidden (full task, files), if any.
  final ValueNotifier<String?> fullWidth = ValueNotifier(null);

  /// Opens a list item in the current tab. The shell sets it.
  void Function(String key)? open;

  /// Starts a new session, as Cmd N does. The shell sets it.
  VoidCallback? newSession;

  /// Puts away a list that is open over the reader; a docked list stays. A
  /// tool's own list calls it when a row is picked. The shell sets it.
  VoidCallback? closeListOver;

  /// Brings a hidden list back, for a page's Back. The shell sets it.
  VoidCallback? showList;

  /// Opens the Wakes tool. The shell sets it.
  VoidCallback? openWakes;

  /// The wake Wakes should show, as [wakeKey]; it clears it.
  final ValueNotifier<String?> wakePick = ValueNotifier(null);

  /// The wake a session waits on, for Wakes to show; it clears it.
  final ValueNotifier<({String session, int at})?> wake = ValueNotifier(null);

  /// The right side panel. The shell sets the callback and keeps the flag.
  VoidCallback? toggleSidePanel;
  final ValueNotifier<bool> sidePanelOpen = ValueNotifier(false);

  /// Hides or shows the list beside the reader. The shell sets it.
  VoidCallback? toggleList;

  /// The list is narrowed to a face that has no sessions. The list writes it.
  final ValueNotifier<bool> scopeEmpty = ValueNotifier(false);

  /// Null while no desktop window is up. The frame writes it.
  final ValueNotifier<DeskStage?> stage = ValueNotifier(null);

  /// The inbox list is on screen, so its Needs you cards are too.
  bool get inboxShown =>
      stage.value != null && stage.value!.listShown && !stage.value!.toolOpen;

  /// Reply asks a reader to focus its composer. A composer takes the request
  /// whose key is its own with [takeComposerFocus], on build and on change.
  final ValueNotifier<String?> composerFocus = ValueNotifier(null);

  void requestComposerFocus(String key) {
    composerFocus.value = null;
    composerFocus.value = key;
  }

  bool takeComposerFocus(String key) {
    if (composerFocus.value != key) return false;
    composerFocus.value = null;
    return true;
  }

  String? _approvalKey;
  DateTime _approvalAt = DateTime(0);

  /// Review asks the opened chat to put the keyboard on its approval card.
  final ValueNotifier<int> approvalFocus = ValueNotifier(0);

  void requestApprovalFocus(String key) {
    _approvalKey = key;
    _approvalAt = DateTime.now();
    approvalFocus.value++;
  }

  /// An old request is dropped, so it cannot pull focus from later typing.
  bool takeApprovalFocus(String key) {
    if (_approvalKey != key) return false;
    _approvalKey = null;
    return DateTime.now().difference(_approvalAt) < const Duration(seconds: 10);
  }

  /// The item [delta] steps from [key] in the visible list, if any.
  String? neighbour(String key, int delta) {
    final keys = order.value;
    final i = keys.indexOf(key);
    final j = i + delta;
    return i < 0 || j < 0 || j >= keys.length ? null : keys[j];
  }
}

/// A message the list already gives. The page repeats it only while the list is
/// hidden, as in a narrow window.
class DeskUnlisted extends StatelessWidget {
  const DeskUnlisted({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: DeskSeam.instance.stage,
        builder: (_, stage, __) =>
            stage?.listShown ?? false ? const SizedBox.shrink() : child,
      );
}
