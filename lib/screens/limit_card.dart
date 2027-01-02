import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../chat/ask_kit.dart';
import '../chat/state_card.dart';
import '../desk_tokens.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import 'routing_screen.dart' show limitLabel;

class LimitCard extends StatefulWidget {
  const LimitCard({
    super.key,
    required this.client,
    required this.session,
    required this.profile,
    required this.resetsAt,
    required this.options,
    required this.settled,
  });

  final DaemonClient client;
  final String session;
  final String profile;
  final int resetsAt;
  final List<String> options;
  final bool settled;

  @override
  State<LimitCard> createState() => _LimitCardState();
}

class _LimitCardState extends State<LimitCard> {
  String? _busy;

  Future<void> _act(String action, {String? profile}) async {
    setState(() => _busy = action);
    try {
      await widget.client
          .resolveLimit(widget.session, action, profile: profile);
    } catch (e) {
      if (mounted) toast(context, "Couldn't do that: ${thrownText(e)}", danger: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _pickProfile() async {
    final p = await showAppMenu<String>(
      context,
      title: 'Switch profile',
      items: [
        for (final o in widget.options)
          appMenuItem(value: o, label: o, icon: 'cpu'),
      ],
    );
    if (p != null && mounted) _act('switch', profile: p);
  }

  static String _in(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return h > 0 ? '${h}h ${m}m' : '${m}m';
  }

  // The countdown stays true while the card is open.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && widget.resetsAt > 0) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final has = widget.resetsAt > 0;
    final reset = has ? limitLabel(widget.resetsAt) : null;
    if (widget.settled) {
      return NoteLine(
          reset == null
              ? '${widget.profile} hit its usage limit. Handled.'
              : '${widget.profile} hit its usage limit. Resets at $reset.',
          icon: 'clock');
    }
    final left = has
        ? DateTime.fromMillisecondsSinceEpoch(widget.resetsAt * 1000)
            .difference(DateTime.now())
        : Duration.zero;
    final passed = has && left.inMinutes < 1;
    final one = widget.options.length == 1;
    final busy = _busy != null;
    final switchLabel = _busy == 'switch'
        ? 'Switching...'
        : one
            ? 'Continue on ${widget.options.first}'
            : 'Switch profile';
    // Once the reset time has passed there is nothing to wait for: the same
    // call tries the same model again, a minute on.
    final waitLabel = _busy == 'wait'
        ? (passed ? 'Trying again...' : 'Waiting...')
        : passed
            ? 'Try ${widget.profile} again'
            : 'Wait for reset';
    VoidCallback? onSwitch() => busy
        ? null
        : (one ? () => _act('switch', profile: widget.options.first) : _pickProfile);
    VoidCallback? onWait() => busy ? null : () => _act('wait');
    // One line says whose limit and when it ends; the countdown is quiet.
    final title = !has
        ? '${widget.profile} is at its usage limit'
        : passed
            ? '${widget.profile} should be past its usage limit now'
            : '${widget.profile} is at its usage limit until $reset';
    final countdown = has && !passed ? 'in ${_in(left)}' : null;
    if (!kMobile) {
      return _DeskLimitCard(
        key: const ValueKey('limit-card'),
        needsYou: widget.options.isNotEmpty,
        title: title,
        countdown: countdown,
        actions: [
          AskButton(waitLabel,
              busy: _busy == 'wait',
              // With nothing to switch to, waiting is the way on.
              variant: widget.options.isEmpty
                  ? AskButtonVariant.primary
                  : AskButtonVariant.secondary,
              onTap: onWait()),
          if (widget.options.isNotEmpty)
            AskButton(switchLabel,
                variant: AskButtonVariant.primary,
                busy: _busy == 'switch',
                onTap: onSwitch()),
        ],
      );
    }
    return _PhoneLimitCard(
      key: const ValueKey('limit-card'),
      profile: widget.profile,
      reset: reset,
      countdown: countdown,
      passed: passed,
      switchLabel: one ? 'Use ${widget.options.first}' : 'Switch profile',
      switchBusy: _busy == 'switch',
      onSwitch: widget.options.isEmpty ? null : onSwitch(),
      waitLabel: passed ? 'Try again' : 'Wait',
      waitBusy: _busy == 'wait',
      onWait: onWait(),
    );
  }
}

/// The phone card, on the composer's surface and corners: its words say whose
/// limit and when it ends, and its buttons are the phone's 48 dp targets with
/// the main one filled.
class _PhoneLimitCard extends StatelessWidget {
  const _PhoneLimitCard({
    super.key,
    required this.profile,
    required this.reset,
    required this.countdown,
    required this.passed,
    required this.switchLabel,
    required this.switchBusy,
    required this.onSwitch,
    required this.waitLabel,
    required this.waitBusy,
    required this.onWait,
  });

  final String profile;
  final String? reset;
  final String? countdown;
  final bool passed;
  final String switchLabel;
  final bool switchBusy;
  final VoidCallback? onSwitch;
  final String waitLabel;
  final bool waitBusy;
  final VoidCallback? onWait;

  bool get _canSwitch => onSwitch != null || switchBusy;

  String? get _under => passed
      ? 'It reset at $reset.'
      : reset == null
          ? 'It resets later.'
          : countdown == null
              ? 'Resets at $reset.'
              : 'Resets at $reset, $countdown.';

  Widget _glyph() => AppIcon('clock', size: 18, color: AppColors.run);

  @override
  Widget build(BuildContext context) {
    return Container(
      // The composer's own fill, hairline and corners, so the two read as
      // one family.
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border2, width: 1),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: _twoButtons(),
    );
  }

  Widget _words() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sans(15, height: 21 / 15, color: AppColors.fg1)),
          if (_under != null)
            Text(_under!,
                style: sans(13, height: 18 / 13, color: AppColors.fg3)),
        ],
      );

  String get _title => passed
      ? "$profile's usage limit should be over"
      : '$profile hit its usage limit';

  // The words, then the two buttons across the card.
  Widget _twoButtons() => Padding(
        padding: const EdgeInsets.only(right: 12, top: 10, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: _glyph()),
              const SizedBox(width: 12),
              Expanded(child: _words()),
            ]),
            const SizedBox(height: 8),
            // The main button gets the longer share, so a profile's name fits.
            Row(children: [
              Expanded(
                  flex: _canSwitch ? 2 : 1,
                  child: _PhoneLimitButton(waitLabel,
                      primary: !_canSwitch,
                      busy: waitBusy,
                      onTap: onWait,
                      wide: true)),
              if (_canSwitch) ...[
                const SizedBox(width: 8),
                Expanded(
                    flex: 3,
                    child: _PhoneLimitButton(switchLabel,
                        primary: true,
                        busy: switchBusy,
                        onTap: onSwitch,
                        wide: true)),
              ],
            ]),
          ],
        ),
      );
}

