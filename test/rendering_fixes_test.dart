import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/model/thread_item.dart' show ForwardedQuote;
import 'package:snippet/composer/attachment_preview.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/settings_overlay.dart';
import 'package:snippet/theme.dart';

class _FakeClient extends DaemonClient {
  _FakeClient() : super('http://127.0.0.1:1', 'tok');

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _captureApp(Widget home) => RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: home,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('forwarded messages use one compact contained quote',
      (tester) async {
    final event = CoordinationEvent.fromJson({
      'event_id': 'ev-forward',
      'thread_id': 'direct:duke',
      'actor_kind': 'agent',
      'actor_id': 'duke',
      'payload': {
        'body': 'Yes — we worked on general screenshot generation yesterday.',
        'forwarded_from': {
          'actor_kind': 'human',
          'actor_id': 'boss',
          'thread_id': 'group:harness',
          'text':
              'did we work on a general way to generate screenshots?\n\n[Launch plan](canvas:plan/frame)',
        },
      },
    });

    await tester.pumpWidget(_captureApp(Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: SizedBox(
          width: 560,
          child: ChatMessageBody(
            client: _FakeClient(),
            body: 'Yes — we worked on general screenshot generation yesterday.',
            forwarded: ForwardedQuote.of(event),
            mine: false,
          ),
        ),
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Forwarded from you in a group'), findsOneWidget);
    expect(find.text('Draft message'), findsNothing);
    expect(find.text('Use draft'), findsNothing);
    expect(find.text('Dismiss'), findsNothing);
    expect(find.textContaining('Yes — we worked'), findsOneWidget);
    await _shot(tester, 'forwarded-after');
  });

  testWidgets('typed forwarded markdown renders as plain text', (tester) async {
    await tester.pumpWidget(_captureApp(Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: SizedBox(
          width: 560,
          child: ChatMessageBody(
            client: _FakeClient(),
            body: '*Forwarded from x*\n\n> y',
            mine: false,
          ),
        ),
      ),
    )));
    await tester.pumpAndSettle();

    expect(
        find.byWidgetPredicate(
            (w) => w is Text && w.data == 'Forwarded from x'),
        findsNothing);
    final all = [
      for (final e in find.byType(RichText).evaluate())
        (e.widget as RichText).text.toPlainText(),
    ].join('|');
    expect(all, contains('Forwarded from x'));
  });

  testWidgets('desktop image attachment previews use the preview canvas',
      (tester) async {
    final removed = <PreviewAttachment>[];
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    final attachment = PreviewAttachment(
      name: 'shot.png',
      imageProvider: MemoryImage(png),
      remotePath: '/tmp/shot.png',
    );

    await tester.pumpWidget(_captureApp(Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(showAttachmentPreview(
              context,
              [attachment],
              0,
              onRemove: removed.add,
            )),
            child: const Text('Open'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('shot.png'), findsOneWidget);
    expect(find.byTooltip('Remove'), findsOneWidget);
    await _shot(tester, 'attachment-preview-after');
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(removed, [attachment]);
    expect(find.byType(InteractiveViewer), findsNothing);
  });

  testWidgets('settings dialog uses the shared modal scrim', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_captureApp(Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: Builder(
          builder: (context) => FilledButton(
            onPressed: () => unawaited(showSettings(
              context,
              client: _FakeClient(),
              instances: const [],
              active: null,
              onRemove: (_) {},
            )),
            child: const Text('Open settings'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-card')), findsOneWidget);
    // Desktop dialogs no longer dim the window; their shadow lifts them,
    // and a click outside still closes them.
    expect(find.byType(AnimatedModalBarrier), findsNothing);
    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color?.a ?? 0, 0);
    expect(barrier.dismissible, isTrue);
    await _shot(tester, 'settings-modal-after');
    debugDefaultTargetPlatformOverride = null;
  });
}
