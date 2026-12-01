import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/message_focus_overlay.dart';
import 'package:snippet/emoji_text.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

void main() {
  void platformTestWidgets(
    String name,
    TargetPlatform platform,
    WidgetTesterCallback body,
  ) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await body(t);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  Future<void> pump(WidgetTester t, Widget child, {double width = 720}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    ));
    await t.pump();
  }

  void expectSharedEmojiStyle(
    Text text,
    double size,
    TargetPlatform platform,
  ) {
    final families = emojiFontFamilies(platform: platform);
    final style = text.style;
    expect(style, isNotNull);
    expect(style!.fontFamily, families.first);
    expect(style.fontFamilyFallback, families.sublist(1));
    expect(style.fontSize, size);
    expect(style.height, 1.1);
  }

  void expectEmojiText(
    WidgetTester t,
    Finder finder,
    String emoji,
    double size,
    TargetPlatform platform,
  ) {
    final match = find.descendant(of: finder, matching: find.text(emoji));
    expect(match, findsOneWidget, reason: emoji);
    expectSharedEmojiStyle(t.widget<Text>(match), size, platform);
  }

  test('colour emoji font fallback is platform-first', () {
    for (final (platform, first) in <(TargetPlatform, String)>[
      (TargetPlatform.macOS, kAppleColorEmojiFont),
      (TargetPlatform.iOS, kAppleColorEmojiFont),
      (TargetPlatform.windows, kSegoeColorEmojiFont),
      (TargetPlatform.android, kNotoColorEmojiFont),
      (TargetPlatform.linux, kNotoColorEmojiFont),
    ]) {
      final families = emojiFontFamilies(platform: platform);
      expect(families.first, first, reason: platform.name);
      expect(families.toSet().length, families.length);
    }
    expect(emojiFontFamilies(platform: TargetPlatform.android),
        contains(kAndroidColorEmojiFont));

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final style = emojiTextStyle(17, height: 1.2);
      expect(style.fontFamily, kNotoColorEmojiFont);
      expect(style.fontFamilyFallback,
          emojiFontFamilies(platform: TargetPlatform.linux).sublist(1));
      expect(style.fontSize, 17);
      expect(style.height, 1.2);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('legacy agent reaction names resolve to emoji', () {
    expect(messageReactionEmoji('thumbs_up'), '👍');
    expect(messageReactionEmoji('check'), '✅');
    expect(messageReactionEmoji('eyes'), '👀');
    expect(messageReactionEmoji('question'), '❓');
    expect(messageReactionEmoji('thinking'), '🤔');
    expect(messageReactionEmoji('🔥'), '🔥');
  });

  platformTestWidgets(
    'desktop reaction chips render legacy reactions as emoji text, not icons',
    TargetPlatform.linux,
    (t) async {
      await pump(
        t,
        DeskReactionRow(
          reactions: const [
            ReactionGroup(
                name: 'thumbs_up', count: 2, mine: false, actors: ['human:me']),
            ReactionGroup(
                name: 'check', count: 1, mine: true, actors: ['human:me']),
            ReactionGroup(
                name: 'eyes', count: 3, mine: false, actors: ['agent:rook']),
          ],
          onReact: (_) {},
        ),
      );
      final row = find.byType(DeskReactionRow);
      for (final emoji in ['👍', '✅', '👀']) {
        expectEmojiText(t, row, emoji, 13, TargetPlatform.linux);
        final chip = find.ancestor(
          of: find.descendant(of: row, matching: find.text(emoji)),
          matching: find.byType(DeskReactionChip),
        );
        expect(t.getSize(chip).height, 24);
        expect(find.descendant(of: chip, matching: find.byType(AppIcon)),
            findsNothing);
      }
    },
  );

  platformTestWidgets(
    'mobile reaction chips use the shared colour emoji style and keep their height',
    TargetPlatform.android,
    (t) async {
      await pump(
        t,
        MessageReactionChips(
          reactions: const [
            ReactionGroup(
                name: 'thumbs_up', count: 2, mine: true, actors: ['human:me']),
          ],
          mine: false,
          onReact: (_) {},
        ),
        width: 390,
      );
      final chips = find.byType(MessageReactionChips);
      expectEmojiText(t, chips, '👍', 16, TargetPlatform.android);
      final chip = find.ancestor(
        of: find.descendant(of: chips, matching: find.text('👍')),
        matching: find.byType(InkWell),
      );
      expect(t.getSize(chip).height, 32);
      expect(
        find.byWidgetPredicate((w) =>
            w is Semantics &&
            w.properties.label == '👍 2' &&
            w.properties.button == true),
        findsOneWidget,
      );
    },
  );

  platformTestWidgets(
    'message actions quick reactions and more grid use the shared style',
    TargetPlatform.linux,
    (t) async {
      await pump(
        t,
        const SizedBox(
          width: 360,
          child: MessageActionsView(text: 'A message worth reacting to'),
        ),
      );
      final view = find.byType(MessageActionsView);
      for (final emoji in kMessageReactions) {
        expectEmojiText(t, view, emoji, 26, TargetPlatform.linux);
      }
      for (final (emoji, _) in kMoreReactions.take(5)) {
        expectEmojiText(t, view, emoji, 24, TargetPlatform.linux);
      }
    },
  );

  platformTestWidgets(
    'focus overlay more-reaction grid uses the shared style',
    TargetPlatform.linux,
    (t) async {
      await pump(
        t,
        SizedBox(
            width: 420, child: MessageReactionGrid(reactions: kMoreReactions)),
      );
      final grid = find.byType(MessageReactionGrid);
      for (final (emoji, _) in kMoreReactions.take(8)) {
        expectEmojiText(t, grid, emoji, 24, TargetPlatform.linux);
      }
    },
  );

  for (final (platform, size) in <(TargetPlatform, double)>[
    (TargetPlatform.linux, 16),
    (TargetPlatform.android, 20),
  ]) {
    platformTestWidgets(
      'focus overlay quick reaction strip uses the shared style on ${platform.name}',
      platform,
      (t) async {
        await pump(
          t,
          MessageFocusOverlay(
            animation: const AlwaysStoppedAnimation(1),
            bubbleRect: const Rect.fromLTWH(80, 220, 320, 80),
            bubbleBuilder: (_) => const SizedBox(height: 80),
            mine: false,
            showReply: true,
            showCopy: true,
            showInfo: true,
            quickReactions: kMessageReactions,
            showMoreButton: true,
            onDismiss: () {},
            onPick: (_) {},
          ),
        );
        final overlay = find.byType(MessageFocusOverlay);
        for (final emoji in kMessageReactions) {
          expectEmojiText(t, overlay, emoji, size, platform);
        }
      },
    );
  }

  platformTestWidgets(
    'desktop reaction picker quick strip uses the shared style',
    TargetPlatform.linux,
    (t) async {
      await pump(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showReactionPicker(context, onReact: (_) {}),
            child: const Text('Open picker'),
          ),
        ),
      );
      await t.tap(find.text('Open picker'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      for (final emoji in kMessageReactions) {
        final match = find.text(emoji);
        expect(match, findsOneWidget, reason: emoji);
        expectSharedEmojiStyle(t.widget<Text>(match), 15, TargetPlatform.linux);
      }
    },
  );

  platformTestWidgets(
    'reaction people sheet maps legacy names and uses the shared style',
    TargetPlatform.linux,
    (t) async {
      const reactions = [
        ReactionGroup(
            name: 'thumbs_up', count: 2, mine: true, actors: ['human:me']),
        ReactionGroup(
            name: 'eyes', count: 1, mine: false, actors: ['agent:rook']),
      ];
      await pump(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showReactionPeople(context, reactions),
            child: const Text('Open people'),
          ),
        ),
      );
      await t.tap(find.text('Open people'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      for (final emoji in ['👍', '👀']) {
        final match = find.text(emoji);
        expect(match, findsOneWidget, reason: emoji);
        expectSharedEmojiStyle(t.widget<Text>(match), 18, TargetPlatform.linux);
      }
    },
  );
}
