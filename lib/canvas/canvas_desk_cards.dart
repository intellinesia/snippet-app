part of 'canvas_desk.dart';

/// Words written on a card. They outlive it, so closing never loses them.
class CanvasDraft {
  CanvasDraft({this.attachments});
  final ComposerAttachmentController? attachments;
  String text = '';
  String? _fingerprint;
  String? _key;

  bool get hasItems => attachments?.isNotEmpty ?? false;

  List<Map<String, Object?>> get meta => [
        if (attachments case final controller?)
          for (final item in controller.outgoing()) item.toSend(),
      ];

  String keyFor(List<Object?> parts) {
    final fingerprint = jsonEncode(parts);
    if (_fingerprint != fingerprint) {
      _fingerprint = fingerprint;
      _key = 'pin-${DateTime.now().microsecondsSinceEpoch}';
    }
    return _key!;
  }

  bool check(String words) {
    final items = attachments;
    if (items == null || items.isEmpty) return words.isNotEmpty;
    return items.checkMessage(words);
  }

  void sent() {
    _key = _fingerprint = null;
    text = '';
    choice = null;
    attachments?.clear();
  }

  Widget editor(TextEditingController input, {required bool busy}) =>
      switch (attachments) {
        final items? =>
          MessageItemAdd(attachments: items, input: input, busy: busy),
        null => const SizedBox.shrink(),
      };

  /// Set once the Comment or Question switch was used.
  bool? asks;
  int? choice;
}

Widget canvasCommentBody(CanvasComment message, DaemonClient? client,
    {required Widget plain, bool showAuthor = false}) {
  final meta = message.meta;
  if (client == null || meta is! List || meta.isEmpty) return plain;
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    if (showAuthor)
      Text(message.author, style: _text(13, line: 18, strong: true)),
    ChatMessageWithAttachments(
      client: client,
      meta: meta,
      eventId: message.id,
      surface: MessageItemSurface.canvas,
      body: message.text,
      mine: message.byUser,
    ),
  ]);
}

/// A card beside a pin: under it, or under [clear] so that frame stays in view.
class CanvasPinCard extends StatelessWidget {
  const CanvasPinCard(
      {super.key,
      required this.at,
      required this.child,
      this.cardKey,
      this.clear,
      this.width = 340});
  final Key? cardKey;
  final Offset at;
  final Rect? clear;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
        delegate: _ByPin(at, clear, scaledChrome(context, width)),
        child: Container(
          key: cardKey,
          decoration: _raised(),
          child: Material(
            type: MaterialType.transparency,
            child: IgnoreHeldKeys(
              child: SingleChildScrollView(
                // Choices reach 6px past the words around them.
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 12),
                child: child,
              ),
            ),
          ),
        ),
      );
}

class _ByPin extends SingleChildLayoutDelegate {
  const _ByPin(this.at, this.clear, this.width);
  final Offset at;
  final Rect? clear;
  final double width;
  static const _edge = 12.0, _gap = 24.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) {
    final w = math.min(width, math.max(0.0, box.maxWidth - 2 * _edge));
    return BoxConstraints(
        minWidth: w,
        maxWidth: w,
        maxHeight: math.max(0, box.maxHeight - 2 * _edge));
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    double keep(double v, double room) =>
        v.clamp(_edge, math.max(_edge, room - _edge));
    final bottom = size.height - _edge - child.height;
    final under = math.max((clear?.bottom ?? 0) + 28, at.dy + _gap);
    if (clear != null && under <= bottom) {
      return Offset(
          keep(at.dx - child.width / 2, size.width - child.width), under);
    }
    final x = keep(at.dx - 52, size.width - child.width);
    if (at.dy + _gap <= bottom) {
      return Offset(x, math.max(_edge, at.dy + _gap));
    }
    final above = at.dy - _gap - child.height;
    if (above >= _edge) return Offset(x, math.min(above, bottom));
    // No room under or over the pin: beside it.
    final right = at.dx + _gap;
    final left = at.dx - _gap - child.width;
    return Offset(
        keep(
            right + child.width + _edge <= size.width || left < _edge
                ? right
                : left,
            size.width - child.width),
        keep(at.dy - 68, size.height - child.height));
  }

  @override
  bool shouldRelayout(_ByPin old) =>
      old.at != at || old.clear != clear || old.width != width;
}

