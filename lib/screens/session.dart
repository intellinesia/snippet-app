import '../plain_error.dart';
import '../chat/desk_reply_box.dart';
import '../app_popover.dart' show DeskGlass;
import '../session_quick_send.dart' show refusalWords;
import '../snippet_icons.dart';
import '../toast_avoid.dart';
import '../quiet.dart'
    show QuietRow, QuietNeedsYou, quietAmber, QuietRecoveredLine;
import '../composer/composer_attachments.dart'
    show ComposerAttachmentController, PickedAttachment, showAttachMenu, guardedPick;
import '../composer/message_item_strip.dart' show MessageItemInput;
import '../chat/item_reader.dart' show MessageItemList, MessageItems, WithItems, messageItemTitle;
import '../chat/message_info.dart' show showSessionMessageItems;
import '../chat/message_items.dart';
import 'artifacts_screen.dart' show openArtifactsList;
import '../chat/chat_style.dart'
    show ChatDayDivider, PhoneBubbleWidth, chatDayLabel, quoteWords, ChatDayLine;
import '../chat/unread_divider.dart' show JumpToLatest;
import '../chat/state_card.dart';
import '../chat/event_line.dart' show EventLine;
import '../chat/system_notice.dart';
import '../desk_tokens.dart' show Desk;
import '../diagnostics.dart';
import 'package:snippet/ambient/controller.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import '../chat/lane_lines.dart' show LaneNotesFold;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../chat/open_cards.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../chat/model/classify_session.dart';
import '../chat/model/envelopes.dart' show EnvelopeKind;
import '../chat/model/work_groups.dart';
import '../chat/activity_dock.dart';
import '../chat/run_glass.dart'
    show PhoneRunTag, PhoneMarkedReply, phoneRunTagWidth;
import '../chat/send_flight.dart';
import '../chat/shared_artifact_line.dart';
import '../chat/activity_sheet.dart';
import '../chat/anchored_scroll.dart';
import '../chat/message_body.dart'
    show ChatMessageWithAttachments, chatMessageHasTextContent;
import '../clock.dart' show wallClock;
import '../chat/message_enter.dart';

import '../chat/chat_card.dart';
import '../chat/stage_bar.dart';
import 'mobile_home/lead_phone.dart';
import '../chat/draft_sink.dart';
import 'shell_nav.dart' show sessionBusy;
import '../chat/stage_header.dart';
import '../chat/signal_row.dart';
import 'session_list_row.dart' show sessionStepLabel;
import '../approval_code.dart';
import '../notification_text.dart';
import '../api.dart';
import '../connection_strip.dart';
import '../composer/cold_strip.dart';
import '../composer/desk_plus_menu.dart';
import '../composer/desktop_composer.dart' show DeskModelChip;
import 'inference_profile_editor.dart';
import '../approval_answers.dart';
import '../desk/work_mark.dart' show WorkMark, WorkState, kWorkMark;
import '../desk/approval_card.dart';
import '../desk/escape_closes.dart';
import '../desk/desk_list.dart' show DeskRetry;
import '../desk/desk_note.dart';
import '../desk/desk_seam.dart';
import '../desk/reader/reader_focus.dart';
import '../desk/reader/reader_header.dart';
import '../desk/reader/reader_bubble.dart';
import '../desk/reader/reader_search.dart';
import '../desk/reader/session_report.dart';
import '../chat/chat_faces.dart';
import '../desk/reader/artifact_stack.dart';
import '../desk/reader/picture_stack.dart' show PictureStack, StackItem;
import '../desk/reader/work_log.dart'
    show
        WorkLogScope,
        WorkFold,
        kCompactTools,
        kTightChat,
        GridNote,
        kGridText,
        kGridIconLeft,
        kGridIconGap,
        kGridIcon,
        AgentEdge,
        GridPad,
        kTranscriptSide,
        kTranscriptTop,
        kTranscriptEnd,
        TranscriptGrid,
        kInlineIconGap,
        RowKind,
        rowGap,
        phoneEdge,
        kGapSmall,
        kGapMedium,
        kGapLarge,
        kStepsRight,
        RunTag,
        RunMotion,
        StepsUnfold,
        HoldPlace,
        StepBubbles,
        kGlassSteps,
        WorkLog;
import '../desk/reader/reader_markdown.dart' show readerBody, readerStrong;
import '../desk/terminal/session_shell_link.dart' show shellInventory;
import '../canvas/artifact_link_card.dart' show linkCardFor;
import '../canvas/canvas_link.dart' show CanvasCardSegment;
import '../canvas/canvas_nav.dart';
import '../desktop_pick.dart';
import '../direct_notifications.dart'
    show directUnread, leadUnread, syncDirectMessages;
import '../chat/unsend.dart' show isUnsentEvent;
import '../keyboard_moves.dart' show movingByKeyboard;
import '../drafts.dart';
import '../macos_notch.dart';
import '../models.dart';
import '../mochi.dart';
import '../platform.dart';
import 'limit_card.dart';
import 'routing_screen.dart' show limitLabel;
import '../motion.dart';
import '../motion_routes.dart';
import '../mobile_kit.dart';
import '../theme.dart';
import '../tool_activity.dart';
import '../tool_sheet.dart';
import '../tool_views.dart';
import '../transcript.dart';
import '../term.dart';
import '../panel.dart';
import '../desk/panels/panel_parts.dart' show PanelTitleBar;
import '../settings_form.dart';
import 'session_actions_page.dart';
import '../share_inbound.dart';
import '../session_seen.dart';
import '../message_reactions.dart'
    show MessageLiftSlot, MessageBubbleInteractive, MessageSelectionArea;
import '../widgets.dart';
import '../wire_frames.dart';
import '../session_disk_cache.dart';
import '../open_threads/open_thread.dart' show RequestKeys;
import '../turn_changes_card.dart';
import 'turn_changes_page.dart';
import 'artifact_viewer.dart';
import 'tasks/task_common.dart' show openTaskDetail;
import 'session_rail.dart';
import 'pull_requests.dart';
import 'workspace_popovers.dart';
import '../github_models.dart';
import 'presented_file_card.dart';
import '../composer/chat_composer.dart';
import '../composer/composer_card.dart';
import '../composer/pin_card.dart';
import '../composer/composer_wait_line.dart';
import '../composer/composer_tray.dart';
import '../composer/voice_note.dart';
import '../composer/slash_menu.dart';
import '../media_views.dart';
import '../desk/desk_rail.dart' show deskFocusRing;
import '../desk/reader/agent_notes.dart'
    show AgentNote, NoteTag, NoteBubbles, faceFlyer, kNotesRight;
import 'agent_messaging.dart';
import 'package:xterm/xterm.dart';
import 'files.dart';
import 'processes.dart';
import 'session_activity.dart';
import 'git.dart';
import '../swr.dart' show DeviceEventHub;
import 'agent_wake_panel.dart';
import 'wakes_screen.dart';
import 'lanes.dart';
import 'memory_screen.dart';
import 'desk_memory.dart';
import 'file_changes.dart';
import 'action_list.dart';
import '../glass.dart' show GlassTopFrame, ScrolledTopFadeMask;
import 'mobile_chrome.dart';
import 'mobile_voice_page.dart' show startMobileVoice;
import 'session_panels.dart';
import 'session_coordination_cards.dart';
import 'session_handoff.dart';
import 'spec_bar.dart';
import 'lead/widgets/autonomy_panel.dart';
import '../tap_detector.dart';
import 'lead/lead_state.dart'
    show
        isDedicatedLeadSession,
        queuedEnvelopeLabel,
        userQuestionLead,
        MissionEnvelope,
        AutonomousRound,
        WorkerQuestion,
        BoardMessage,
        DirectMessage,
        GroupMessage,
        WatchEnvelope,
        AssignmentEnvelope;
import '../app_activity.dart';

part 'session_socket.dart';
part 'session_appbar.dart';
part 'session_recorder.dart';
part 'session_composer.dart';
part 'session_transcript.dart';
part 'session_term.dart';
part 'session_approval.dart';

/// Height of the phone composer zone's top fade, which veils rows behind it.
const double _composerFade = 24;

class SessionScreen extends StatefulWidget {
  final DaemonClient client;
  final String sessionId;
  final String title;
  final String? profile;

  /// True when shown as the main pane of the desktop shell (hides its own
  /// back/home chrome — navigation lives in the sidebar).
  final bool embedded;

  /// When embedded in a narrow desktop shell, opens the collapsed sidebar drawer.
  final VoidCallback? onMenu;
  final Widget Function(VoidCallback openActions)? mobileTopBar;

  /// When set, opening a file from the Files browser opens it as a shell tab
  /// instead of pushing an editor route.
  final void Function(String path, String name)? onOpenFileTab;

  /// Opens a changed file's diff as a shell tab (git chip popover).
  final void Function(GitFile file)? onOpenDiffTab;

  /// Opens the full workspace pane (git chip popover footer).
  final VoidCallback? onOpenWorkspace;

  /// Shows a tool batch in the desktop shell's side pane.
  final void Function(ValueListenable<ToolBatch> batch)? onOpenToolBatch;

  /// Open a forked conversation (new tab / replace). Shell provides this so
  /// fork can jump straight into the branch.
  final void Function(String id, String title, String? profile)? onOpenSession;

  /// Publishes live usage data to the macOS shell status rail.
  final void Function(HarnessState? state, bool running)? onMacStatus;

  /// Gives the macOS shell access to session actions after this state mounts,
  /// allowing the shell chrome to replace the duplicate in-session title bar.
  final void Function(VoidCallback stop,
          void Function(String action, [String? extra]) performAction)?
      onMacControls;

  final ValueChanged<bool>? onGithubReady;

  final ValueChanged<GithubStatus>? onShowPullRequests;

  /// Publishes this session's terminals to the shell as a render host. Called
  /// only when the terminal set or focus changes, never on output.
  ///
  /// The shell owns WHERE a terminal renders; the session owns its lifecycle
  /// (it is the only side holding the pty). See [TerminalHost].
  final void Function(TerminalHost host, bool open)? onTerminalHost;

  /// Desktop: opens a shell right-pane readout ('changes', 'lanes',
  /// 'checkpoints') for the session rail.
  final void Function(String panel)? onOpenRightPanel;

  /// Desktop: toggle the shell's right panel from the floating header.
  final VoidCallback? onTogglePanel;

  /// Desktop header bar, laid over the chat column only so the docked
  /// session panel runs the full height beside it.
  final Widget? chatHeader;

  /// Desktop Lead: the header title opens the docked agent info.
  final VoidCallback? onDeskInfo;

  /// Desktop: the shell's actions menu, shown in the header instead of the sheet.
  final Widget Function()? deskActions;

  /// Desktop PageView keeps every tab mounted. Only the visible session should
  /// accept file drops — otherwise every keep-alive DropTarget ingests the same
  /// file and the composer chips leak across tabs.
  final bool acceptDrops;

  /// Whether the transcript is on screen and should keep its socket open.
  /// Defaults to [acceptDrops]; a split pane without focus is visible but
  /// must not take drops.
  final bool? live;

  /// Android share / "Ask Snippet" payload to attach + send once the session
  /// is connected. Consumed by the first visible session that matches.
  final SharedInbound? inboundShare;

  /// Called once the share has been consumed so the host can drop it —
  /// otherwise remounting this session (mobile tab switch) re-sends it.
  final VoidCallback? onShareConsumed;

  /// Title changed (agent rename or user rename) — shell uses this to keep
  /// tabs, the session list, and the status bar in sync.
  final void Function(String title)? onTitle;

  /// Called after the session is deleted from its Actions.
  final VoidCallback? onDeleted;

  /// True only while this mobile session is the visible phone surface. The shell
  /// keeps its session mounted behind Chats for the return animation, but an
  /// inactive session must never intercept Android back from the Chats home.
  final bool mobileActive;

  /// A transcript to watch, not to talk to: a delegated lane's run. No
  /// composer, approvals or actions; [banner] sits under the header.
  final bool readOnly;

