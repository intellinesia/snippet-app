import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/phone_heads_up.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/vault_approval_sheet.dart';

const _command = 'cd ~/films/rag-poisoning && \\\n'
    'python production/v2/takes.py --scene v01 \\\n'
    '  --voice rime --model gemini-2.5-pro \\\n'
    '  --out renders/v01 --takes 3 \\\n'
    '  --log logs/v01.jsonl';

// Names only: these tests never carry a secret value.
Map<String, dynamic> _vault({String command = _command}) => {
      'kind': 'waiting',
      'title': 'RAG poisoning demo film',
      'agent_id': 'snippet',
      'session': 's1',
      'attention': {
        'type': 'approval',
        'tool': 'bash',
        'text': 'lane «takes» · uses vault secret(s) '
            '[GEMINI_API_KEY, RIME_API_KEY] — python production/v2/takes.py',
        'command': command,
      },
    };

Map<String, dynamic> _plain() => {
      'kind': 'waiting',
      'title': 'Duke | Lear Engineer',
      'body': 'Run the migration on the staging database?',
      'agent_id': 'snippet',
      'session': 's1',
      'attention': {'type': 'approval'},
    };

class _Sent {
  final actions = <QuickAction>[];
  bool ok = true;
  Future<bool> call(Map<String, dynamic> _, QuickAction a) async {
    actions.add(a);
    return ok;
  }
}

Future<void> _pumpBanner(WidgetTester t, Map<String, dynamic> p,
    {VoidCallback? onReview, VoidCallback? onOpen, _Sent? sent}) async {
  await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: Align(
              alignment: Alignment.topCenter,
              child: PhoneHeadsUp(
                payload: p,
                more: 0,
                onOpen: onOpen ?? () {},
                onDismiss: () {},
                onHold: (_) {},
                onReview: onReview,
                send: (sent ?? _Sent()).call,
              )))));
}