bool get _typing =>
    primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
    null;

/// Enter in a field sends; Shift Enter starts a new line.
class _EnterSends extends StatelessWidget {
  const _EnterSends(
      {required this.controller, required this.onSend, required this.child});
  final TextEditingController controller;
  final VoidCallback onSend;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          final enter = event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter;
          if (!enter ||
              event is! KeyDownEvent ||
              HardwareKeyboard.instance.isShiftPressed ||
              controller.value.composing.isValid ||
              !_typing) {
            return KeyEventResult.ignored;
          }
          onSend();
          return KeyEventResult.handled;
        },
        child: child,
      );
}

class _CardField extends StatefulWidget {
  const _CardField(
      {required this.hint,
      required this.controller,
      required this.onSend,
      this.onChanged,
      this.focused = false,
      this.enabled = true});
  final bool focused;
  final String hint;
  final TextEditingController controller;
  final VoidCallback onSend;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  State<_CardField> createState() => _CardFieldState();
}

class _CardFieldState extends State<_CardField> with KeyFocusMark {
  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: focusChanged,
        child: Container(
          margin: const EdgeInsets.only(top: 8),
          constraints: BoxConstraints(minHeight: scaledChrome(context, 36)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
              color: Desk.fieldFill, borderRadius: BorderRadius.circular(8)),
          foregroundDecoration: deskFocusRing(keyFocus, 8),
          child: _EnterSends(
            controller: widget.controller,
            onSend: widget.onSend,
            child: _PlainField(
                hint: widget.hint,
                controller: widget.controller,
                onChanged: widget.onChanged,
                size: 13,
                focused: widget.focused,
                enabled: widget.enabled,
                grows: true),
          ),
        ),
      );
}

/// A button that is only its word.
class _Quiet extends StatelessWidget {
  const _Quiet(this.label, {required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: label,
        onTap: onTap,
        radius: 8,
        hoverFill: AppColors.surface3,
        child: Container(
          constraints: BoxConstraints(minHeight: scaledChrome(context, 32)),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Text(label,
              style: _text(13.5, strong: true, color: AppColors.fg2)),
        ),
      );
}

class _CardFooter extends StatelessWidget {
  const _CardFooter({this.start = const [], this.end = const []});
  final List<Widget> start, end;

  @override
  Widget build(BuildContext context) {
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: end);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 32)),
        child: largeDesktopText(context)
            ? Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [...start, ...end])
            : Row(children: [
                Expanded(
                    // Lines a quiet button's word up with the card's text.
                    child: Transform.translate(
                        offset: Offset(start.firstOrNull is _Quiet ? -6 : 0, 0),
                        child: Row(children: start))),
                const SizedBox(width: 8),
                buttons,
              ]),
      ),
    );
  }
}

Widget _failed(String text) => Flexible(
      child: Semantics(
        liveRegion: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('alert-triangle', size: 14, color: AppColors.danger),
          const SizedBox(width: 7),
          Flexible(child: Text(text, style: _text(13, line: 18))),
        ]),
      ),
    );

Widget get _spin => Spinner(size: 13, color: AppColors.fg2);

/// Comment or question: arrows change it, Tab leaves it.
class _KindSwitch extends StatefulWidget {
  const _KindSwitch({required this.asks, required this.onChanged});
  final bool asks;
  final ValueChanged<bool>? onChanged;

  @override
  State<_KindSwitch> createState() => _KindSwitchState();
}