/// A 48 dp target around a 40 dp pill, filled for the main action.
class _PhoneLimitButton extends StatelessWidget {
  const _PhoneLimitButton(this.label,
      {required this.primary,
      required this.busy,
      required this.onTap,
      this.wide = false});
  final String label;

  /// Across the room it is given.
  final bool wide;
  final bool primary;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final fill = primary ? AppColors.fg1 : AppColors.surface3;
    final ink = primary ? AppColors.bg : AppColors.fg1;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        child: Center(
          child: Material(
            color: enabled || busy ? fill : fill.withValues(alpha: 0.5),
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onTap : null,
              child: SizedBox(
                height: 40,
                width: wide ? double.infinity : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (busy) ...[
                          Spinner(size: 13, color: ink),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sans(14.5,
                                  weight: FontWeight.w500, color: ink)),
                        ),
                      ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop: one compact card the width of the composer, in the fill every
/// ask uses. Its line and the buttons share a row when there is room; on a
/// narrow window the buttons go under it, at the right.
class _DeskLimitCard extends StatelessWidget {
  const _DeskLimitCard(
      {super.key,
      required this.title,
      this.countdown,
      required this.actions,
      this.needsYou = true});
  final String title;

  /// Amber only when there is a choice to make; waiting alone stays neutral.
  final bool needsYou;
  final String? countdown;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final line = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: AppIcon('clock',
            key: ValueKey(needsYou ? 'limit-needs-you' : 'limit-neutral'),
            size: 15,
            color: needsYou ? Desk.needsLabel : AppColors.fg2),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: title,
                style: sans(13.5,
                    height: 19 / 13.5,
                    weight: FontWeight.w500,
                    color: AppColors.fg1)),
            if (countdown != null)
              TextSpan(
                  text: '  $countdown',
                  style: sans(13, height: 19 / 13, color: AppColors.fg3)),
          ]),
        ),
      ),
    ]);
    final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Flexible(child: actions[i]),
      ],
    ]);
    return Container(
      decoration: BoxDecoration(
        color: Desk.askFill,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: LayoutBuilder(builder: (context, box) {
        if (box.maxWidth >= 600) {
          return Row(children: [
            Expanded(child: line),
            const SizedBox(width: 12),
            ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55),
                child: buttons),
          ]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
                padding: const EdgeInsets.only(top: 1, right: 4),
                child: line),
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerRight, child: buttons),
          ],
        );
      }),
    );
  }
}