/// Opens the sheet from a button, as the banner's Review does.
Future<List<VaultDecision?>> _openSheet(WidgetTester t, _Sent sent,
    {Map<String, dynamic>? payload,
    VoidCallback? onOpenSession,
    bool screenReader = false,
    double scale = 1,
    Future<bool> Function(Map<String, dynamic>, QuickAction)?
        sendOverride}) async {
  final results = <VaultDecision?>[];
  t.view.physicalSize = const Size(393, 852);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(resetToastsForTest);
  final p = payload ?? _vault();
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
            accessibleNavigation: screenReader,
            textScaler: TextScaler.linear(scale)),
        child: w!),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => results.add(await showVaultApprovalSheet(
                context,
                payload: p,
                approval: vaultApprovalOf(p)!,
                send: sendOverride ?? sent.call,
                onOpenSession: onOpenSession)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('Vault review explains a flagged request without answering it', (t) async {
    final sent = _Sent(), payload = _vault();
    const reason = 'The classifier flagged a possible risk. Review the request.';
    (payload['attention'] as Map)['reason'] = reason;
    await _openSheet(t,sent,payload:payload);
    expect(find.text(reason),findsOneWidget);
    expect(find.text('Allow once'),findsOneWidget);
    expect(sent.actions,isEmpty);
  });
  Future<void> grow(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('heads-up-pill')));
    await t.pumpAndSettle();
  }

  group('banner', () {
    testWidgets('a vault request only announces, with one 44 Review',
        (t) async {
      var reviewed = 0, opened = 0;
      final sent = _Sent();
      await _pumpBanner(t, _vault(),
          onReview: () => reviewed++, onOpen: () => opened++, sent: sent);
      // The pill names the kind; a tap grows it into the card.
      expect(find.textContaining('Vault approval', findRichText: true),
          findsOneWidget);
      await grow(t);
      expect(find.text('Vault approval'), findsOneWidget);
      expect(
          find.text('RAG poisoning demo film wants 2 secrets'), findsOneWidget);
      // No way to release from the banner.
      expect(find.text('Go ahead'), findsNothing);
      expect(find.text('Not yet'), findsNothing);
      expect(find.text('Allow once'), findsNothing);
      final review = find.byKey(const ValueKey('heads-up-review'));
      expect(t.getSize(review).height, 44);
      await t.tap(review);
      await t.tap(find.text('Vault approval'));
      expect(reviewed, 2);
      expect(opened, 0);
      expect(sent.actions, isEmpty);
    });

    testWidgets('screen reader hears kind, who and one Review button',
        (t) async {
      final handle = t.ensureSemantics();
      await _pumpBanner(t, _vault(), onReview: () {});
      expect(
          find.bySemanticsLabel(
              RegExp(r'^Vault approval, RAG poisoning demo film wants 2')),
          findsOneWidget);
      await grow(t);
      expect(
          t.getSemantics(find.byKey(const ValueKey('heads-up-review'))),
          matchesSemantics(
              label: 'Review vault request',
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true));
      handle.dispose();
    });

    testWidgets('200% text stacks Review under whole words', (t) async {
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          builder: (c, w) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: w!),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topCenter,
                  child: PhoneHeadsUp(
                    payload: _vault(),
                    more: 0,
                    onOpen: () {},
                    onDismiss: () {},
                    onHold: (_) {},
                    onReview: () {},
                  )))));
      await grow(t);
      for (final text in [
        'Vault approval',
        'RAG poisoning demo film wants 2 secrets'
      ]) {
        expect(
            t.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines,
            isFalse,
            reason: text);
      }
      final review = t.getRect(find.byKey(const ValueKey('heads-up-review')));
      final line =
          t.getRect(find.text('RAG poisoning demo film wants 2 secrets'));
      expect(review.top, greaterThan(line.bottom));
      expect(review.height, 44);
    });

    testWidgets('other approvals keep their in-place actions', (t) async {
      final sent = _Sent();
      await _pumpBanner(t, _plain(), sent: sent);
      expect(find.text('Review'), findsNothing);
      expect(find.text('Vault approval'), findsNothing);
      await grow(t);
      await t.tap(find.text('Go ahead'));
      await t.pump(const Duration(milliseconds: 100));
      expect(sent.actions.single, isA<QuickApprove>());
      await t.pump(const Duration(seconds: 5));
    });
  });

  group('sheet', () {
    testWidgets('shows kind, names, lane, tool and the whole command',
        (t) async {
      await _openSheet(t, _Sent());
      expect(find.text('Vault approval'), findsOneWidget);
      expect(
          find.text('RAG poisoning demo film wants 2 secrets'), findsOneWidget);
      for (final name in ['GEMINI_API_KEY', 'RIME_API_KEY']) {
        expect(find.text(name), findsOneWidget);
        expect(t.getSize(find.byKey(ValueKey('vault-secret-$name'))).height,
            greaterThanOrEqualTo(48));
      }
      expect(find.text('this call'), findsNWidgets(2));
      expect(find.text('takes'), findsOneWidget);
      expect(find.text('bash'), findsOneWidget);
      expect(
          find.text('Values are injected for this call only and redacted '
              'from output.'),
          findsOneWidget);
      // Every line of the command is drawn; nothing is ellipsized.
      final command = find.descendant(
          of: find.byKey(const ValueKey('vault-command')),
          matching: find.text(_command));
      expect(command, findsOneWidget);
      final paragraph = t.renderObject<RenderParagraph>(command);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.maxLines, isNull);
    });

    testWidgets('a long command scrolls in full above pinned actions',
        (t) async {
      final long = List.generate(
              30, (i) => 'python step_$i.py --input data/$i --out out/$i \\')
          .join('\n');
      await _openSheet(t, _Sent(), payload: _vault(command: long));
      final allow = find.byKey(const ValueKey('vault-allow'));
      expect(t.getRect(allow).bottom, lessThanOrEqualTo(852));
      expect(find.text(long), findsOneWidget);
      await t.drag(find.byKey(const ValueKey('vault-sheet-scroll')),
          const Offset(0, -2000));
      await t.pumpAndSettle();
      expect(
          find.text('Values are injected for this call only and redacted '
              'from output.'),
          findsOneWidget);
      expect(t.getRect(allow).bottom, lessThanOrEqualTo(852));
      expect(t.takeException(), isNull);
    });

    testWidgets('Allow once over Deny, stacked full width at 44', (t) async {
      final handle = t.ensureSemantics();
      await _openSheet(t, _Sent());
      final allow = t.getRect(find.byKey(const ValueKey('vault-allow')));
      final deny = t.getRect(find.byKey(const ValueKey('vault-deny')));
      expect(allow.height, 44);
      expect(deny.height, 44);
      expect(allow.width, deny.width);
      expect(allow.width, greaterThan(393 - 48));
      expect(allow.bottom, lessThan(deny.top));
      expect(
          t.getSemantics(find.byKey(const ValueKey('vault-allow'))),
          matchesSemantics(
              label: 'Allow once: release GEMINI_API_KEY and RIME_API_KEY '
                  'to this command',
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true));
      expect(
          t.getSemantics(find.byKey(const ValueKey('vault-deny'))),
          matchesSemantics(
              label: 'Deny: release nothing',
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true));
      handle.dispose();
    });

    testWidgets('Allow once confirms in the sheet, then closes after 2 s',
        (t) async {
      final sent = _Sent();
      var opened = 0;
      final results = await _openSheet(t, sent, onOpenSession: () => opened++);
      await t.tap(find.text('Allow once'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(sent.actions.single, isA<QuickApprove>());
      expect(find.text('Allowed once'), findsOneWidget);
      expect(
          find.bySemanticsLabel('GEMINI_API_KEY and RIME_API_KEY were '
              'released to this command only.'),
          findsOneWidget);
      expect(
          find.text('Running in lane takes · closes in 2 s'), findsOneWidget);
      expect(find.text('Open session'), findsOneWidget);
      expect(find.text('Allow once'), findsNothing);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.text('Allowed once'), findsNothing);
      expect(results.single, VaultDecision.allowed);
      expect(opened, 0);
    });

    testWidgets('Open session from the confirmation', (t) async {
      var opened = 0;
      await _openSheet(t, _Sent(), onOpenSession: () => opened++);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('Open session'));
      await t.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('Allowed once'), findsNothing);
    });

    testWidgets('with a screen reader the confirmation waits for Done',
        (t) async {
      await _openSheet(t, _Sent(), screenReader: true);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(seconds: 5));
      expect(find.text('Allowed once'), findsOneWidget);
      expect(find.text('Running in lane takes'), findsOneWidget);
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
      expect(find.text('Allowed once'), findsNothing);
    });

    testWidgets('Deny sends a denial and says nothing was released', (t) async {
      final sent = _Sent();
      final results = await _openSheet(t, sent);
      await t.tap(find.text('Deny'));
      await t.pump(const Duration(milliseconds: 300));
      expect(sent.actions.single, isA<QuickDeny>());
      expect(find.text('Denied'), findsOneWidget);
      expect(find.text('No secrets were released.'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(results.single, VaultDecision.denied);
    });

    testWidgets('closing without an answer sends nothing and says so',
        (t) async {
      final sent = _Sent();
      final results = await _openSheet(t, sent);
      await t.tapAt(const Offset(196, 20));
      await t.pumpAndSettle();
      expect(sent.actions, isEmpty);
      expect(results.single, isNull);
      expect(find.textContaining('Not answered. Nothing was released'),
          findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('a failed send keeps the request and lets you retry',
        (t) async {
      final sent = _Sent()..ok = false;
      await _openSheet(t, sent);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Allowed once'), findsNothing);
      expect(find.byKey(const ValueKey('vault-send-failed')), findsOneWidget);
      sent.ok = true;
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Allowed once'), findsOneWidget);
      expect(sent.actions, hasLength(2));
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });

    testWidgets('a failed send offers the Open session it names', (t) async {
      final sent = _Sent()..ok = false;
      var opened = 0;
      await _openSheet(t, sent, onOpenSession: () => opened++);
      expect(find.byKey(const ValueKey('vault-failed-open-session')),
          findsNothing);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      expect(
          find.text('Could not send. Nothing was released. Try again, or '
              'open the session to answer there.'),
          findsOneWidget);
      final open = find.byKey(const ValueKey('vault-failed-open-session'));
      expect(t.getSize(open).height, 44);
      await t.tap(open);
      await t.pumpAndSettle();
      expect(opened, 1);
      expect(sent.actions, hasLength(1));
      expect(find.text('Allow once'), findsNothing);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('without a session route the failure only says try again',
        (t) async {
      await _openSheet(t, _Sent()..ok = false);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Could not send. Nothing was released. Try again.'),
          findsOneWidget);
      expect(find.text('Open session'), findsNothing);
    });

    testWidgets('200% text keeps the confirmation up twice as long', (t) async {
      await _openSheet(t, _Sent(), scale: 2);
      await t.tap(find.text('Allow once'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Running in lane takes \u00b7 closes in 4 s'),
          findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      expect(find.text('Allowed once'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.text('Allowed once'), findsNothing);
    });

    for (final ios in [false, true]) {
      testWidgets(
          'swipe-down cannot dismiss while an answer is sending '
          '(${ios ? 'iPhone' : 'Android'})', (t) async {
        debugDefaultTargetPlatformOverride =
            ios ? TargetPlatform.iOS : TargetPlatform.android;
        try {
          for (final allow in [true, false]) {
            final gate = Completer<bool>();
            final sent = <QuickAction>[];
            final results = await _openSheet(t, _Sent(), payload: _vault(),
                sendOverride: (_, a) {
              sent.add(a);
              return gate.future;
            });
            await t.tap(find.text(allow ? 'Allow once' : 'Deny'));
            await t.pump();
            // The pressed button keeps its word and shows a spinner.
            expect(find.text(allow ? 'Allowing' : 'Denying'), findsNothing,
                reason: 'before drag');
            expect(find.text(allow ? 'Allow once' : 'Deny'), findsOneWidget,
                reason: 'before drag');
            // Drag from the handle area and from the body, hard and fast.
            final top =
                t.getRect(find.byKey(const ValueKey('vault-sheet-scroll'))).top;
            await t.flingFrom(
                Offset(196, top - 12), const Offset(0, 600), 3000);
            await t.pumpAndSettle();
            await t.fling(
                find.text('Vault approval'), const Offset(0, 600), 3000);
            await t.pumpAndSettle();
            expect(find.text(allow ? 'Allow once' : 'Deny'), findsOneWidget);
            gate.complete(true);
            await t.pump();
            await t.pump(const Duration(milliseconds: 300));
            expect(
                find.text(allow ? 'Allowed once' : 'Denied'), findsOneWidget);
            expect(sent, hasLength(1));
            // Once resolved the sheet swipes away normally again.
            await t.fling(find.text(allow ? 'Allowed once' : 'Denied'),
                const Offset(0, 600), 3000);
            await t.pumpAndSettle();
            expect(find.text(allow ? 'Allowed once' : 'Denied'), findsNothing);
            expect(results.single,
                allow ? VaultDecision.allowed : VaultDecision.denied);
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('200% text fits without clipping the actions', (t) async {
      await _openSheet(t, _Sent(), scale: 2);
      expect(t.takeException(), isNull);
      final allow = t.getRect(find.byKey(const ValueKey('vault-allow')));
      expect(allow.height, greaterThanOrEqualTo(44));
      expect(allow.bottom, lessThanOrEqualTo(852));
      final label = t.renderObject<RenderParagraph>(find.text('Allow once'));
      expect(label.didExceedMaxLines, isFalse);
      // Names stay on one line: "this call" moves under them instead.
      for (final name in ['GEMINI_API_KEY', 'RIME_API_KEY']) {
        expect(
            t.getSize(find.text(name)).height, lessThan(13.5 * 2 * 1.35 * 1.5),
            reason: name);
      }
    });
  });
}