class _KindSwitchState extends State<_KindSwitch> with KeyFocusMark {
  Widget _side(String label, bool asks) {
    final on = widget.asks == asks;
    final change = widget.onChanged;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      label: label,
      onTap: change == null ? null : () => change(asks),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: change == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: change == null ? null : () => change(asks),
          child: Container(
            constraints: BoxConstraints(minHeight: scaledChrome(context, 28)),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
                color: on ? Desk.selectedFill : null,
                borderRadius: BorderRadius.circular(7)),
            foregroundDecoration: deskFocusRing(keyFocus && on, 7),
            child: Text(label,
                style: _text(13,
                    strong: on, color: on ? Desk.onSelected : AppColors.fg2)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: widget.onChanged != null,
        onFocusChange: focusChanged,
        onKeyEvent: (_, event) {
          final asks = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => false,
            LogicalKeyboardKey.arrowRight => true,
            _ => null,
          };
          if (asks == null || event is KeyUpEvent) {
            return KeyEventResult.ignored;
          }
          widget.onChanged?.call(asks);
          return KeyEventResult.handled;
        },
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
              color: Desk.fieldFill, borderRadius: BorderRadius.circular(9)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _side('Comment', false),
            _side('Question', true),
          ]),
        ),
      );
}

/// Words for a new pin.
class CanvasComposer extends StatefulWidget {
  const CanvasComposer(
      {super.key,
      required this.draft,
      required this.onSubmit,
      required this.onKind});
  final CanvasDraft draft;

  /// False keeps what was typed.
  final Future<bool> Function(String text, bool asks) onSubmit;

  /// The pin's own mark follows the switch.
  final ValueChanged<bool> onKind;

  @override
  State<CanvasComposer> createState() => _CanvasComposerState();
}

class _CanvasComposerState extends State<CanvasComposer> {
  late final _text = MessageItemInput(text: widget.draft.text);
  ApprovalSend _state = ApprovalSend.ready;

  bool get _asks => widget.draft.asks ?? readsAsQuestion(_text.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (_state == ApprovalSend.sending || !widget.draft.check(text)) return;
    setState(() => _state = ApprovalSend.sending);
    final sent = await widget.onSubmit(text, _asks);
    if (!mounted || sent) return;
    setState(() => _state = ApprovalSend.failedApprove);
  }

  @override
  Widget build(BuildContext context) {
    final sending = _state == ApprovalSend.sending;
    final failed = _state == ApprovalSend.failedApprove;
    final empty = _text.text.trim().isEmpty && !widget.draft.hasItems;
    return _inset(Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 2),
        _EnterSends(
          controller: _text,
          onSend: _send,
          child: _PlainField(
              hint: 'Comment or ask a question',
              controller: _text,
              size: 15,
              lines: 2,
              enabled: !sending,
              onChanged: (v) {
                widget.draft.text = v;
                setState(() => _state = ApprovalSend.ready);
                widget.onKind(_asks);
              }),
        ),
        widget.draft.editor(_text, busy: sending),
        if (failed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              _failed("Couldn't send. Your words are still here.")
            ]),
          ),
        _CardFooter(start: [
          _KindSwitch(
              asks: _asks,
              onChanged: sending
                  ? null
                  : (asks) {
                      setState(() => widget.draft.asks = asks);
                      widget.onKind(asks);
                    }),
        ], end: [
          DeskButton(failed ? 'Retry' : _asks ? 'Ask' : 'Add',
              primary: true,
              leading: sending ? _spin : null,
              onTap: sending || empty ? null : _send),
        ]),
      ],
    ));
  }
}

class _CardHead extends StatelessWidget {
  const _CardHead({required this.state, required this.note, required this.onClose});
  final Widget state;
  final String? note;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minHeight: scaledChrome(context, 24)),
        child: Row(children: [
          Expanded(child: state),
          if (note != null) ...[
            const SizedBox(width: 8),
            Text(note!, style: _text(12, line: 16, color: AppColors.fg3)),
          ],
          const SizedBox(width: 8),
          Transform.translate(
            offset: const Offset(4, 0),
            child: ReaderPressable(
              label: 'Close',
              onTap: onClose,
              radius: 7,
              hoverFill: AppColors.surface3,
              child: SizedBox.square(
                dimension: 24,
                child: Center(
                    child:
                        AppIcon('x', size: 14, color: AppColors.fg2)),
              ),
            ),
          ),
        ]),
      );
}

