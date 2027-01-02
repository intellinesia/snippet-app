import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/ambient_loop.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    rememberAgentCharacters(const []);
  });

  tearDown(() {
    rememberAgentCharacters(const []);
  });

  test('roster loads all 58 characters and eye styles as WebP assets',
      () async {
    final roster = await CharacterRoster.load();
    expect(roster.characters.length, 58);
    expect(roster.eyeStyles.keys, containsAll(['glossy-black', 'white-pill']));
    expect(roster.character('01')!.fitEyeWidths, isFalse);
    for (var id = 37; id <= 46; id++) {
      final key = id.toString();
      final character = roster.character(key)!;
      expect(character.id, key);
      expect(character.fitEyeWidths, isTrue);
      expect(character.eyes, hasLength(2));
      expect(character.eyes.first.x, lessThan(0.5));
      expect(character.eyes.last.x, greaterThan(0.5));
      expect(character.eyes.first.y, character.eyes.last.y);
    }
    final c04 = roster.character('04')!;
    expect(c04.over, isNotNull);
    expect(CharacterRoster.plateAsset('04', c04.body256),
        'assets/avatars/04/body-256.webp');
    expect(CharacterRoster.plateAsset('04', c04.over!),
        'assets/avatars/04/over-512.webp');
    expect(
        CharacterRoster.eyeAsset(
            roster.eyeStyle('glossy-black')!.files['open']!),
        'assets/avatars/eyes/glossy-black-open.webp');
  });

  test('new mascot assets decode and eyes sit on the body', () async {
    final roster = await CharacterRoster.load();
    const names = [
      'Miso',
      'Puddle',
      'Moth',
      'Postie',
      'Kintsu',
      'Puff',
      'Riff',
      'Taffy',
      'Bento',
      'Fjord',
      'Lumen',
      'Ink',
    ];
    for (var i = 0; i < names.length; i++) {
      final id = (47 + i).toString();
      // Use the actual map rather than the fallback character.
      final c = roster.characters[id]!;
      expect(c.colour, names[i]);
      expect(c.fitEyeWidths, isTrue);
      expect(c.eyeStyle, 'glossy-black');
      expect(c.eyes, hasLength(2));
      expect(c.eyes.first.x, lessThan(0.5));
      expect(c.eyes.last.x, greaterThan(0.5));
      expect(c.over != null, id == '53' || id == '58');

      final paths = <String, int?>{
        c.body: 512,
        c.body256: 256,
        c.shadow.file: null,
        c.shadow.file256: null,
        if (c.over != null) c.over!: 512,
        if (c.over256 != null) c.over256!: 256,
      };
      for (final entry in paths.entries) {
        final bytes = await rootBundle.load(
          CharacterRoster.plateAsset(id, entry.key),
        );
        final codec = await ui.instantiateImageCodec(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        final image = (await codec.getNextFrame()).image;
        try {
          if (entry.value != null) {
            expect(image.width, entry.value);
            expect(image.height, entry.value);
          }
          if (entry.key == c.body) {
            final pixels = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            for (final eye in c.eyes) {
              expect(eye.rx, greaterThan(0));
              expect(eye.ry, greaterThan(0));
              expect(eye.y, inInclusiveRange(c.bodyTop, 1.0));
              final x = (eye.x * image.width).round();
              final y = (eye.y * image.height).round();
              expect(x, inInclusiveRange(0, image.width - 1));
              expect(y, inInclusiveRange(0, image.height - 1));
              expect(
                pixels.getUint8((y * image.width + x) * 4 + 3),
                greaterThan(200),
                reason: '$id: eye lies on the body',
              );
            }
          }
        } finally {
          image.dispose();
          codec.dispose();
        }
      }
    }
  });

  testWidgets('new glasses mascot renders eyes and overlay at both densities', (
    tester,
  ) async {
    await CharacterRoster.load();
    addTearDown(tester.view.reset);
    for (final dpr in [1.0, 2.0]) {
      tester.view.devicePixelRatio = dpr;
      for (final state in [
        AgentCharacterState.idle,
        AgentCharacterState.done,
        AgentCharacterState.needs,
        AgentCharacterState.sleeping,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: Center(
                child: AgentCharacter(
                  '53',
                  size: dpr == 1 ? 60 : 200,
                  state: state,
                  staggerKey: 'riff',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final images = tester
            .widgetList<Image>(find.byType(Image))
            .map((w) => w.image)
            .whereType<AssetImage>()
            .map((a) => a.assetName);
        final suffix = dpr == 1 ? '256' : '512';
        expect(images, contains('assets/avatars/53/body-$suffix.webp'));
        expect(images, contains('assets/avatars/53/over-$suffix.webp'));
        final eye = switch (state) {
          AgentCharacterState.done => 'happy',
          AgentCharacterState.needs => 'wide',
          AgentCharacterState.sleeping => 'closed',
          _ => 'open',
        };
        expect(images, contains('assets/avatars/eyes/glossy-black-$eye.webp'));
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
      'pose math animates working, waiting and needs, and stays static under reduced motion',
      () {
    final workingMid =
        AgentCharacter.poseForState(AgentCharacterState.working, 100, 0.45);
    expect(workingMid.bodyDy, lessThan(0));
    expect(workingMid.shadowScale, lessThan(1.0));
    expect(workingMid.shadowOpacity, lessThan(1.0));

    final waitingBlink =
        AgentCharacter.poseForState(AgentCharacterState.waiting, 100, 3.85);
    expect(waitingBlink.blinkClosedOpacity, equals(1.0));

    final waitingGlance =
        AgentCharacter.poseForState(AgentCharacterState.waiting, 100, 2.4);
    expect(waitingGlance.glanceX, greaterThan(0));

    final donePose =
        AgentCharacter.poseForState(AgentCharacterState.done, 100, 1.0);
    expect(donePose.eyeState, 'happy');
    expect(donePose.bodyDy, 0);

    final needsPerk =
        AgentCharacter.poseForState(AgentCharacterState.needs, 100, 2.68);
    expect(needsPerk.eyeState, 'wide');
    expect(needsPerk.bodyDy, lessThan(0));

    final reducedWorking = AgentCharacter.poseForState(
      AgentCharacterState.working,
      100,
      0.45,
      reducedMotion: true,
    );
    expect(reducedWorking.bodyDy, 0);
    expect(reducedWorking.shadowScale, 1.0);
    expect(reducedWorking.glanceX, 0);
    expect(reducedWorking.eyeState, 'open');
  });

  testWidgets(
      'AgentCharacter renders every state, layers shadow/body/eyes/over, picks 256 vs 512 and shares one ticker',
      (tester) async {
    await CharacterRoster.load();

    // 1x DPR at size 60 -> 256 plate; size 200 at 2x DPR -> 512 plate.
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final state in AgentCharacterState.values) {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Center(
            child:
                AgentCharacter('04', size: 60, state: state, staggerKey: 'a'),
          ),
        ),
      ));
      await tester.pump();
      final images = tester
          .widgetList<Image>(find.byType(Image))
          .map((img) => (img.image as AssetImage).assetName)
          .toList();
      expect(images, contains('assets/avatars/04/shadow-256.webp'));
      expect(images, contains('assets/avatars/04/body-256.webp'));
      expect(images, contains('assets/avatars/04/over-256.webp'));
      final expectedEye = switch (state) {
        AgentCharacterState.done =>
          'assets/avatars/eyes/glossy-black-happy.webp',
        AgentCharacterState.needs =>
          'assets/avatars/eyes/glossy-black-wide.webp',
        AgentCharacterState.sleeping =>
          'assets/avatars/eyes/glossy-black-closed.webp',
        _ => 'assets/avatars/eyes/glossy-black-open.webp',
      };
      expect(images, contains(expectedEye));
      final expectsClock = state == AgentCharacterState.working ||
          state == AgentCharacterState.waiting ||
          state == AgentCharacterState.needs ||
          state == AgentCharacterState.sleeping;
      expect(AmbientClock.instance.isRunning, expectsClock,
          reason: 'state=$state');
    }

    // High-DPI large render switches to 512 plates.
    tester.view.devicePixelRatio = 2.0;
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Center(
          child: AgentCharacter('01',
              size: 160,
              state: AgentCharacterState.working,
              staggerKey: 'rook'),
        ),
      ),
    ));
    await tester.pump();
    final hiImages = tester
        .widgetList<Image>(find.byType(Image))
        .map((img) => (img.image as AssetImage).assetName)
        .toList();
    expect(hiImages, contains('assets/avatars/01/shadow-512.webp'));
    expect(hiImages, contains('assets/avatars/01/body-512.webp'));
    expect(AmbientClock.instance.isRunning, isTrue);

    // Offstage / TickerMode disabled stops listening to AmbientClock.
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: TickerMode(
          enabled: false,
          child: AgentCharacter('01',
              size: 160,
              state: AgentCharacterState.working,
              staggerKey: 'rook'),
        ),
      ),
    ));
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isFalse);

    // Unmount cleanly stops clock.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(AmbientClock.instance.isRunning, isFalse);
  });

  testWidgets('AgentCharacter stays static under reduced motion',
      (tester) async {
    await CharacterRoster.load();

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Scaffold(
          body: Row(children: [
            AgentCharacter('01',
                size: 64, state: AgentCharacterState.working, staggerKey: 'r'),
            AgentCharacter('02',
                size: 64, state: AgentCharacterState.waiting, staggerKey: 'p'),
            AgentCharacter('04',
                size: 64, state: AgentCharacterState.needs, staggerKey: 'm'),
          ]),
        ),
      ),
    ));
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isFalse);

    // Zero-duration pump advances clock only if something schedules frames;
    // transforms remain at rest (no vertical hop or glance offset).
    await tester.pump(const Duration(milliseconds: 500));
    expect(AmbientClock.instance.isRunning, isFalse);
    for (final t in tester.widgetList<Transform>(find.byType(Transform))) {
      expect(t.transform.getTranslation().x, 0);
      expect(t.transform.getTranslation().y, 0);
    }
  });

  testWidgets(
      'AgentMochi renders the stored character, else the daemon default',
      (tester) async {
    await CharacterRoster.load();

    final withChar = CoordinationAgent.fromJson({
      'id': 'rook',
      'display_name': 'Rook',
      'handle': 'rook',
      'character': '01',
    });
    final legacy = CoordinationAgent.fromJson({
      'id': 'ada',
      'display_name': 'Ada',
      'handle': 'ada',
    });
    expect(withChar.character, '01');
    expect(legacy.character, isNull);

    rememberAgentCharacters(
        [(withChar.id, withChar.character), (legacy.id, legacy.character)]);

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Row(children: [
          AgentMochi('rook', size: 48),
          AgentMochi('ada', size: 48),
        ]),
      ),
    ));
    await tester.pump();

    final shown = tester
        .widgetList<AgentCharacter>(find.byType(AgentCharacter))
        .map((c) => c.characterId)
        .toList();
    expect(shown, ['01', '34']);
  });

  test('default characters match the daemon hash and skip 01 and 14', () {
    expect(defaultAgentCharacter('snippet'), '01');
    expect(defaultAgentCharacter('lead'), '14');
    expect(defaultAgentCharacter('deep-researcher'), '17');
    expect(defaultAgentCharacter('rook'), '29');
    for (var i = 0; i < 200; i++) {
      final c = defaultAgentCharacter('agent-$i');
      expect(c == '01' || c == '14', isFalse, reason: 'agent-$i got $c');
    }
  });
}
