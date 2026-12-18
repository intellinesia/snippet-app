import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_screen.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_profile_panel.dart';
import 'package:snippet/theme.dart';

import '../tool/visual_captures/canvas_redesign_capture_test.dart'
    show CaptureCanvasClient;
import 'support/wake_fakes.dart';

const _screen = 844.0;
const _emptyNote =
    'No pins yet. Long-press a frame or pick Pin to leave a note.';

class _NoPinsClient extends CaptureCanvasClient {
  @override
  Future<List<CanvasPin>> fetchPins() async => const [];
  @override
  Future<List<CanvasOpBatch>> fetchOps({int since = 0}) async => const [];
}

class _ProfileClient extends FakeWakeClient {
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'profiles': [
          {'name': 'fast', 'provider': 'openai', 'model': 'fast-model'},
          {'name': 'pro', 'provider': 'anthropic', 'model': 'pro-model'},
        ],
      });
}

void _phone(WidgetTester t, {required bool ios}) {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  final inset = FakeViewPadding(bottom: (ios ? 34 : 24) * 3.0);
  t.view.padding = inset;
  t.view.viewPadding = inset;
  addTearDown(t.view.reset);
  debugDefaultTargetPlatformOverride =
      ios ? TargetPlatform.iOS : TargetPlatform.android;
  SharedPreferences.setMockInitialValues({});
}

Future<void> _open(WidgetTester t, CaptureCanvasClient c, Finder tab) async {
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: buildAppTheme(),
    home: CanvasScreen(key: UniqueKey(), client: c, onClose: () {}),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 200));
  await t.tap(tab);
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}

final _pinsTab = find.byWidgetPredicate(
    (w) => w is Text && RegExp(r'^Pins( \d+)?$').hasMatch(w.data ?? ''));

double _sheetHeight(WidgetTester t) =>
    _screen - t.getRect(find.byType(BottomSheet).last).top;

void main() {
  for (final ios in [false, true]) {
    final p = ios ? 'iOS' : 'Android';
    testWidgets('$p empty Pins and Steps sheets size to their content',
        (t) async {
      _phone(t, ios: ios);
      await _open(t, _NoPinsClient(), _pinsTab);
      expect(_sheetHeight(t), lessThan(_screen * 0.35));
      // The note sits directly under the filters, not centred in a panel.
      final filters = t.getRect(find.text('Open 0'));
      final note = t.getRect(find.text(_emptyNote));
      expect(note.top - filters.bottom, lessThan(40));
      Navigator.of(t.element(find.text(_emptyNote))).pop();
      await t.pump(const Duration(milliseconds: 600));

      await t.tap(find.text('Steps'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(_sheetHeight(t), lessThan(_screen * 0.3));
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('$p populated sheets stay under the 0.65 detent', (t) async {
      _phone(t, ios: ios);
      await _open(t, CaptureCanvasClient(), _pinsTab);
      final pins = _sheetHeight(t);
      expect(pins, lessThanOrEqualTo(_screen * 0.65));
      await t.tap(find.text('All'));
      await t.pump(const Duration(milliseconds: 300));
      // Two pins grow the sheet rather than scrolling inside a fixed box.
      expect(_sheetHeight(t), greaterThan(pins));
      expect(_sheetHeight(t), lessThanOrEqualTo(_screen * 0.65));
      expect(t.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Android model sheet keeps its rows off the gesture inset',
      (t) async {
    _phone(t, ios: false);
    final agent = CoordinationAgent.fromJson({
      'id': 'rev',
      'display_name': 'Reviewer',
      'profile': 'pro',
      'max_context_tokens': 0,
    });
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showAgentProfileSettings(ctx,
                client: _ProfileClient(), agent: agent, name: 'Reviewer'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    await t.pump(const Duration(milliseconds: 800));
    final scroll = find.byType(SingleChildScrollView).last;
    final viewport = t.getRect(scroll);
    expect(viewport.bottom, lessThanOrEqualTo(_screen - 24));
    await t.drag(scroll, const Offset(0, -3000));
    await t.pumpAndSettle();
    final last = t.getRect(find.text('Custom'));
    expect(last.bottom, lessThan(viewport.bottom - 8));
    debugDefaultTargetPlatformOverride = null;
  });
}