String? _age(DateTime? at) =>
    at == null ? null : relativeTime(at.millisecondsSinceEpoch ~/ 1000);

Widget _question(String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(text, style: _text(15, line: 22, strong: true)),
    );

/// The answer an agent is waiting for.
class CanvasAnswerCard extends StatefulWidget {
  const CanvasAnswerCard(
      {super.key,
      required this.thread,
      required this.draft,
      required this.place,
      required this.onAnswer,
      required this.onChoice,
      required this.onClose,
      this.takeFocus = false});
  final CanvasThread thread;
  final CanvasDraft draft;

  /// "1 of 2", or null when it is the only one.
  final String? place;
  final Future<bool> Function(String text) onAnswer;
  final ValueChanged<CanvasChoice> onChoice;
  final VoidCallback onClose;
  final bool takeFocus;

  @override
  State<CanvasAnswerCard> createState() => _CanvasAnswerCardState();
}

class _CanvasAnswerCardState extends State<CanvasAnswerCard> {
  late final _own = MessageItemInput(text: widget.draft.text);
  ApprovalSend _state = ApprovalSend.ready;
  String _last = '';

  List<CanvasChoice> get _choices => widget.thread.pin.options;
  bool get _sending => _state == ApprovalSend.sending;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  String _said(int i) => '${_letter(i)}. ${_choices[i].label}';

  String? get _answer {
    final own = _own.text.trim();
    if (own.isNotEmpty) return own;
    if (widget.draft.choice == null && widget.draft.hasItems) return '';
    final at = widget.draft.choice;
    return at == null || at >= _choices.length ? null : _said(at);
  }

  Future<void> _send(String? text) async {
    if (text == null || _sending || !widget.draft.check(text)) return;
    _last = text;
    setState(() => _state = ApprovalSend.sending);
    final sent = await widget.onAnswer(text);
    if (!mounted || sent) return;
    setState(() => _state = ApprovalSend.failedApprove);
  }

  void _pick(int i) {
    if (_sending) return;
    _own.clear();
    widget.draft
      ..text = ''
      ..choice = i;
    setState(() => _state = ApprovalSend.ready);
    widget.onChoice(_choices[i]);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final failed = _state == ApprovalSend.failedApprove;
    final pick = _choices.indexWhere((c) => c.recommended);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _inset(_CardHead(
            state: const NeedsMark('Needs your answer'),
            note: widget.place ?? _age(t.last.at),
            onClose: widget.onClose)),
        _inset(canvasCommentBody(t.opener, widget.draft.attachments?.client,
            plain: _question(t.opener.text))),
        if (t.messages.length > 1)
          _inset(
              _Messages(t.messages.skip(1), widget.draft.attachments?.client)),
        if (_choices.isNotEmpty) ...[
          const SizedBox(height: 6),
          _Choices(
            choices: _choices,
            picked: widget.draft.choice,
            author: t.opener.author,
            autofocus: widget.takeFocus && widget.draft.text.isEmpty,
            onPick: _pick,
            onSend: () => _send(_answer),
          ),
        ],
        _inset(_CardField(
            hint: _choices.isEmpty
                ? 'Write your answer'
                : 'Or write your own answer',
            controller: _own,
            focused: widget.takeFocus &&
                (_choices.isEmpty || widget.draft.text.isNotEmpty),
            enabled: !_sending,
            onSend: () => _send(_answer),
            onChanged: (v) {
              widget.draft.text = v;
              if (v.trim().isNotEmpty) widget.draft.choice = null;
              setState(() => _state = ApprovalSend.ready);
            })),
        _inset(widget.draft.editor(_own, busy: _sending)),
        _inset(_CardFooter(start: [
          if (failed)
            _failed("Couldn't send your answer")
          else if (!_sending)
            _Quiet('Let ${t.opener.author} decide',
                onTap: () => _send(pick < 0 ? 'You decide.' : _said(pick))),
        ], end: [
          DeskButton(failed ? 'Retry' : 'Send',
              primary: true,
              leading: _sending ? _spin : null,
              onTap: _sending || (!failed && _answer == null)
                  ? null
                  : () => _send(failed ? _last : _answer)),
        ])),
      ],
    );
  }
}