  /// Desktop: leaves a session that could not be loaded.
  final VoidCallback? onBack;
  final Widget? banner;

  const SessionScreen(
      {super.key,
      required this.client,
      required this.sessionId,
      required this.title,
      this.profile,
      this.embedded = false,
      this.onMenu,
      this.mobileTopBar,
      this.onOpenFileTab,
      this.onOpenDiffTab,
      this.onOpenWorkspace,
      this.onOpenToolBatch,
      this.onOpenSession,
      this.onMacStatus,
      this.onMacControls,
      this.onGithubReady,
      this.onShowPullRequests,
      this.onTerminalHost,
      this.onOpenRightPanel,
      this.onTogglePanel,
      this.chatHeader,
      this.onDeskInfo,
      this.deskActions,
      this.acceptDrops = true,
      this.live,
      this.inboundShare,
      this.onShareConsumed,
      this.mobileActive = true,
      this.readOnly = false,
      this.banner,
      this.onTitle,
      this.onBack,
      this.onDeleted});
  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionActionPanel extends StatelessWidget {
  final String title;
  final Widget child;
  final VoidCallback onClose;
  const _SessionActionPanel(
      {required this.title, required this.child, required this.onClose});

  @override
  Widget build(BuildContext context) {
    // At a desktop tab root the tab closes it; the head is the tab page head.
    if (!kMobile && ShellPanelRoot.isRoot(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DeskTabHeader(title: title),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
            child: child,
          ),
        ),
      ]);
    }
    return Scaffold(
      backgroundColor: AppColors.surface1,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(S.s16, S.s12, S.s12, S.s12),
            child: Row(children: [
              Expanded(child: Text(title, style: TS.sectionTitle())),
              IconBtn('x',
                  size: 34, iconSize: 18, tooltip: 'Close', onTap: onClose),
            ]),
          ),
          Divider(height: 1, color: AppColors.border),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(S.s16),
              child: child,
            ),
          ),
        ]),
      ),
    );
  }
}

int _userEchoCount(List<Map<String, dynamic>> events) => events
    .where((e) => e['kind'] == 'user_input' || e['kind'] == 'steer')
    .length;