Widget _inset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6), child: child);

String _letter(int i) => String.fromCharCode(65 + i % 26);

class _Choices extends StatefulWidget {
  const _Choices(
      {required this.choices,
      required this.picked,
      required this.author,
      required this.autofocus,
      required this.onPick,
      required this.onSend});
  final List<CanvasChoice> choices;
  final int? picked;
  final String author;
  final bool autofocus;
  final ValueChanged<int> onPick;
  final VoidCallback onSend;

  @override
  State<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends State<_Choices> with KeyFocusMark {
  final _focus = FocusNode();
  int? _hover;

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) _focusNow(this, _focus);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final at = widget.picked;
    final n = widget.choices.length;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        widget.onPick(at == null ? 0 : (at + 1) % n);
      case LogicalKeyboardKey.arrowUp:
        widget.onPick(at == null ? n - 1 : (at - 1 + n) % n);
      case LogicalKeyboardKey.space:
        if (at == null) widget.onPick(0);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        widget.onSend();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _row(int i) {
    final c = widget.choices[i];
    final on = widget.picked == i;
    final pick = c.recommended ? "${widget.author}'s pick" : null;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      label: [
        '${_letter(i)}. ${c.label}',
        if (c.detail.isNotEmpty) c.detail,
        if (pick != null) pick,
      ].join(', '),
      onTap: () => widget.onPick(i),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = i),
        onExit: (_) => setState(() => _hover = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onPick(i),
          child: Container(
            margin: const EdgeInsets.only(top: 1),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
                color: on
                    ? Desk.selectedFill
                    : _hover == i
                        ? AppColors.surface3
                        : null,
                borderRadius: BorderRadius.circular(8)),
            foregroundDecoration: deskFocusRing(
                keyFocus && (widget.picked ?? 0) == i, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 16,
                height: 16,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: on ? AppColors.fg1 : Desk.switchOutline,
                        width: on ? 5 : 1.5)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text('${_letter(i)}. ${c.label}',
                                  style: _text(13, line: 18, strong: true)),
                            ),
                            if (pick != null) ...[
                              const SizedBox(width: 8),
                              Text(pick,
                                  style: _text(12,
                                      line: 18,
                                      color:
                                          on ? AppColors.fg1 : AppColors.fg2)),
                            ],
                          ]),
                      if (c.detail.isNotEmpty)
                        Text(c.detail,
                            style: _text(13,
                                line: 18,
                                color: on ? AppColors.fg1 : AppColors.fg2)),
                    ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _focus,
        onFocusChange: focusChanged,
        onKeyEvent: _key,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < widget.choices.length; i++) _row(i),
            ]),
      );
}

/// What was said after the first message.
class _Messages extends StatelessWidget {
  const _Messages(this.messages, this.client);
  final DaemonClient? client;
  final Iterable<CanvasComment> messages;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final m in messages)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(
                  border: Border(
                      left: BorderSide(color: AppColors.border2, width: 2))),
              child: canvasCommentBody(m, client,
                  showAuthor: true,
                  plain: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: '${m.author}: ',
                        style: _text(13, line: 18, strong: true)),
                    TextSpan(
                        text: m.byUser && m.text.startsWith('You: ')
                            ? m.text.substring(5)
                            : m.text),
                  ], style: _text(13, line: 18)))),
            ),
        ],
      );
}

/// Any other thread: what was said, and what can be done next.
class CanvasThreadCard extends StatefulWidget {
  const CanvasThreadCard(
      {super.key,
      required this.thread,
      required this.draft,
      required this.onReply,
      required this.onEdit,
      required this.onToggleResolve,
      required this.onClose,
      this.onChange,
      this.onNext});
  final CanvasThread thread;
  final CanvasDraft draft;
  final Future<bool> Function(String text) onReply;
  final Future<bool> Function(String text) onEdit;
  final Future<bool> Function() onToggleResolve;
  final VoidCallback onClose;

  /// Answer again; set on a question you answered.
  final VoidCallback? onChange;

  /// Another question is waiting.
  final VoidCallback? onNext;

  @override
  State<CanvasThreadCard> createState() => _CanvasThreadCardState();
}

class _CanvasThreadCardState extends State<CanvasThreadCard> {
  late final _reply = MessageItemInput(text: widget.draft.text);
  TextEditingController? _edit;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _reply.dispose();
    _edit?.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<bool> Function() act, String failed) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await act();
    if (mounted) {
      setState(() {
        _busy = false;
        _error = ok ? null : failed;
      });
    }
    return ok;
  }

  Future<void> _sendReply() async {
    final text = _reply.text.trim();
    if (_busy || !widget.draft.check(text)) return;
    if (!await _run(() => widget.onReply(text), "Couldn't send your reply")) {
      return;
    }
    widget.draft.text = '';
    if (mounted) setState(_reply.clear);
  }

  Future<void> _saveEdit() async {
    final edit = _edit;
    final text = edit?.text.trim() ?? '';
    if (edit == null || text.isEmpty) return;
    if (await _run(() => widget.onEdit(text), "Couldn't save your change") &&
        mounted) {
      setState(() => _edit = null);
      edit.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final resolved = t.pin.isResolved;
    final edit = _edit;
    final canEdit = t.mine && t.messages.length == 1 && !resolved;
    // A question in flight is not talked over; everything else takes a reply.
    final replies = !resolved && !t.answeredByYou && !t.waiting;
    final typed = _reply.text.trim().isNotEmpty || widget.draft.hasItems;
    return _inset(Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CardHead(
          state: Row(children: [
            if (resolved || t.answeredByYou) ...[
              AppIcon('check', size: 14, color: AppColors.fg3),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(t.state,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(12, line: 16, color: AppColors.fg3)),
            ),
          ]),
          note: _age(t.last.at),
          onClose: widget.onClose,
        ),
        if (edit != null)
          _EnterSends(
            controller: edit,
            onSend: _saveEdit,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _PlainField(
                  hint: 'Write a note',
                  controller: edit,
                  size: 15,
                  lines: 2,
                  enabled: !_busy,
                  onChanged: (_) => setState(() => _error = null)),
            ),
          )
        else ...[
          canvasCommentBody(t.opener, widget.draft.attachments?.client,
              plain: _question(t.opener.text)),
          if (t.messages.length > 1)
            _Messages(t.messages.skip(1), widget.draft.attachments?.client),
          if (replies)
            _CardField(
                hint: 'Reply',
                controller: _reply,
                enabled: !_busy,
                onSend: _sendReply,
                onChanged: (v) {
                  widget.draft.text = v;
                  setState(() => _error = null);
                }),
          if (replies) widget.draft.editor(_reply, busy: _busy),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [_failed(_error!)]),
          ),
        if (edit != null)
          _CardFooter(end: [
            DeskButton('Cancel',
                onTap: _busy
                    ? null
                    : () {
                        setState(() => _edit = null);
                        edit.dispose();
                      }),
            DeskButton('Save',
                primary: true,
                leading: _busy ? _spin : null,
                onTap: _busy || edit.text.trim().isEmpty ? null : _saveEdit),
          ])
        else
          _CardFooter(start: [
            if (widget.onChange != null)
              _Quiet('Change answer', onTap: widget.onChange)
            else if (canEdit)
              _Quiet('Edit',
                  onTap: _busy
                      ? null
                      : () => setState(() => _edit =
                          TextEditingController(text: t.opener.text))),
          ], end: [
            if (replies && typed)
              DeskButton('Reply',
                  primary: true,
                  leading: _busy ? _spin : null,
                  onTap: _busy ? null : _sendReply)
            else if (widget.onNext != null)
              DeskButton('Next question', onTap: widget.onNext)
            else
              DeskButton(resolved ? 'Reopen' : 'Resolve',
                  onTap: _busy
                      ? null
                      : () => _run(widget.onToggleResolve,
                          resolved ? "Couldn't reopen" : "Couldn't resolve")),
          ]),
      ],
    ));
  }
}