String _normEchoText(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

Set<String> _itemIds(Object? meta) =>
    {for (final item in storedMessageItems(meta)) item.id};

/// What a message and its echo have in common. The service names each stored
/// file itself, so markers are left out.
String _echoKey(String text, Object? meta) => [
      _normEchoText([
        ...splitPastedBlocks(text).$1,
        hideAttachmentMarkers(text),
      ].join(' ')),
      ..._itemIds(meta),
    ].join('\n');

/// A message on its way to the service. Sent again after a reconnect it is the
/// same words, items and nonce, so one that did arrive is dropped.
class _Outgoing {
  _Outgoing(this.shown,
      {required this.nonce,
      this.items = const {},
      this.draft,
      this.steers = false});

  /// As it reads until the service answers.
  final QueuedInput shown;

  /// The request field its items travel in.
  final Map<String, dynamic> items;

  /// What was in the message box; null when it was queued elsewhere.
  final Draft? draft;
  final String nonce;

  /// Pulls the queued message [shown] into the turn instead of sending it.
  final bool steers;

  /// The user turns on show when it was sent: more than these hold its echo.
  int echoes = 0;

  Map<String, dynamic> get frame => steers
      ? {'kind': 'steer_queued', 'value': shown.id, 'nonce': nonce}
      : {
          'kind': 'user_message',
          'value': shown.text,
          'nonce': nonce,
          ...items,
        };

  Map<String, dynamic> get queueFrame =>
      {'kind': 'queue', 'value': shown, 'nonce': nonce, ...items};
}

String? _inboxAgentId(String sessionId) => agentIdFromInboxSessionId(sessionId);

class _SessionScreenState extends State<SessionScreen>
    with WidgetsBindingObserver, ReaderComposerFocus {
  @override
  String get deskKey => 'session:${widget.sessionId}';
  @override
  FocusNode get deskFocus => _inputFocus;

  /// Shows the transcript even when there is a report. Set by Open session, a
  /// sent message and a live run, so a turn ending never swaps the page away.
  bool _transcriptOpen = false;

  /// Jump-to-latest control over the transcript.
  Widget _newMessagesPill() {
    void jump() {
      _stickToBottom = true;
      setState(() {});
      _scheduleBottom(settle: true, smooth: true);
    }

    if (kMobile) {
      return Semantics(
        button: true,
        label: 'New messages',
        excludeSemantics: true,
        child: Material(
          color: AppColors.surface3,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: jump,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: kAndroidLook ? 48 : 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('New messages',
                      style: sans(12, weight: W.label, color: AppColors.fg1)),
                  const SizedBox(width: 6),
                  AppIcon('chevron-down', size: 16, color: AppColors.fg2),
                ]),
              ),
            ),
          ),
        ),
      );
    }
    return Center(
        child: JumpToLatest(visible: true, count: _newBelow, onTap: jump));
  }

  /// The agent's messages past the last row seen at the end.
  int get _newBelow {
    final items = _view.items;
    final seen = items.lastIndexWhere((i) => i.key == _seenKey);
    if (seen < 0) return 0;
    return items
        .skip(seen + 1)
        .where((i) => i is AgentReplyItem && !i.quiet)
        .length;
  }

  Map<String, String> _profileProviders = const {};
  bool _railProvidersAsked = false;

  final Set<Key> _shownRows = {};
  // Phone composer tray behind the "+" (session actions, hand off, fork).
  final _tray = ComposerTrayController();
  bool _rowsSeeded = false;
  // Normalized user texts recently retired from _pending so the echoed row
  // replaces the pending bubble without playing MessageEnter a second time.
  final List<String> _skipNextUserEnter = [];

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  final List<String> _outbox = [];
  Timer? _bannerTimer;
  static const _reconnecting = 'Reconnecting…';
  static const _unreachable = "Can't reach Snippet";
  SharedInbound? _consumedShare;
  HarnessState? _state;
  // The list row for this session: plan and the agent standing on the header.
  SessionInfo? _me;

  /// Who this session belongs to for identity and avatar chrome. Desk sessions
  /// encode their owner in `inbox-<agent>`, so they keep the right identity
  /// even when the session-list row has not loaded or lacks owner metadata.
  String? get _sessionAgentId =>
      _me?.displayAgentId ?? agentIdFromInboxSessionId(widget.sessionId);
  String? _meAgentName;
  static final Map<String, String> _knownAgentNames = {};
  String? _meAgentFetched;
  int? _mcInFlight;
  GithubStatus? _github;
  int _githubGen = 0;
  bool _githubKnown = false;

  void _loadGithubStatus() {
    final gen = ++_githubGen;
    _github = null;
    _githubKnown = false;
    widget.onGithubReady?.call(false);
    if (_isLead) return;
    widget.client.githubStatus(widget.sessionId).then((status) {
      if (!mounted || gen != _githubGen || status == null) return;
      setState(() {
        _githubKnown = true;
        _github = status.available ? status : null;
      });
      widget.onGithubReady?.call(_github != null);
    });
  }

  String _liveText = '';
  String _liveThinking = '';
  bool _liveTextVisible = false;
  final ValueNotifier<_LiveFrame> _liveFrame =
      ValueNotifier(const _LiveFrame());
  String? _connError;

  /// Desktop: nothing to show arrived in time.
  bool _loadFailed = false;
  Timer? _loadWait;
  bool _termOpen = false;
  bool _draggingFiles = false;
  final List<_LiveTerm> _terms = [];
  int _termFocus = 0;
  int _termSeq = 0;

  double _termHeight = 260;
  bool _termMax = false;
  int _modelLoadGeneration = 0;
  String? _modelLabel;
  String? _modelProvider;
  String? _currentProfile;

  /// The session's pinned profile, or null when it follows its owner agent's
  /// profile (or the global default). [_modelFollowing] names that agent.
  String? _modelPin;
  String? _modelFollowing;
  bool _switchingModel = false;

  /// When set, the composer sends a DIRECT MESSAGE to this agent instead of a
  /// turn in the current session. Null means ordinary chat input.
  String? _recipientAgentId;
  String? _recipientAgentName;

  /// Agent ids pinned to THIS session from the directory, so the composer shows
  /// who can be reached here without re-reading the whole directory.
  final Set<String> _sessionAgentIds = {};
  List<CoordinationAgent>? _mentionAgents;
  String? _mentionQuery;
  int _mentionIndex = 0;
  bool _mentionLoading = false;

  final _input = MessageItemInput();
  final _inputFocus = FocusNode();
  final _scroll = AnchoredScrollController();
  final _runMotion = <String, RunMotion>{};

  /// Owns the mobile end-drawer so the actions panel can close it directly.
  /// `Navigator.pop` does NOT close a drawer, so the closer must be this key.
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _composerCardKey = GlobalKey();
  // The phone's ask above the composer, which the glass leaves in view.
  final _modelChipKey = GlobalKey();

  @visibleForTesting
  void debugSeedComposer({String? model, String? provider, String? file}) {
    setState(() {
      _modelLabel = model ?? _modelLabel;
      _modelProvider = provider ?? _modelProvider;
      if (file != null) {
        _attachments.debugSeed(file);
      }
    });
  }

  @visibleForTesting
  Future<void> debugIngestFiles(List<File> files,
      {bool voiceNote = false}) async {
    if (voiceNote) {
      for (final f in files) {
        await _attachVoiceTake(await f.readAsBytes(), f.uri.pathSegments.last);
      }
      return;
    }
    await _ingest([
      for (final f in files)
        (
          name: f.uri.pathSegments.last,
          localPath: f.path,
          readBytes: f.readAsBytes,
        )
    ]);
  }

  @visibleForTesting
  void debugSeedVoiceTake(Uint8List bytes) => _voice.debugSeedTake(bytes);

  @visibleForTesting
  int get debugFileAttachmentCount => _attachments.fileCount;

  late final VoiceNoteController _voice = VoiceNoteController(
    client: widget.client,
    onToast: (msg, {bool danger = false}) => _toast(msg),
    onConfirmTake: _attachVoiceTake,
  );
  bool _sendingAudio = false;
  bool _sendingMessage = false;
  // Last moment the model was seen working; a send soon after needs no cold check.
  DateTime? _warmSeenAt;
  // Queue frames already sent but not yet in `state.queuedInputs` (the daemon
  // parks them until the in-flight step ends). Shown immediately so the
  // composer doesn't sit empty for a whole tool call.
  final List<QueuedInput> _optimisticQueued = [];

  /// Messages this screen queued, by queue id, until they leave the queue.
  final Map<String, _Outgoing> _queuedSends = {};

  /// Fetching what goes with a queued message, to edit it.
  bool _openingQueued = false;
  final _handoffKeys = RequestKeys();

  /// Held messages pulled into the turn: queue id to the nonce that did it.
  final Map<String, String> _steering = {};
  // Queue IDs hidden after a local cancel/steer until the daemon confirms them.
  final Set<String> _queueHidden = {};
  // Messages sent to the daemon but not yet echoed back as events — shown
  // optimistically (faint) so they don't vanish during the round-trip.
  final List<_Outgoing> _pending = [];
  // Monotonic counter for unique nonce IDs.
  int _nonceCounter = 0;
  String _nextNonce() =>
      '${++_nonceCounter}-${DateTime.now().microsecondsSinceEpoch}';

  // How many user turns (typed or steered) the daemon has echoed into the event

  final GlobalKey _inputFieldKey = GlobalKey();

  /// The faint bubble for a message not yet echoed. Its text flies in from the
  /// input at the moment of sending; the echoed bubble then replaces it.
  Widget _pendingBubble(QueuedInput sent) => kMobile
      ? SendFlightTarget(
          child: _phoneMine(sent.text,
              attachments: sent.attachments,
              meta: sent.meta,
              messageId: sent.messageId,
              selectable: false))
      : _deskMessage(
          text: sent.text,
          mine: true,
          sending: true,
          attachments: sent.attachments,
          meta: sent.meta,
          messageId: sent.messageId);

  final Map<String, GlobalKey> _postKeys = {};

  /// Find in the Lead chat.
  late final ReaderSearch _search = ReaderSearch(
    rows: () => [
      for (final item in _view.items)
        if (item is UserTurnItem)
          (item.key, searchText(item.text))
        else if (item is AgentReplyItem && !item.quiet)
          (item.key, searchText(item.text)),
    ],
    onShow: _showPost,
  )..addListener(() {
      if (mounted) setState(() => _transcriptDirty = true);
    });

  void _trackPending(_Outgoing sent) {
    SendFlight.arm(_inputFieldKey);
    // Sending into a brand-new empty chat should still animate the first row.
    _rowsSeeded = true;
    _transcriptOpen = true;
    _pending.add(sent..echoes = _userEchoCount(_state?.events ?? const []));
  }

  /// Drop optimistic bubbles that the authoritative event log already contains.
  /// Runs on every snapshot/delta — count-based retirement alone misses cases
  /// where the echo is present but the local prev→next count edge is zero
  /// (e.g. late snapshot after a missed delta, or reconnect race).
  void _retireDeliveredQueued(List<Map<String, dynamic>> events) {
    if (_optimisticQueued.isEmpty) return;
    final echoes = events
        .where((e) => e['kind'] == 'user_input' || e['kind'] == 'steer')
        .toList();
    _optimisticQueued.removeWhere((item) {
      final base = _queuedSends[item.id]?.echoes ?? 0;
      final want = _normEchoText(item.text);
      final ids = _itemIds(item.meta);
      return echoes.skip(base > echoes.length ? 0 : base).any((e) {
        final t = e['text'];
        if (t is! String) return false;
        return want.isEmpty
            ? ids.isNotEmpty && _itemIds(e['meta']).containsAll(ids)
            : _normEchoText(t).contains(want);
      });
    });
  }

  void _retirePendingAlreadyEchoed(List<Map<String, dynamic>> events) {
    if (_pending.isEmpty) return;
    final echoed = {
      for (final e in events)
        if (e['kind'] == 'user_input' || e['kind'] == 'steer')
          _echoKey('${e['text'] ?? ''}', e['meta']),
    };
    _pending.removeWhere((sent) {
      final key = _echoKey(sent.shown.text, sent.shown.meta);
      if (!echoed.contains(key)) return false;
      _skipNextUserEnter.add(key);
      return true;
    });
  }

  /// Retire FIFO items whose baseline echo count has been surpassed.
  void _retirePendingByBaseline(int nextEchoes) {
    while (_pending.isNotEmpty && nextEchoes > _pending.first.echoes) {
      final sent = _pending.removeAt(0).shown;
      _skipNextUserEnter.add(_echoKey(sent.text, sent.meta));
    }
  }

  // Big-paste interception: a paste arrives as ONE controller change, so an
  // insertion this large can't be typing. It leaves the field and becomes a
  // pasted-text card, sent inline; only a paste too big for the agent's context
  // is uploaded as a file instead.
  static const _pasteCardChars = 600;
  static const _pasteCardLines = 8;
  static const _pasteFileChars = 30000;
  String _lastInput = '';
  bool _restoringInput = false;
  int _pasteN = 0;

  /// This session's unsent text survives switching away and back.
  String get _draftKey =>
      Drafts.keyFor(widget.client.baseUrl, widget.sessionId);
  bool _switchingSession = false;

  /// What this composer would lose on leaving: its text, ready uploads and
  /// path-backed failed uploads (uploads still in flight follow on their own).
  Draft _currentDraft() => Draft(
        text: _input.text,
        attachments: _attachments.readyDrafts(),
      );

  void _saveDraft() {
    if (_closed || _switchingSession) return;
    Drafts.instance.save(_draftKey, _currentDraft());
  }

  /// Attachments change in many places; after each rebuild, save when the set
  /// that belongs in the draft differs from what was last saved.
  String _savedAttachmentIds = '';
  void _syncDraftAttachments() {
    final ids = _attachments.readyDrafts().map((d) => d.id).join('|');
    if (ids == _savedAttachmentIds) return;
    _savedAttachmentIds = ids;
    WidgetsBinding.instance.addPostFrameCallback((_) => _saveDraft());
  }

  void _restoreDraft() {
    final draft = Drafts.instance.of(_draftKey);
    if (draft == null) return;
    if (_input.text.isEmpty && draft.text.isNotEmpty) {
      // Guarded like a paste restore, so a long draft is not re-read as a paste.
      _restoringInput = true;
      _input.value = TextEditingValue(
          text: draft.text,
          selection: TextSelection.collapsed(offset: draft.text.length));
      _restoringInput = false;
      _lastInput = draft.text;
    }
    if (_attachments.isEmpty) _attachments.restore(draft.attachments);
    _savedAttachmentIds =
        _attachments.readyDrafts().map((d) => d.id).join('|');
  }

  void _interceptBigPaste() {
    if (_closed || _restoringInput) return;
    final prev = _lastInput;
    final now = _input.text;
    if (now.length - prev.length < _pasteCardChars) {
      // Also catch shorter-but-many-line pastes cheaply.
      if (now.length <= prev.length || !now.contains('\n')) {
        _lastInput = now;
        return;
      }
    }
    // Single-change diff: common prefix + suffix bound the inserted span.
    var p = 0;
    while (p < prev.length && p < now.length && prev[p] == now[p]) {
      p++;
    }
    var s = 0;
    while (s < prev.length - p &&
        s < now.length - p &&
        prev[prev.length - 1 - s] == now[now.length - 1 - s]) {
      s++;
    }
    final inserted = now.substring(p, now.length - s);
    final lines = '\n'.allMatches(inserted).length + 1;
    if (inserted.length < _pasteCardChars && lines < _pasteCardLines) {
      _lastInput = now;
      return;
    }
    // Restore the field to what it was without the pasted wall, cursor at the seam.
    _restoringInput = true;
    _input.value = TextEditingValue(
      text: prev,
      selection: TextSelection.collapsed(offset: p.clamp(0, prev.length)),
    );
    _restoringInput = false;
    _lastInput = prev;
    if (inserted.length <= _pasteFileChars) {
      _attachments.addPasted(inserted, 'Pasted text');
      return;
    }
    final name = 'paste-${++_pasteN}.txt';
    _ingest([
      (
        name: name,
        localPath: null,
        readBytes: () async => Uint8List.fromList(utf8.encode(inserted))
      )
    ]);
    _toast('Long paste attached as a file ($lines lines)');
  }

  /// What goes with the next message: files, notes and things from Snippet.
  late ComposerAttachmentController _attachments = _newAttachments();

  ComposerAttachmentController _newAttachments() =>
      ComposerAttachmentController(
        client: widget.client,
        onToast: (m, {bool danger = false}) {
          if (mounted) toast(context, m, danger: danger);
        },
      )
        ..draftKey = _draftKey
        ..addListener(_attachmentsChanged);

  void _attachmentsChanged() {
    if (mounted && !_closed) setState(() {});
  }

  /// Uploads still running finish into the draft of the session [key] names.
  void _leaveAttachments(String key) => _attachments
    ..removeListener(_attachmentsChanged)
    ..beginBackgroundUploads(key)
    ..dispose();

  final Map<String, bool> _toolRunOpen = {};

  /// The transcript as last classified: stream items, the phone dock and the
  /// desktop live strip all read it in the same build.
  SessionView _view = const SessionView(items: []);

  /// [_view] for the live sheet and Activity panel, which sit outside this
  /// build and so hear it a frame later.
  final ValueNotifier<SessionView> _viewFeed =
      ValueNotifier(const SessionView(items: []));

  /// "/" menu: hand-off targets, fetched on first use.
  List<(String, String)>? _handoffAgents;
  bool _agentsAsked = false;
  final Map<String, DateTime> _dockSeen = {};
  final Set<String> _openToolRows = {};
  bool _transcriptDirty = true;

  /// A question is waiting in the answer bar, so the transcript leaves it out.
  bool get _questionOpen =>
      _state?.status == 'waiting_for_input' && _state?.pendingQuestion != null;
  List<Widget>? _transcriptCache;

  /// Coordination events concerning this session's agent, shown inline in the
  /// conversation: a direct message arriving for it, or work dispatched out of
  /// it. Kept separate from `_state.events` because these are DEVICE events —
  /// they belong to the agent and the coordination plane, not to this session's
  /// transcript, and folding them in would put them in the model's history.
  static final Map<String, (HarnessState, int)> _sessionStateCache = {};

  String get _cacheKey => '${widget.client.baseUrl}|${widget.sessionId}';

  final List<Map<String, dynamic>> _agentEvents = [];
  StreamSubscription<dynamic>? _agentEventsSub;
  int _transcriptStart = 0;
  bool _loadingOlderTranscript = false;

  Future<void> _loadOlderTranscript() async {
    if (_state == null || _transcriptStart == 0 || _loadingOlderTranscript) {
      return;
    }
    setState(() => _loadingOlderTranscript = true);
    _send({
      'kind': 'history',
      'before': _transcriptStart,
      'limit': 150,
    });
  }

  // Stream frame throttle: store the latest pending stream payload and flush
  // at most every 50ms to avoid rebuilding the full widget tree on every token.
  String _streamText = '';
  String _streamThinking = '';
  String _pendingLiveText = '';
  String _pendingLiveThinking = '';
  bool _pendingLiveTextVisible = false;
  Timer? _streamFlushTimer;
  Future<void>? _decodeQueue;
  // Auto-reconnect: backoff timer + attempt counter; _closed stops retries on leave.
  Timer? _reconnectTimer;
  Timer? _connectionWatchdog;
  int _reconnectAttempt = 0;
  int _lastAttachRevision = 0;
  bool _noResume = false;
  final PackedFrameAssembler _packed = PackedFrameAssembler();
  final StreamInflater _inflater = StreamInflater();
  bool _closed = false;
  // A message can silently die on a socket that looks alive (dropped network, no
  // onError/onDone) — it sits in _pending, shown as "sending", forever. Guard:
  // (1) a fresh connection resends anything still unacked against the authoritative
  // snapshot; (2) a watchdog forces a resync if _pending doesn't clear in time.
  bool _freshConn = false;

  /// Runs from a press of Stop until the turn ends or gives no sign of it.
  Timer? _stopping;

  /// This connection has carried a frame, so typing in a terminal reaches it.
  bool _termAttached = false;

  /// A terminal changed size while nothing could be told.
  bool _termResized = false;
  bool _serverSupportsHeartbeat = false;

  /// Hidden / backgrounded: no attach socket. Background watching is the
  /// per-instance `/events` notify path, not a live transcript attach.
  bool _parked = false;
  Timer? _ackTimer;

  // An approve/deny/answer decision can die on a dead socket exactly like a
  // message — but it isn't in _pending, so the approval bar hangs at "Sending…"
  // forever. Track the last decision until the run leaves waiting_for_input;
  // resend it on reconnect and force a resync if it doesn't resolve.
  Map<String, dynamic>? _pendingDecision;
  Timer? _decisionTimer;
  Timer? _decisionGiveUp;

  /// The approval answer that never arrived: its request and its kind.
  ({String request, String kind})? _failedApproval;

  /// The question whose answer never arrived.
  String? _failedAnswer;

  /// Whether [decision] answers the approval now on show. One for an earlier
  /// request has already done its work.
  bool _answersCurrent(Map<String, dynamic> decision) {
    final now = pendingApprovalRequest(_state?.events ?? const []);
    final id = decision['request_id'];
    return now != null &&
        (id == null ||
            now['request_id'] == null ||
            id == now['request_id']);
  }

  /// This screen's answer, as the other copies of the request see it.
  ApprovalAnswer? _sharedAnswer;
  String? _sharedRequest;

  /// Settles [_sharedAnswer] by what the log says, once the request is answered.
  void _settleShared() {
    final shared = _sharedAnswer;
    final id = _sharedRequest;
    if (shared == null || id == null) return;
    final events = _state?.events ?? const [];
    final said = events.lastWhere(
        (e) =>
            e['kind'] == 'decision' &&
            e['request'] == 'approval' &&
            e['via'] != 'rule' &&
            e['request_id'] == id,
        orElse: () => const {});
    if (said.isNotEmpty) {
      _sharedAnswer = null;
      ApprovalAnswers.instance.finish(shared,
          arrived: true,
          kind: said['outcome'] == 'denied'
              ? 'deny'
              : shared.denied
                  ? 'approve'
                  : null);
    } else if (pendingApprovalRequest(events)?['request_id'] != id) {
      _sharedAnswer = null;
      ApprovalAnswers.instance.drop(shared);
    }
  }

  // Force a fresh snapshot when an optimistic message hasn't been echoed in time —
  // the reconnect path then resends whatever the server truly never received.
  void _armAckWatchdog() {
    if (_closed || _pending.isEmpty) {
      _ackTimer?.cancel();
      return;
    }
    if (_ackTimer?.isActive ?? false) return;
    _ackTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted || _closed) return;
      if (_pending.isEmpty) return;
      final ch = _channel;
      if (ch != null) {
        _resync(ch);
      } else {
        _ensureConnected();
      }
      _armAckWatchdog();
    });
  }

  void _ensureConnected() {
    if (_closed) return;
    if (_parked) {
      _unpark();
      return;
    }
    if (_channel == null && !(_reconnectTimer?.isActive ?? false)) {
      _reconnectAttempt = 0;
      _connect();
    }
  }

  // Send an approve/deny/answer and hold it until the run acknowledges it (leaves
  // waiting_for_input). If it doesn't in time, the decision was lost — resync and
  // resend so the approval bar can't hang at "Sending…".
  /// Desktop, tight: a question with answers to tap keeps the message box,
  /// and what you type there is your own answer.
  bool get _composerAnswers {
    final q = _state?.pendingQuestion;
    return !kMobile &&
        kTightChat &&
        !widget.readOnly &&
        _state?.status == 'waiting_for_input' &&
        q != null &&
        questionTakesComposer(q);
  }

  /// The answer on its way was not taken; the request can be answered again.
  void _decisionLost(String why, {bool refused = false}) {
    _decisionTimer?.cancel();
    _decisionGiveUp?.cancel();
    if (_state?.status != 'waiting_for_input') return;
    final lost = _pendingDecision!;
    final request = pendingApprovalRequest(_state!.events);
    setState(() => _pendingDecision = null);
    if (!kMobile &&
        _state!.pendingQuestion == null &&
        lost['kind'] != 'answer') {
      // The card says so itself, beside Retry.
      if (request != null && _answersCurrent(lost)) {
        setState(() => _failedApproval =
            (request: approvalKey(request), kind: '${lost['kind']}'));
        if (_sharedAnswer case final shared?) {
          _sharedAnswer = null;
          ApprovalAnswers.instance.finish(shared, arrived: false);
        }
      }
      if (refused) toast(context, why, danger: true);
      return;
    }
    final question = _state!.pendingQuestion;
    if (question != null && lost['kind'] == 'answer') {
      setState(() => _failedAnswer = jsonEncode(question));
      // The desktop card says so itself, beside Retry.
      if (!kMobile && !refused) return;
    }
    toast(context, why, danger: true);
  }

  void _sendDecision(Map<String, dynamic> m) {
    final k = m['kind'];
    final outbound = Map<String, dynamic>.from(m);
    if (k == 'approve' ||
        k == 'approve_all' ||
        k == 'approve_rule' ||
        k == 'deny' ||
        k == 'answer') {
      // Decisions can be retried across reconnects too; give the retry the same
      // idempotency key instead of sending an untracked frame.
      outbound['nonce'] ??= _nextNonce();
      outbound['via'] ??= 'app';
      final id = m['request_id'];
      if (!kMobile && k != 'answer' && id is String) {
        final shared = ApprovalAnswers.instance.start(widget.sessionId, id, k);
        if (shared == null) return;
        _sharedAnswer = shared;
        _sharedRequest = id;
      }
      setState(() {
        _pendingDecision = outbound;
        _failedApproval = null;
        _failedAnswer = null;
      });
      _decisionGiveUp?.cancel();
      _decisionGiveUp = Timer(const Duration(seconds: 15), () {
        if (!mounted || _closed || _pendingDecision == null) return;
        _decisionLost("That didn't reach the session. Try again.");
      });
      _decisionTimer?.cancel();
      _decisionTimer = Timer(const Duration(seconds: 6), () {
        if (!mounted || _closed || _pendingDecision == null) return;
        if (_state?.status == 'waiting_for_input') {
          final ch = _channel;
          if (ch != null) _resync(ch); // fresh snapshot → decision resend below
        }
      });
    }
    _send(outbound);
  }

  late String _title;
  bool _settled = false;
  // Set while the prompt cache has lapsed and the next turn's resume is unchosen.
  Map<String, dynamic>? _cold;

  // The session's persisted cold-resume mode: 'ask', 'lean' or 'full'.
  String _resumeMode = 'ask';

  Future<void> _checkCold() async {
    if (widget.readOnly) return;
    final info = await widget.client.sessionCache(widget.sessionId);
    if (!mounted || info == null) return;
    final cold = info['cold'] == true ? info : null;
    final mode = info['resume_mode'];
    if ((cold == null) != (_cold == null) ||
        (mode is String && mode != _resumeMode)) {
      setState(() {
        _cold = cold;
        if (mode is String) _resumeMode = mode;
      });
    }
  }

  /// Persist the session's cold-resume mode, restoring the previous one when
  /// the daemon refuses. Returns whether the pick stuck.
  Future<bool> _setResumeMode(String mode, {VoidCallback? onRetry}) async {
    final before = _resumeMode;
    setState(() => _resumeMode = mode);
    try {
      await widget.client.setResumeMode(widget.sessionId, mode);
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _resumeMode = before);
        toast(context, "Couldn't change cold resume: ${thrownText(e)}",
            danger: true,
            actionLabel: kMobile && onRetry != null ? 'Retry' : null,
            onAction: kMobile ? onRetry : null);
      }
      return false;
    }
  }

  /// A pick from the composer's cold tab. From 'ask' it also finishes the
  /// resume — lean continues immediately, full re-reads — and the tab
  /// collapses; from 'lean'/'full' the Change menu only persists, and the
  /// daemon resumes on the next turn.
  Future<void> _onColdPick(String mode) async {
    final wasAsk = _resumeMode == 'ask';
    final saved = await _setResumeMode(mode, onRetry: () {
      if (mounted && _cold != null) _onColdPick(mode);
    });
    if (!saved || !mounted || !wasAsk) return;
    if (mode == 'lean') _send({'kind': 'continue_lean'});
    _warmSeenAt = DateTime.now();
    setState(() => _cold = null);
  }

  bool _keepAwake = false;

  /// The service has said which it is.
  bool _keepAwakeKnown = false;

  /// False when it did not save. Desktop says so on the row itself.
  Future<bool> _setAutoSettle(bool on) async {
    final before = _keepAwake;
    setState(() => _keepAwake = !on);
    try {
      await widget.client.setKeepAwake(widget.sessionId, !on);
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _keepAwake = before);
      if (kMobile) {
        toast(context, "Couldn't change auto-settle: ${thrownText(e)}", danger: true);
      }
      return false;
    }
  }

  bool get _isWakeDesk =>
      _isLead || agentIdFromInboxSessionId(widget.sessionId) != null;
  int _wakeRequest = 0;
  int? _deskWakeAt;

  Future<void> _refreshDeskWake() async {
    if (!_isWakeDesk || _parked || _closed) return;
    final request = ++_wakeRequest;
    final id = widget.sessionId;
    final client = widget.client;
    final lead = _isLead;
    int? due;
    try {
      // Lead's session summary also includes autonomy follow-ups.
      final row = lead
          ? (await client.sessions())
              .where((s) => isDedicatedLeadSession(s.id))
              .firstOrNull
          : null;
      if (row != null) {
        due = row.nextWakeAt;
      } else {
        // Agent inboxes are excluded from /sessions.
        final book = await client.wakeBook(kind: 'once');
        for (final w in book.once) {
          if (lead ? !isDedicatedLeadSession(w.sessionId) : w.sessionId != id) {
            continue;
          }
          final at = w.dueAt;
          if (at != null && (due == null || at < due)) due = at;
        }
      }
    } catch (_) {
      return;
    }
    if (!mounted || _closed || request != _wakeRequest) return;
    if (_deskWakeAt != due) setState(() => _deskWakeAt = due);
  }

  void _loadSettled() {
    unawaited(_refreshDeskWake());
    if (_isLead) {
      _loadMcInFlight();
      return;
    }
    widget.client.sessions().then((list) {
      if (!mounted) return;
      final me = list.where((x) => x.id == widget.sessionId).firstOrNull;
      final awake = me?.keepAwake ?? false;
      if (me != null && (!_keepAwakeKnown || awake != _keepAwake)) {
        setState(() {
          _keepAwake = awake;
          _keepAwakeKnown = true;
        });
      }
      final now = me?.settled ?? false;
      final mode = me?.resumeMode;
      _loadHeaderAgent(me);
      if (now != _settled || (mode != null && mode != _resumeMode)) {
        setState(() {
          _settled = now;
          if (mode != null) _resumeMode = mode;
        });
      }
    }).catchError((_) {});
  }

  void _loadMcInFlight() {
    widget.client.tasks(status: 'in_progress').then((t) {
      if (mounted) setState(() => _mcInFlight = t.length);
    }).catchError((_) {});
  }

  void _loadHeaderAgent(SessionInfo? me) {
    if (me != null && mounted) setState(() => _me = me);
    final id =
        me?.displayAgentId ?? agentIdFromInboxSessionId(widget.sessionId) ?? '';
    if (id.isEmpty || id == _meAgentFetched) return;
    _meAgentFetched = id;
    widget.client.coordinationAgents().then((agents) {
      if (!mounted) return;
      final a = agents.where((x) => x.id == id).firstOrNull;
      if (a != null) {
        _knownAgentNames[id] = a.displayName;
        setState(() {
          _meAgentName = a.displayName;
          _transcriptDirty = true;
        });
      }
    }).catchError((_) {});
  }

  /// Tell the daemon this session is on screen, and ping local lists so a
  /// Came back row leaves immediately. Best-effort: an older daemon 404s and
  /// the next sessions fetch simply disagrees.
  void _postSeen() {
    if (_isLead) return;
    pingSessionSeen(widget.sessionId);
    unawaited(widget.client.sessionSeen(widget.sessionId).catchError((_) {}));
  }

  /// Lead's messages to the user that were unread while this screen was up.
  final _leadInbox = <String, CoordinationEvent>{};
  bool _leadInboxLoading = false;
  bool _leadInboxStale = false;

  void _onLeadUnread() {
    if (kMobile || !_isLead || leadUnread == 0) return;
    unawaited(_loadLeadInbox());
    _queueLeadRead();
  }

  /// Waits for the live transcript: a cached one may lack a message's row.
  Future<void> _loadLeadInbox() async {
    if (_channel == null || _freshConn) return;
    if (_leadInboxLoading) {
      _leadInboxStale = true;
      return;
    }
    _leadInboxLoading = true;
    final client = widget.client;
    try {
      final page = await client.agentThreadPage(
          peerId: 'lead', latest: true, limit: 100);
      if (!mounted ||
          !_isLead ||
          _freshConn ||
          client.baseUrl != widget.client.baseUrl) {
        return;
      }
      setState(() {
        for (final e in page.events) {
          if (isUnsentEvent(e)) _leadInbox.remove(e.eventId);
        }
        for (final e in page.events.reversed
            .where((e) => e.actorKind == 'agent')
            .take(leadUnread)) {
          if (!isUnsentEvent(e)) _leadInbox[e.eventId] = e;
        }
        _transcriptDirty = true;
      });
    } catch (_) {
      // The next count change retries.
    } finally {
      _leadInboxLoading = false;
      if (_leadInboxStale) {
        _leadInboxStale = false;
        if (mounted) _onLeadUnread();
      }
    }
  }

  int _leadReadThrough = 0;
  bool _leadReadQueued = false;
  bool _leadReading = false;

  /// Reads Lead's messages up to the newest whose own row is on screen. Phones
  /// fold those rows away and show no Lead count.
  void _queueLeadRead() {
    if (kMobile ||
        !_isLead ||
        leadUnread == 0 ||
        _leadReadQueued ||
        _leadReading) {
      return;
    }
    _leadReadQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _leadReadQueued = false;
      if (!mounted ||
          !_isLead ||
          !_live ||
          _parked ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      final seen = _lastVisibleLeadMessage();
      if (seen != null) {
        unawaited(_acknowledgeLead(seen.sequence, seen.eventId));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Message id to the key of the transcript row that shows it.
  Map<String, String> _leadRows() {
    final rows = <String, String>{};
    void add(Object? id, String key) {
      if (_leadInbox.containsKey(id)) rows[id! as String] = key;
    }

    for (final item in _view.items) {
      if (item is SharedArtifactItem) add(item.eventId, item.key);
      if (item is SharedCanvasItem) add(item.eventId, item.key);
      if (item is! ToolRunItem) continue;
      for (final e in item.entries.whereType<StepEntry>()) {
        // A share with no card shows nothing of what was shared.
        if (toolBaseName(e.step.tool) == 'share_artifact') continue;
        add(e.step.data?['event_id'], 'tool-row-${e.key}');
      }
    }
    return rows;
  }

  /// Messages no loaded row shows, such as a reminder the service sends as
  /// Lead. While Lead works its own row may still be on the way.
  List<CoordinationEvent> _leadUnshown() {
    if (kMobile || !_isLead || _leadInbox.isEmpty) return const [];
    final rows = _leadRows();
    final working = _state?.status == 'running';
    return [
      for (final e in _leadInbox.values)
        if (!rows.containsKey(e.eventId) &&
            !(working && e.payload['origin_session'] == 'lead'))
          e
    ]..sort((a, b) => a.sequence.compareTo(b.sequence));
  }

  CoordinationEvent? _lastVisibleLeadMessage() {
    final waiting = [
      for (final e in _leadInbox.values)
        if (e.sequence > _leadReadThrough) e
    ]..sort((a, b) => b.sequence.compareTo(a.sequence));
    if (waiting.isEmpty || !_scroll.hasClients) return null;
    final rows = _leadRows();
    final shown = <String>{};
    void visit(Element e) {
      if (e.widget.key case ValueKey<String>(:final value)) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.hasSize && !box.size.isEmpty) {
          if (RenderAbstractViewport.maybeOf(box) case final RenderBox view) {
            final at = MatrixUtils.transformRect(
                box.getTransformTo(view), Offset.zero & box.size);
            if (!at.overlaps(Offset.zero & view.size)) return;
            shown.add(value);
          }
        }
      }
      e.visitChildElements(visit);
    }

    _scroll.position.context.storageContext.visitChildElements(visit);
    return waiting
        .where((e) =>
            shown.contains(rows[e.eventId] ?? 'lead-message-${e.eventId}'))
        .firstOrNull;
  }

  Future<void> _acknowledgeLead(int sequence, String eventId) async {
    _leadReading = true;
    final client = widget.client;
    var accepted = false;
    try {
      await client.markAgentThreadReadThrough(
          peerId: 'lead', sequence: sequence, eventId: eventId);
      accepted = true;
      unawaited(syncDirectMessages(
              Instance(name: '', url: client.baseUrl, token: client.token),
              client: client)
          .catchError((Object _) {}));
    } catch (_) {
      // The next build, scroll or count change retries.
    } finally {
      _leadReading = false;
    }
    if (!accepted || !mounted || client.baseUrl != widget.client.baseUrl) {
      return;
    }
    _leadReadThrough = sequence;
    _queueLeadRead();
  }

  Future<void> _wake() async {
    try {
      await widget.client.unsettleSession(widget.sessionId);
      if (mounted) setState(() => _settled = false);
    } catch (e) {
      if (mounted) toast(context, "Couldn't wake: ${thrownText(e)}", danger: true);
    }
  }

  Widget _settledNotice({bool inComposer = false}) => kMobile
      ? MkNotice(
          icon: 'archive',
          title: 'Settled',
          subtitle: 'Parked to save tokens. A message wakes it.',
          action: 'Wake',
          onAction: _wake,
          margin: inComposer
              ? const EdgeInsets.only(bottom: 8)
              : const EdgeInsets.fromLTRB(12, 6, 12, 0),
        )
      : Container(
          margin: EdgeInsets.fromLTRB(S.s20, S.s6, S.s20, 0),
          padding: EdgeInsets.fromLTRB(S.of(10), S.s8, S.s8, S.s8),
          decoration: BoxDecoration(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.lg),
          ),
          child: Row(children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: AppColors.surface3,
                  borderRadius: BorderRadius.circular(R.of(9))),
              child: AppIcon('archive', size: 15, color: AppColors.fg2),
            ),
            SizedBox(width: S.of(10)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Settled',
                      style: sans(13, weight: W.label, color: AppColors.fg1)),
                  Text('Parked to save tokens. A message wakes it.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, color: AppColors.fg3)),
                ],
              ),
            ),
            SizedBox(width: S.s8),
            Btn('Wake',
                small: !kMobile, variant: BtnVariant.secondary, onTap: _wake),
          ]),
        );

  @override
  void initState() {
    super.initState();
    DraftSink.register(this, (t) {
      _input.text = t;
      _input.selection = TextSelection.collapsed(offset: t.length);
      _inputFocus.requestFocus();
    });
    Diag.crumb('session open ${widget.sessionId} "${widget.title}"');
    _title = _isLead ? 'Lead' : widget.title;
    if (!kMobile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishTerminals();
      });
    }
    _me = knownSessions[widget.sessionId];
    _meAgentName = _knownAgentNames[_sessionAgentId ?? ''];
    final cached = _sessionStateCache[_cacheKey];
    if (cached != null) {
      _state = cached.$1;
      _transcriptStart = cached.$2;
    }
    _lastInput = _input.text;
    _input.addListener(_interceptBigPaste);
    _restoreDraft();
    _postSeen();
    directUnread.addListener(_onLeadUnread);
    _onLeadUnread();
    _input.addListener(_saveDraft);
    _input.addListener(_trackMention);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onMacControls
            ?.call(_interrupt, _performMacAction);
      }
    });
    if (!_live && _state != null) _parked = true;
    _startSession();
    _startAgentEvents();
    modelsRevision.addListener(_loadModel);
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (!mounted || _closed) return;
      _loadGithubStatus();
      _loadSettled();
      _checkCold();
      _loadModel();
    });
    if (widget.inboundShare != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _consumeInboundShare(widget.inboundShare!);
      });
    }
  }

  bool get _isLead => isDedicatedLeadSession(widget.sessionId);

  /// Watch the device event stream for coordination activity about THIS session:
  /// work dispatched into it, and — when this session is an agent's inbox —
  /// messages arriving for that agent.
  ///
  /// These are DEVICE events, not transcript events, so they are kept out of
  /// `_state.events`: folding them in would put coordination chatter into the
  /// model's history, which is not what happened in the conversation.
  void _startAgentEvents() {
    _agentEventsSub?.cancel();
    _agentEventsSub = widget.client.deviceEvents.stream.listen((frame) {
      if (!mounted || _closed) return;
      if (frame['kind'] == 'recurring' ||
          frame['kind'] == DeviceEventHub.reconnected) {
        unawaited(_refreshDeskWake());
      }
      if (!_parked && _channel == null) {
        _reconnectAttempt = 0;
        _connect();
      }
      if (frame['session']?.toString() == widget.sessionId &&
          !_parked &&
          _channel != null) {
        try {
          _channel!.sink.add('{"kind":"ping"}');
        } catch (_) {}
      }
      final entry = _agentEventFor(frame);
      if (entry == null) return;
      setState(() {
        _agentEvents.add(entry);
        _transcriptDirty = true;
      });
    }, onError: (_) {});
  }

  /// Map one coordination frame to an inline row, or null when it does not
  /// concern this session.
  Map<String, dynamic>? _agentEventFor(Map<String, dynamic> frame) {
    final kind = frame['kind']?.toString() ?? '';
    if (kind == 'dispatch') {
      // Dispatches name their target session, so this is an exact match.
      if (frame['session']?.toString() != widget.sessionId) return null;
      return {
        'event': 'dispatch',
        'agent': frame['agent']?.toString() ?? '',
        'assignment': frame['assignment']?.toString() ?? '',
        'profile': frame['profile']?.toString(),
      };
    }
    if (kind == 'direct_message') {
      // A message concerns this session only when this session IS that agent's
      // inbox. The binding is in the session id, so it needs no round trip.
      final agent = _inboxAgentId(widget.sessionId);
      if (agent == null) return null;
      if (frame['to']?.toString() != 'agent:$agent') return null;
      return {
        'event': 'direct_message',
        'from': frame['from']?.toString() ?? '',
        'thread': frame['thread_id']?.toString() ?? '',
      };
    }
    return null;
  }

  /// One inline coordination row.
  Widget _agentEventRow(Map<String, dynamic> e, int index) {
    final kind = e['event']?.toString() ?? '';
    if (kind == 'dispatch') {
      final agent = e['agent']?.toString() ?? '';
      final profile = e['profile']?.toString();
      return KeyedSubtree(
        key: ValueKey('agent-dispatch-$index-${e['assignment']}'),
        child: AgentEventRow(
          icon: 'send',
          label: agent.isEmpty
              ? 'Work dispatched here'
              : 'Work dispatched to $agent',
          detail: profile == null || profile.isEmpty
              ? 'from Lead'
              : 'from Lead · profile $profile',
        ),
      );
    }
    final from = e['from']?.toString() ?? '';
    return KeyedSubtree(
      key: ValueKey('agent-message-$index-${e['thread']}'),
      child: AgentEventRow(
        icon: 'message',
        label: 'Message from ${from.isEmpty ? 'an agent' : from}',
        detail: 'Direct message — open the agent to read and reply',
        accent: true,
      ),
    );
  }

  Future<void> _startSession() async {
    if (_state == null) {
      final key = _cacheKey;
      final disk = await SessionDiskCache.load(key)
          .timeout(const Duration(milliseconds: 400), onTimeout: () => null);
      if (!mounted || key != _cacheKey) return;
      if (disk != null && _state == null) {
        _sessionStateCache[key] = disk;
        _setState(() {
          _state = disk.$1;
          _transcriptStart = disk.$2;
          _transcriptDirty = true;
        });
      }
    }
    _awaitFirstLoad();
    _connect();
    if (_isLead) {
      unawaited(widget.client
          .leadOpen()
          .timeout(const Duration(seconds: 8))
          .catchError((_) => ''));
    }
  }

  void _awaitFirstLoad() {
    _loadWait?.cancel();
    if (kMobile || !mounted) return;
    if (_loadFailed) _setState(() => _loadFailed = false);
    if (_state != null) return;
    _loadWait = Timer(const Duration(seconds: 15), _firstLoadFailed);
  }

  void _firstLoadFailed() {
    if (kMobile || _parked || _state != null || _loadFailed) return;
    _setState(() => _loadFailed = true);
  }

  Widget _couldNotLoad() {
    final back = widget.onBack ??
        (Navigator.canPop(context)
            ? () => unawaited(Navigator.maybePop(context))
            : null);
    return DeskNote(
      "Couldn't load session",
      _connError == null
          ? 'It has not answered. It opens by itself if it does.'
          : "This machine can't be reached, and there is no saved copy of the session here.",
      action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            DeskRetry(onTap: () {
              _awaitFirstLoad();
              _retryNow();
            }),
            if (back != null) DeskRetry(label: 'Back', onTap: back),
          ]),
    );
  }

  @override
  void didUpdateWidget(covariant SessionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameSession = oldWidget.sessionId == widget.sessionId &&
        oldWidget.client.baseUrl == widget.client.baseUrl;
    if (sameSession && !identical(oldWidget.client, widget.client)) {
      _attachments.client = widget.client;
      _startAgentEvents();
    }
    if (_isLead && _title != 'Lead') {
      _title = 'Lead';
    }
    if (sameSession && _live != (oldWidget.live ?? oldWidget.acceptDrops)) {
      if (_live) {
        _unpark();
      } else {
        _park();
      }
    }
    if (_live && (_channel == null || _parked)) {
      _unpark();
    }
    if (!sameSession) {
      _loadGithubStatus();
      // Keep what was typed and attached as the previous session's draft,
      // before anything below clears it.
      Drafts.instance.save(
          Drafts.keyFor(oldWidget.client.baseUrl, oldWidget.sessionId),
          _currentDraft(),
          now: true);
      _voice.keepInDraft(
          Drafts.keyFor(oldWidget.client.baseUrl, oldWidget.sessionId));
      unawaited(_voice.discard());
      _parked = !_live;
      _me = knownSessions[widget.sessionId];
      _wakeRequest++;
      _deskWakeAt = null;
      unawaited(_refreshDeskWake());
      _title = _isLead ? 'Lead' : widget.title;
      // PageView normally keys each session, but a parent may reuse this State
      // while switching tabs. Never carry composer/upload state across sessions.
      _leaveAttachments(
          Drafts.keyFor(oldWidget.client.baseUrl, oldWidget.sessionId));
      _attachments = _newAttachments();
      _optimisticQueued.clear();
      _queuedSends.clear();
      _steering.clear();
      _queueHidden.clear();
      _pending.clear();
      _agentEvents.clear();
      _openToolRows.clear();
      _toolRunOpen.clear();
      _dockSeen.clear();
      _shownRows.clear();
      _rowsSeeded = false;
      _loadingOlderTranscript = false;
      // The previous session's draft was saved above; pick up this one's.
      _switchingSession = true;
      _input.clear();
      _switchingSession = false;
      _lastInput = '';
      _restoreDraft();
      _postSeen();
      _consumedShare = null;
      final cached = _sessionStateCache[_cacheKey];
      _state = cached?.$1;
      _transcriptStart = cached?.$2 ?? 0;
      _transcriptDirty = true;
      _lastItemKey = null;
      _unseenBelow = false;
      _leadReadThrough = 0;
      _leadInbox.clear();
      _onLeadUnread();
      unawaited(_startSession());
    }
    if (widget.inboundShare != null &&
        widget.inboundShare != oldWidget.inboundShare) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _consumeInboundShare(widget.inboundShare!);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached ||
        (kMobile && state == AppLifecycleState.paused)) {
      // Drop the live attach while backgrounded on mobile. Desktop windows stay
      // visible beside other apps, so never park an active desktop tab on blur.
      _park();
      return;
    }
    if ((state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive) &&
        !_closed) {
      if (!_githubKnown && state == AppLifecycleState.resumed) {
        _loadGithubStatus();
      }
      if (_live) {
        if (_parked) {
          _unpark();
        } else if (_channel == null) {
          _reconnectAttempt = 0;
          _connect();
        }
        if (state == AppLifecycleState.resumed) {
          _loadModel();
          _queueLeadRead();
        }
      } else if (_pending.isNotEmpty || _optimisticQueued.isNotEmpty) {
        _unpark();
      }
    }
  }

  Future<void> _loadModel() async {
    final generation = ++_modelLoadGeneration;
    try {
      final cfg = await widget.client.getConfig();
      if (!mounted || generation != _modelLoadGeneration) return;

      // Resolve which profile this session is on, most authoritative first:
      //   1. an in-session pick the user just made (optimistic, same screen);
      //   2. the daemon's live per-session override — the source of truth; it's
      //      persisted server-side and survives remount/resume/daemon restart;
      //   3. only if the daemon is unreachable, the value the session list
      //      handed us (which goes stale after a switch — that staleness is
      //      exactly what used to snap the header back to the global default).
      // A session with no override resolves to null → the global active profile
      // below. Reading the server, not the list cache, is what keeps a
      // per-chat model sticky when you leave and come back to the window.
      String? wanted = _currentProfile;
      SessionInfo? me;
      var found = false;
      if (wanted == null) {
        try {
          final list = await widget.client.sessions();
          for (final s in list) {
            if (s.id == widget.sessionId) {
              me = s;
              wanted = s.profile; // null here means "uses the global default"
              found = true;
              break;
            }
          }
          if (!found) wanted = widget.profile;
        } catch (_) {
          wanted = widget.profile;
        }
      }

      // No pin: the session follows its owner agent's profile, then default.
      String? agentProfile;
      String? agentName;
      if (wanted == null && me != null) {
        try {
          final owner = me.ownerAgentId ?? me.displayAgentId ?? '';
          final agent = (await widget.client.coordinationAgents())
              .where((a) => a.id == owner)
              .firstOrNull;
          agentProfile = agent?.profile;
          agentName = agent?.displayName;
        } catch (_) {}
        wanted = agentProfile;
      }
      final pin = me != null
          ? (_currentProfile ?? me.profile)
          : (_currentProfile ?? widget.profile);

      InferenceProfile? p;
      if (wanted != null) {
        for (final m in cfg.profiles) {
          if (m.name == wanted) {
            p = m;
            break;
          }
        }
      }
      if (p == null) {
        for (final m in cfg.profiles) {
          if (m.active) {
            p = m;
            break;
          }
        }
      }

      if (!mounted || generation != _modelLoadGeneration) return;
      if (mounted) {
        setState(() {
          _modelLabel = p?.name;
          _modelProvider = p?.provider;
          _modelPin = pin;
          _modelFollowing = pin == null && agentProfile != null
              ? (agentName == null || agentName.isEmpty
                  ? 'the agent'
                  : agentName)
              : null;
        });
      }
    } catch (_) {}
  }

  void _publishTitle(String title) {
    if (_isLead) return;
    if (title == _title) {
      widget.onTitle?.call(title);
      return;
    }
    _title = title;
    widget.onTitle?.call(title);
  }

  bool get _live => widget.live ?? widget.acceptDrops;

  void _park() {
    if (_parked) return;
    _parked = true;
    _loadWait?.cancel();
    // Android can restore the activity with the previous EditableText still
    // focused after a bottom-swipe app switch. Release the focus before the
    // route is resized again so the IME cannot remain visually stuck on resume.
    _inputFocus.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _reconnectTimer?.cancel();
    _bannerTimer?.cancel();
    _connectionWatchdog?.cancel();
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
  }

  void _unpark() {
    if (!_parked) return;
    _parked = false;
    if (_closed) return;
    unawaited(_refreshDeskWake());
    _reconnectAttempt = 0;
    _awaitFirstLoad();
    _connect();
  }

  // Whether to keep pinning to the latest message. Only the USER's own scrolling
  // flips this (see the NotificationListener) — content growth never does, so a
  // streaming reply keeps reaching the true bottom instead of falling behind.
  final ChatBottomTracker _bottom = ChatBottomTracker();
  bool get _stickToBottom => _bottom.stickToBottom;
  set _stickToBottom(bool v) => _bottom.stickToBottom = v;

  /// Newest transcript row seen, and whether rows arrived while scrolled up.
  /// The jump pill only shows for the second case — never over plain history.
  String? _lastItemKey;
  bool _unseenBelow = false;

  /// The last row when the reader was at the end.
  String? _seenKey;

  // Always keep one Scrollable attached to _scroll (no ListView/CustomScrollView swaps).
  Widget _transcriptList({
    required EdgeInsets padding,
    required int itemCount,
    required int? Function(Key) findChildIndexCallback,
    required IndexedWidgetBuilder itemBuilder,
  }) =>
      OpenCards(
        chat: widget.sessionId,
        onMoving: (now) => _bottom.cardMoving(now, _scroll),
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          scrollCacheExtent: ScrollCacheExtent.pixels(400),
          padding: padding,
          itemCount: itemCount,
          findChildIndexCallback: findChildIndexCallback,
          itemBuilder: itemBuilder,
        ),
      );

  bool _onScroll(ScrollNotification n) {
    // Repaint only on the pinned/unpinned edge — it toggles the floating
    // "jump to latest" button over the transcript.
    if (_bottom.handleScroll(n, _scroll) && mounted) setState(() {});
    _queueLeadRead();
    return false;
  }

  void _scheduleBottom({bool settle = false, bool smooth = false}) {
    if (!mounted) return;
    _bottom.scrollToBottom(_scroll, context, animated: smooth);
  }

  // Keeps a resized row in place. Applied inside the same layout pass, so the
  // list never paints one shifted frame (the flicker on expand).
  void _rowResized(double delta, double? bottomInViewport) =>
      _bottom.rowResized(_scroll, delta, bottomInViewport);

  // Send now, or queue for the reconnect flush — never silently drop.
  // For user messages (tracked in _pending), do NOT also add to _outbox:
  // _freshConn resend handles recovery, so adding to both would double-send.
  @override
  void deactivate() {
    // Close IME while the TextField is still mounted. Parent dispose() runs
    // after the child EditableText is already gone, which is too late to stop
    // a pending Android selection snapshot from hitting a disposed controller.
    _inputFocus.unfocus();
    super.deactivate();
  }

  @override
  void dispose() {
    for (final m in _runMotion.values) {
      m.dispose();
    }
    DraftSink.unregister(this);
    _closed = true;
    Diag.crumb('session close ${widget.sessionId}');
    if (_isLead && !kMobile) _search.dispose();
    _viewFeed.dispose();
    _tray.dispose();
    _agentEventsSub?.cancel();
    modelsRevision.removeListener(_loadModel);
    directUnread.removeListener(_onLeadUnread);
    _input.removeListener(_interceptBigPaste);
    _input.removeListener(_saveDraft);
    Drafts.instance.save(_draftKey, _currentDraft(), now: true);
    _leaveAttachments(_draftKey);
    _voice.keepInDraft(_draftKey);
    // Tool batches are not disposed: the desktop side pane can still be
    // showing one after this screen goes, and they hold no resources.
    _inputFocus.unfocus();
    _reconnectTimer?.cancel();
    _bannerTimer?.cancel();
    _connectionWatchdog?.cancel();
    _ackTimer?.cancel();
    _decisionTimer?.cancel();
    _decisionGiveUp?.cancel();
    _stopping?.cancel();
    _loadWait?.cancel();
    if (_sharedAnswer case final shared?) ApprovalAnswers.instance.drop(shared);
    _streamFlushTimer?.cancel();
    _liveFrame.dispose();
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    // Only clear the suppression key if this screen still owns it — on a session
    // switch the NEW screen registers before this dispose runs, and clobbering
    // its key made notifications fire for the session being viewed.
    // Held messages already live on the daemon. Flush only the reconnect outbox.
    final ch = _channel;
    if (_outbox.isNotEmpty && ch != null) {
      for (final p in _outbox) {
        ch.sink.add(p);
      }
      _outbox.clear();
      Future.delayed(const Duration(milliseconds: 300), () => ch.sink.close());
    } else {
      ch?.sink.close();
    }
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _voice.dispose();
    super.dispose();
  }

  String? _failedFor(List<Map<String, dynamic>> events) {
    final failed = _failedApproval;
    final request = pendingApprovalRequest(events);
    return failed != null &&
            request != null &&
            approvalKey(request) == failed.request
        ? failed.kind
        : null;
  }

  bool _pendingApproval(List<Map<String, dynamic>> events) =>
      _pendingApprovalTotal(events) > 0;

  // How many tool calls this batch is awaiting approval (0 = none pending). Drives
  // whether "Approve all" is shown — it only makes sense with more than one.
  int _pendingApprovalTotal(List<Map<String, dynamic>> events) {
    final request = pendingApprovalRequest(events);
    if (request == null) return 0;
    return (request['total'] as num?)?.toInt() ?? 1;
  }

  bool get _glassHeader => kMobile && !widget.readOnly;
  double _composerH = 0;

  /// The session panel is showing as a floating card.
  bool _railFloats = false;

  // The fade sits over rows; only the solid ground below it reserves space.
  double get _composerSolidH => math.max(0.0, _composerH - _composerFade);

  @override
  // Phones keep Lead as a chat; desktop reads it like any session.
  // A session is a chat with one agent: its transcript shows no faces.
  Widget build(BuildContext context) => ChatFaces(
      show: false,
      // Desktop: the agent's messages read as plain text, no bubble.
      plain: !kMobile && kStepsRight && !_isLead,
      child: _isLead && kMobile
          ? ChatBubbleScope(child: _buildScreen(context))
          : _buildScreen(context));

  // Phones draw the flat rounded thread surface of the approved design.
  Widget _chatBackdrop(Widget body) =>
      kMobile ? MkThreadBackdrop(child: body) : body;

  Color get _threadGround => kMobile ? AppColors.surface1 : AppColors.bg;

  Widget _buildScreen(BuildContext context) {
    // Depend on Theme so this rebuilds when the user switches palettes.
    Theme.of(context);
    _queueLeadRead();
    _syncDraftAttachments();
    final s = _state;
    final reported = s?.status ?? 'connecting';
    final status = reported == 'waiting_for_input' && _pendingDecision != null
        ? 'running'
        : reported;
    final running = status == 'running';
    final waiting = status == 'waiting_for_input';
    // Desktop keeps the card up, its buttons off, until the answer lands.
    final answering = !kMobile &&
        reported == 'waiting_for_input' &&
        _pendingDecision != null &&
        _pendingDecision!['kind'] != 'answer';
    final answeringQuestion = reported == 'waiting_for_input' &&
        _pendingDecision?['kind'] == 'answer';
    final allEvents = s?.events ?? const [];
    final events = allEvents;
    if (_transcriptDirty || _transcriptCache == null) {
      _transcriptCache = _transcript(events);
      _transcriptDirty = false;
    }
    // Desktop: an ask sits in the chat, right under the work it holds up,
    // not in a bar of its own above the composer.
    // An approval whose step is in the chat is that step's own row.
    final request = kMobile ? null : pendingApprovalRequest(events);
    final askInStep = request != null &&
        approvalCall(events, request, pairToolEvents(events)) != null;
    final deskAsk = kMobile || widget.readOnly
        ? null
        : (waiting || answering) &&
                s?.pendingQuestion == null &&
                _pendingApproval(events)
            ? ApprovalBar(
                key: const ValueKey('desk-ask-approval'),
                inStep: askInStep || kTightChat,
                events: events,
                onSend: _sendDecision,
                agentId: _sessionAgentId,
                agentName: _meAgentName,
                showApproveAll: _pendingApprovalTotal(events) > 1,
                failed: _failedFor(events),
                offline: _connError != null,
                deskKey: deskKey,
                sessionId: widget.sessionId)
            : (waiting || answeringQuestion) && s?.pendingQuestion != null
                ? Visibility(
                    visible: waiting,
                    maintainState: true,
                    child: QuestionBar(
                        key: ValueKey(jsonEncode(s!.pendingQuestion!)),
                        question: s.pendingQuestion!,
                        agentName: _meAgentName,
                        agentId: _sessionAgentId,
                        failed: _failedAnswer != null &&
                            _failedAnswer == jsonEncode(s.pendingQuestion),
                        active: widget.acceptDrops && _live && !_parked,
                        ownAnswerInComposer: _composerAnswers,
                        onSend: _sendDecision))
                : null;
    final stepAsk =
        deskAsk is ApprovalBar && askInStep ? deskAsk : null;
    final items = deskAsk == null || stepAsk != null
        ? _transcriptCache!
        : [
            ..._transcriptCache!,
            KeyedSubtree(
              key: const ValueKey('desk-ask'),
              child: Padding(
                // Tight: the ask lays itself out on the transcript's grid.
                padding: kTightChat
                    ? const EdgeInsets.only(top: kBubbleWorkGap, bottom: 4)
                    : const EdgeInsets.only(
                        left: ReaderBubble.faceColumn, top: 8, bottom: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                      // Tight: to the transcript's right line, as an
                      // approval's buttons and the counts are.
                      constraints: kTightChat
                          ? const BoxConstraints()
                          : const BoxConstraints(maxWidth: kAgentBubbleWidth),
                      child: deskAsk),
                ),
              ),
            ),
          ];
    final report = _transcriptOpen ? null : _finishedReport;
    final viewItems = _view.items;
    final newestKey = viewItems.isEmpty ? null : viewItems.last.key;
    if (newestKey != _lastItemKey) {
      if (_lastItemKey != null && !_stickToBottom) _unseenBelow = true;
      _lastItemKey = newestKey;
    }
    if (_stickToBottom) {
      _unseenBelow = false;
      _seenKey = newestKey;
    }
    // The mobile end-drawer is the ONLY host for the action list on a phone, so
    // the scaffold needs a key (Navigator.pop cannot close a drawer) and the
    // drawer itself. Desktop keeps the pull-up sheet.
    final useDrawer = kMobile && widget.onMenu != null;
    final scaffold = Scaffold(
      key: useDrawer ? _scaffoldKey : null,
      endDrawer: useDrawer ? _actionsDrawer(s) : null,
      // Tap-only: the default edge drag competes with transcript gestures.
      endDrawerEnableOpenDragGesture: false,
      backgroundColor: widget.embedded && !kMobile
          ? Colors.transparent
          : AppColors.pageCanvas,
      resizeToAvoidBottomInset: false,
      body: WorkLogScope(
          onOpenFile: _openChangedFile,
          onLeave: _inputFocus.requestFocus,
          waitingAsk: stepAsk,
          child: _chatBackdrop(SafeArea(
            bottom: false,
            child: Stack(children: [
              Positioned.fill(
                child: LayoutBuilder(
                    builder: (context, column) => ValueListenableBuilder<bool>(
                        valueListenable: sessionRailCollapsed,
                        builder: (context, railHidden, _) => _underRail(column, _withTermDock(Row(
                              // With the panel open, chat and panel sit together as one
                              // centred pair instead of the panel hugging the window edge.
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _chatPane(
                                  _railVisible(column.maxWidth) && !railHidden,
                                  _passThrough(
                                    // The bottom chrome is NON-FLEX, so Flutter lays it out at its
                                    // natural height BEFORE the transcript's Expanded claims what
                                    // is left. A question or approval card carrying a long
                                    // agent-authored body could therefore exceed the pane outright
                                    // and push its own actions off the bottom edge — which is why a
                                    // big question was impossible to answer. Measuring the pane
                                    // here is what lets the cards be capped and scroll instead.
                                    LayoutBuilder(builder: (context, pane) {
                                      final barsCap = pane.maxHeight * 0.6;
                                      final composerAbsent = waiting &&
                                          s?.pendingQuestion != null &&
                                          !_composerAnswers;
                                      final bottomBars = <Widget>[
                                        // The question/approval bars are PINNED here (not inside the scroll
                                        // list) so a "needs input" request is always visible — buried at the
                                        // bottom of a scrolled-up transcript it read as "the agent is stuck".
                                        if (kMobile &&
                                            !widget.readOnly &&
                                            (waiting || answering) &&
                                            s?.pendingQuestion == null &&
                                            _pendingApproval(events))
                                          _centerWide(ConstrainedBox(
                                            constraints: BoxConstraints(
                                                maxHeight: barsCap),
                                            child: Padding(
                                              padding: EdgeInsets.fromLTRB(
                                                  kMobile ? M.gutter : 24,
                                                  S.s6,
                                                  kMobile ? M.gutter : 24,
                                                  kMobile ? 0 : 4),
                                              child: ChatCardAccent(
                                                color: agentTintFor(
                                                    _sessionAgentId ??
                                                        'snippet'),
                                                child: ApprovalBar(
                                                    events: events,
                                                    onSend: _sendDecision,
                                                    agentId: _sessionAgentId,
                                                    agentName: _meAgentName,
                                                    showApproveAll:
                                                        _pendingApprovalTotal(
                                                                events) >
                                                            1,
                                                    failed:
                                                        _failedFor(events),
                                                    offline:
                                                        _connError != null,
                                                    deskKey: deskKey,
                                                    sessionId:
                                                        widget.sessionId),
                                              ),
                                            ),
                                          ), extra: kMobile ? 0 : 2 * S.s20),
                                        if (kMobile &&
                                            !widget.readOnly &&
                                            (waiting || answeringQuestion) &&
                                            s?.pendingQuestion != null)
                                          // Hidden, not removed, while the answer is on
                                          // its way: a lost one has to come back filled in.
                                          Visibility(
                                              visible: waiting,
                                              maintainState: true,
                                              child: _centerWide(ConstrainedBox(
                                            constraints: BoxConstraints(
                                                maxHeight: barsCap),
                                            child: Padding(
                                              padding: EdgeInsets.fromLTRB(
                                                  kMobile
                                                      ? M.gutter
                                                      : (widget.embedded
                                                          ? 0
                                                          : S.s20),
                                                  S.s6,
                                                  kMobile
                                                      ? M.gutter
                                                      : (widget.embedded
                                                          ? 0
                                                          : S.s20),
                                                  0),
                                              // Keyed by the question set, so a new one
                                              // starts fresh (selection, step, review).
                                              child: ChatCardAccent(
                                                color: agentTintFor(
                                                    _sessionAgentId ??
                                                        'snippet'),
                                                child: QuestionBar(
                                                    key: ValueKey(jsonEncode(
                                                        s!.pendingQuestion!)),
                                                    question:
                                                        s.pendingQuestion!,
                                                    agentName: _meAgentName,
                                                    agentId: _sessionAgentId,
                                                    failed: _failedAnswer !=
                                                            null &&
                                                        _failedAnswer ==
                                                            jsonEncode(s
                                                                .pendingQuestion),
                                                    active:
                                                        widget.acceptDrops &&
                                                            _live &&
                                                            !_parked,
                                                    onSend: _sendDecision),
                                              ),
                                            ),
                                          ))),
                                        // Phone: the notice rides the composer, like the cold one.
                                        if (!widget.readOnly &&
                                            _settled &&
                                            (!kMobile || composerAbsent))
                                          _centerWide(_settledNotice(),
                                              extra: 2 * S.s20),
                                        if (!widget.readOnly && !composerAbsent)
                                          _centerWide(
                                              _inputBar(running,
                                                  top: _connError != null
                                                      ? _deskConnectionNotice()
                                                      : !kMobile
                                                      ? null
                                                      : _settled
                                                          ? _settledNotice(
                                                              inComposer: true)
                                                          : _showsCold(running)
                                                              ? ColdTab(
                                                                  mode:
                                                                      _resumeMode,
                                                                  resumeTokens:
                                                                      (_cold!['resume_tokens']
                                                                              as num?)
                                                                          ?.toInt(),
                                                                  onPick:
                                                                      _onColdPick)
                                                              : null),
                                              extra: 2 * S.s20),
                                      ];
                                      return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (widget.readOnly)
                                              _readOnlyHeader(status),
                                            if (widget.readOnly &&
                                                widget.banner != null)
                                              _centerWide(widget.banner!),
                                            // Lead's mobile top bar has no status line.
                                            // Desktop shows it above the composer instead.
                                            // With a composer the strip sits on it;
                                            // a read-only chat shows it up top.
                                            if (_connError != null &&
                                                widget.readOnly)
                                              _disconnectedBanner(),
                                            Expanded(
                                              // The glass header's frost reaches up behind the status bar.
                                              child: Stack(
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    s == null && _loadFailed
                                                        ? _couldNotLoad()
                                                        : s == null
                                                        ? const ChatSkeleton()
                                                        : report != null
                                                            ? _reportView(
                                                                report)
                                                            : NotificationListener<
                                                                    ScrollNotification>(
                                                                onNotification:
                                                                    _onScroll,
                                                                child: Builder(
                                                                    builder:
                                                                        (context) {
                                                                  final timeline =
                                                                      <Widget>[
                                                                    if (items
                                                                            .isEmpty &&
                                                                        !running &&
                                                                        !widget
                                                                            .readOnly)
                                                                      Padding(
                                                                        padding: EdgeInsets.only(
                                                                            top:
                                                                                S.of(48),
                                                                            bottom: S.s24),
                                                                        child: Column(
                                                                            children: [
                                                                              AgentMochi(_sessionAgentId ?? 'snippet', size: kMobile ? 96 : 120),
                                                                              SizedBox(height: S.of(14)),
                                                                              Text('What are we making?', style: sans(kMobile ? 22 : 26, spacing: -0.4, color: AppColors.fg1)),
                                                                            ]),
                                                                      ),
                                                                    if (_transcriptStart >
                                                                            0 &&
                                                                        items
                                                                            .isNotEmpty)
                                                                      Padding(
                                                                        key: const ValueKey(
                                                                            'load-earlier'),
                                                                        padding:
                                                                            EdgeInsets.only(bottom: S.s12),
                                                                        child:
                                                                            Center(
                                                                          child: _loadingOlderTranscript
                                                                              ? const SizedBox(height: 28, child: Center(child: Spinner(size: 14)))
                                                                              : TextAction('Show earlier messages', icon: 'history', onTap: _loadOlderTranscript),
                                                                        ),
                                                                      ),
                                                                    ...items,
                                                                    // Optimistic bubbles for messages sent but not yet echoed.
                                                                    for (var pi =
                                                                            0;
                                                                        pi <
                                                                            _pending
                                                                                .length;
                                                                        pi++)
                                                                      Opacity(
                                                                          key: ValueKey(
                                                                              'pending-$pi-${_pending[pi].nonce}'),
                                                                          opacity:
                                                                              kMobile ? 0.5 : 1,
                                                                          child: Padding(
                                                                              padding: EdgeInsets.only(top: kMobile ? 0 : kBubbleTurnGap - 5, bottom: S.s12),
                                                                              child: _pendingBubble(_pending[pi].shown))),
                                                                    _LiveStreamRow(
                                                                      key: const ValueKey(
                                                                          'live-stream-row'),
                                                                      message: kMobile
                                                                          ? null
                                                                          : (text) => _deskMessage(
                                                                              text: text,
                                                                              mine: false),
                                                                      frame:
                                                                          _liveFrame,
                                                                      agentId: _me
                                                                              ?.displayAgentId ??
                                                                          'snippet',
                                                                      running:
                                                                          running,
                                                                      dockActive: kMobile
                                                                          ? _view.dock !=
                                                                              null
                                                                          : _view.liveRun !=
                                                                              null,
                                                                      compacting:
                                                                          s.compacting,
                                                                      startedAt:
                                                                          s.turnStartedAt,
                                                                      hasVisibleAction:
                                                                          _turnHasVisibleAction(
                                                                              events),
                                                                      steps: _turnToolCalls(
                                                                          events),
                                                                      compactionDetail:
                                                                          _latestCompactionDetail(
                                                                              events),
                                                                    ),
                                                                  ];
                                                                  Key rowKey(
                                                                          int
                                                                              i) =>
                                                                      timeline[
                                                                              i]
                                                                          .key ??
                                                                      ValueKey(
                                                                          'timeline-$i');
                                                                  // A new row lands at index 0 of the reversed list and shifts
                                                                  // the rest; matching by key keeps them mounted.
                                                                  final rowIndex =
                                                                      <Key,
                                                                          int>{
                                                                    for (var i =
                                                                            0;
                                                                        i <
                                                                            timeline
                                                                                .length;
                                                                        i++)
                                                                      rowKey(i):
                                                                          timeline.length -
                                                                              1 -
                                                                              i,
                                                                  };
                                                                  if (!_rowsSeeded &&
                                                                      timeline.length >
                                                                          1) {
                                                                    _rowsSeeded =
                                                                        true;
                                                                    for (var i =
                                                                            0;
                                                                        i < timeline.length;
                                                                        i++) {
                                                                      _shownRows.add(
                                                                          rowKey(
                                                                              i));
                                                                    }
                                                                  }
                                                                  final list =
                                                                      ScrollConfiguration(
                                                                    behavior: ScrollConfiguration.of(
                                                                            context)
                                                                        .copyWith(
                                                                            scrollbars:
                                                                                false),
                                                                    child:
                                                                        _transcriptList(
                                                                      padding: EdgeInsets.fromLTRB(
          kMobile ? M.gutter : kTranscriptSide,
          _glassHeader
              ? _mobileHeaderTopPad(s)
              : (kMobile ? S.s16 : kTranscriptTop),
          kMobile ? M.gutter : kTranscriptSide,
          _glassHeader
              ? _composerSolidH + (_view.dock != null ? 48 : 0)
              : (kMobile ? S.s24 : kTranscriptEnd)),
      itemCount:
                                                                          timeline
                                                                              .length,
                                                                      findChildIndexCallback:
                                                                          (key) =>
                                                                              rowIndex[key],
                                                                      itemBuilder:
                                                                          (context,
                                                                              index) {
                                                                        final at = timeline.length -
                                                                            1 -
                                                                            index;
                                                                        final child =
                                                                            timeline[at];
                                                                        final key =
                                                                            rowKey(at);
                                                                        final fresh =
                                                                            _rowsSeeded &&
                                                                                _shownRows.add(key);
                                                                        return KeyedSubtree(
                                                                          key:
                                                                              key,
                                                                          child:
                                                                              _centerWide(
                                                                            Align(
                                                                              alignment: Alignment.centerLeft,
                                                                              child: SizedBox(
                                                                                width: double.infinity,
                                                                                child: RowSizeWatch(
                                                                                  onResize: _rowResized,
                                                                                  child: MessageEnter(
                                                                                    animate: fresh && _stickToBottom,
                                                                                    child: RepaintBoundary(child: child),
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                            ),
                                                                          ),
                                                                        );
                                                                      },
                                                                    ),
                                                                  );
                                                                  return _deskHeader
                                                                      // Rows scrolled under the pane edge soften instead of slicing (m7).
                                                                      ? ScrolledTopFadeMask(
                                                                          child:
                                                                              list)
                                                                      : list;
                                                                })),
                                                    if (_glassHeader)
                                                      Positioned(
                                                        left: 0,
                                                        right: 0,
                                                        bottom: 0,
                                                        child: _ReportHeight(
                                                          onHeight: (h) {
                                                            if (mounted &&
                                                                h !=
                                                                    _composerH) {
                                                              setState(() =>
                                                                  _composerH =
                                                                      h);
                                                            }
                                                          },
                                                          // Composer zone: a 24pt fade, then solid ground from 12 above the pill.
                                                          child: Column(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .stretch,
                                                            children: [
                                                              IgnorePointer(
                                                                child:
                                                                    Container(
                                                                  height:
                                                                      _composerFade,
                                                                  decoration:
                                                                      BoxDecoration(
                                                                    gradient:
                                                                        LinearGradient(
                                                                      begin: Alignment
                                                                          .topCenter,
                                                                      end: Alignment
                                                                          .bottomCenter,
                                                                      colors: [
                                                                        _threadGround.withValues(
                                                                            alpha:
                                                                                0),
                                                                        _threadGround,
                                                                      ],
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                              ColoredBox(
                                                                color:
                                                                    _threadGround,
                                                                child: Padding(
                                                                  padding: EdgeInsets.only(
                                                                      top: 12,
                                                                      bottom: composerAbsent
                                                                          ? math.max(
                                                                              26.0,
                                                                              MediaQuery.paddingOf(context).bottom - 8)
                                                                          : 0),
                                                                  child: Column(
                                                                    mainAxisSize:
                                                                        MainAxisSize
                                                                            .min,
                                                                    crossAxisAlignment:
                                                                        CrossAxisAlignment
                                                                            .stretch,
                                                                    children:
                                                                        bottomBars,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                    // Painted over the fade so the controls are never veiled.
                                                    if (_unseenBelow &&
                                                        report == null &&
                                                        s != null)
                                                      Positioned(
                                                        left:
                                                            kMobile ? null : 0,
                                                        right: kMobile ? 16 : 0,
                                                        bottom: 12 +
                                                            (_glassHeader
                                                                ? _composerSolidH
                                                                : 0),
                                                        child:
                                                            _newMessagesPill(),
                                                      ),
                                                    // Sits at the transcript's end, so it leaves with it when
                                                    // scrolled away and the New messages pill takes over.
                                                    if (_glassHeader &&
                                                        _stickToBottom &&
                                                        _view.dock != null &&
                                                        _state?.status ==
                                                            'running')
                                                      Positioned(
                                                        left: 0,
                                                        right: 0,
                                                        bottom:
                                                            _composerSolidH +
                                                                12,
                                                        child: Center(
                                                          child: ActivityDock(
                                                              run: _dockRun!,
                                                              agentId:
                                                                  _me?.displayAgentId ??
                                                                      'snippet',
                                                              onOpen:
                                                                  _openLiveActivity),
                                                        ),
                                                      ),
                                                    if (_glassHeader)
                                                      Positioned(
                                                        top: 0,
                                                        left: 0,
                                                        right: 0,
                                                        child: GlassTopFrame(
                                                          thread: kMobile,
                                                          child: widget
                                                                  .mobileTopBar
                                                                  ?.call(() =>
                                                                      _openActionsDrawer(
                                                                          s)) ??
                                                              _mobileHeader(s),
                                                        ),
                                                      ),
                                                  ]),
                                            ),
                                            if (!_glassHeader) ...bottomBars,
                                          ]);
                                    }),
                                  ),
                                ),
                                if (_railVisible(column.maxWidth))
                                  _sessionRail(s, column: column.maxWidth),
                              ],
                            ))))),
              ),
              if (_deskHeader)
                Positioned.fill(
                  child: LayoutBuilder(
                      builder: (context, column) => _floatingRail(s, column)),
                ),
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: Motion.fast,
                  reverseDuration: Motion.quick,
                  switchInCurve: Motion.enter,
                  switchOutCurve: Motion.reverse,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.025, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: kMobile && _termOpen && _terms.isNotEmpty
                      ? KeyedSubtree(
                          key: const ValueKey('mobile-terminal'),
                          child: _mobileTermTab(),
                        )
                      : const SizedBox(key: ValueKey('mobile-chat')),
                ),
              ),
            ]),
          ))),
    );
    final guardedScaffold = DaemonScope(
      client: widget.client,
      onOpenFile: widget.onOpenFileTab,
      onOpenTools: widget.onOpenToolBatch,
      workspace: _state?.workspace,
      child: EscapeCloses(
          active: () => _railFloats,
          onClose: () => sessionRailFloating.value = false,
          child: scaffold),
    );
    return kMacOS
        ? DropTarget(
            enable: _dropsOn,
            onDragEntered: (_) {
              if (!_dropsOn) return;
              setState(() => _draggingFiles = true);
            },
            onDragExited: (_) {
              if (!_dropsOn) return;
              setState(() => _draggingFiles = false);
            },
            onDragDone: _ingestDroppedFiles,
            child: guardedScaffold,
          )
        : guardedScaffold;
  }
}

class _ReportHeight extends StatefulWidget {
  const _ReportHeight({required this.onHeight, required this.child});
  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_ReportHeight> createState() => _ReportHeightState();
}

class _ReportHeightState extends State<_ReportHeight> {
  final _child = GlobalKey();

  void _report() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _child.currentContext?.size?.height;
      if (mounted && h != null) widget.onHeight(h);
    });
  }

  @override
  Widget build(BuildContext context) {
    _report();
    // A child that resizes on its own setState (a question card moving to a
    // shorter step) never rebuilds this widget, so listen at layout time too.
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _report();
        return true;
      },
      child: SizeChangedLayoutNotifier(key: _child, child: widget.child),
    );
  }
}
