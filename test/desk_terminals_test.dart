import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/terminal/desk_terminals_page.dart';
import 'package:snippet/desk/terminal/terminals_model.dart';
import 'package:snippet/screens/session.dart' show SessionScreen, TerminalHost, TerminalInfo;
import 'package:snippet/shells.dart';
import 'package:snippet/term.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/agent_shell_harness.dart'
    show FakeDaemon, closeShell, mountShell, settle;

/// The daemon's end of one socket.
class _Socket extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  _Socket(this.uri) {
    _up.stream.listen((m) => sent.add(jsonDecode(m as String) as Map));
  }
  final Uri uri;
  final sent = <Map>[];
  final _down = StreamController<dynamic>();
  Future<void> drop() => _down.close();
  final _up = StreamController<dynamic>();

  void say(Map<String, Object?> frame) =>
      _down.add(jsonEncode({'wire': 'term', ...frame}));
  void out(String id, String text, {bool alive = true}) => say({
        'op': 'out',
        'id': id,
        'alive': alive,
        'data': base64Encode(utf8.encode(text)),
      });
  List<String> get ops => [for (final f in sent) '${f['op']} ${f['id']}'];

  @override
  Stream<dynamic> get stream => _down.stream;
  @override
  late final WebSocketSink sink = _Sink(_up.sink);
  @override
  Future<void> get ready => Future.value();
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
}

class _Sink implements WebSocketSink {
  _Sink(this._to);
  final StreamSink<dynamic> _to;
  @override
  void add(dynamic data) => _to.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) => _to.addStream(stream);
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
  @override
  Future<void> get done => Future.value();
}

DeskTerm _term(String title,
        {bool running = true, String folder = '', String? session}) =>
    DeskTerm(
        key: title,
        title: title,
        terminal: ClearScrollTerminal(),
        running: running,
        folder: folder,
        sessionId: session);

void main() {
  test('the machine comes first, and empty sections are left out', () {
    final terms = [
      _term('Dock', session: 's', running: false, folder: '~/snippet-mobile'),
      _term('Build', folder: '/home/x/desktop-v4/app'),
      _term('Shell 2'),
    ];
    String shape(List<DeskTermSection> s) => [
          for (final x in s)
            '${x.label}: ${x.terms.map((t) => t.title).join(', ')}'
        ].join(' | ');
    expect(shape(deskTermSections(terms)),
        'On this machine: Build, Shell 2 | In sessions: Dock');
    expect(shape(deskTermSections(terms, filter: DeskTermFilter.stopped)),
        'In sessions: Dock');
    expect(
        shape(deskTermSections(terms, query: 'V4')), 'On this machine: Build');
    expect(deskTermSections(terms, query: 'zzz'), isEmpty);
  });

  test('folders are short in a row and whole in the header', () {
    expect(deskTermPath('/home/x/desktop-v4/app/'), '~/desktop-v4/app');
    expect(deskTermPath('/'), '/');
    expect(deskTermFolder(_term('a', folder: '/home/x/desktop-v4/app')),
        'desktop-v4/app');
    expect(
        deskTermFolder(_term('a', folder: '/home/x/workspace')), '~/workspace');
    expect(
        deskTermFolder(_term('a', folder: '~/w/snippet-mobile', session: 's')),
        'snippet-mobile');
    expect(deskTermFolder(_term('a')), '');
  });

  test('the 16 colours read at 4.5:1 on both grounds', () {
    for (final ground in const [Color(0xFF1F1F21), Color(0xFFFDFEFD)]) {
      for (final c in ThemeTerminalTokens.defaultAnsi) {
        final a = readableOn(c, ground).computeLuminance();
        final b = ground.computeLuminance();
        final hi = a > b ? a : b, lo = a > b ? b : a;
        expect((hi + 0.05) / (lo + 0.05), greaterThanOrEqualTo(4.5));
      }
    }
  });

  final sockets = <_Socket>[];
  _Socket at(String path) => sockets.lastWhere((s) => s.uri.path == path);

  void desktop(String name, Future<void> Function(WidgetTester) body,
          {TargetPlatform on = TargetPlatform.linux}) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = on;
        sockets.clear();
        DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
          sockets.add(_Socket(uri));
          return sockets.last;
        };
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1440, 900);
        addTearDown(t.view.reset);
        try {
          await body(t);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 20));
        } finally {
          DaemonClient.wsConnector = null;
          debugDefaultTargetPlatformOverride = null;
        }
      });

  final client = DaemonClient('http://127.0.0.1:1', 'tok');

  Future<ShellsController> open(WidgetTester t,
      {List<Map<String, Object?>> shells = const [],
      List<DeskTermSession> sessions = const [],
      double scale = 1}) async {
    final c = ShellsController()..setClient(client);
    addTearDown(c.dispose);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      builder: (_, child) => MediaQuery(
          data: MediaQueryData(
              size: const Size(1440, 900),
              textScaler: TextScaler.linear(scale)),
          child: child!),
      home: Material(
        child: Row(children: [
          SizedBox(
            width: 312,
            child: ValueListenableBuilder(
              valueListenable: DeskSeam.instance.toolList,
              builder: (context, tool, _) =>
                  tool?.list(context) ?? const SizedBox(),
            ),
          ),
          Expanded(
            child: DeskTerminalsPage(
                client: client, shells: c, sessions: () => sessions),
          ),
        ]),
      ),
    ));
    at('/shells').say({'op': 'list', 'shells': shells});
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    return c;
  }

  desktop('a machine that never answers says so, and Retry asks again',
      (t) async {
    final c = ShellsController()..setClient(client);
    addTearDown(c.dispose);
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: DeskTerminalsPage(
                client: client, shells: c, sessions: () => const []))));
    final failed = find.text("Couldn't reach this machine");
    await t.pump(const Duration(seconds: 9));
    expect(failed, findsNothing);
    await t.pump(const Duration(seconds: 2));
    expect(failed, findsOneWidget);

    final before = sockets.length;
    await t.tap(find.text('Retry'));
    await t.pump();
    expect(sockets, hasLength(before + 1));
    expect(failed, findsNothing);
    at('/shells').say({'op': 'list', 'shells': const []});
    await t.pump();
    await t.pump(const Duration(seconds: 20));
    expect(find.text('No terminals open'), findsOneWidget);
  });

  DeskTermSession session(ClearScrollTerminal term) => (
        id: 's1',
        title: 'Fix the outage',
        mounted: false,
        host: TerminalHost(
          terms: const [
            TerminalInfo(id: '0', title: 'Shell 1', alive: true, live: true)
          ],
          focus: 0,
          buildView: (_, {required mobileKeys}) => SessionTermView(
              alive: true,
              terminal: term,
              cwd: '~/w/app',
              onInput: (_) => fail('its session is gone'),
              onResize: (_, __) => fail('its session is gone'),
              onClose: () {}),
          onFocus: (_) {},
          onRequestNew: () {},
          onRequestClose: (_) => fail('its session is gone'),
        ),
      );

  desktop('opening with none starts none, and New starts one', (t) async {
    DeskSeam.instance.stage.value =
        (reader: Rect.zero, listShown: true, toolOpen: true);
    addTearDown(() => DeskSeam.instance.stage.value = null);
    await open(t);
    expect(find.text('No terminals open'), findsOneWidget);
    expect(at('/shells').sent, isEmpty);
    await t.tap(find.text('New terminal'));
    await t.pump();
    expect(at('/shells').ops.first, 'new 1');
    expect(find.text('Shell 1'), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(at('/shells').ops, isNot(contains('close 1')));
    expect(DeskSeam.instance.toolList.value, isNull);
  });

  desktop('looking at a stopped terminal sends nothing', (t) async {
    final c = await open(t, shells: [
      {'id': '1', 'alive': false},
    ]);
    expect(find.text('Stopped'), findsNWidgets(2));
    c.focus('1');
    c.resize('1', 90, 20);
    c.write('1', Uint8List(1));
    await t.pump();
    expect(at('/shells').sent, isEmpty);
  });

  desktop('a running terminal asks before it closes', (t) async {
    await open(t, shells: [
      {'id': '1', 'alive': true},
      {'id': '2', 'alive': true},
    ]);
    expect(at('/shells').ops, contains('open 1'));
    await t.tap(find.text('Close terminal'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Close terminal?'), findsOneWidget);
    expect(at('/shells').ops, isNot(contains('close 1')));
    await t.tap(find.text('Close terminal').last);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(at('/shells').ops, contains('close 1'));
    expect(at('/shells').ops, contains('open 2'));
  });

  desktop('a session terminal is reached only once picked, and only listens',
      (t) async {
    final term = ClearScrollTerminal();
    await open(t, sessions: [session(term)]);
    expect(find.text('No terminal selected'), findsOneWidget);
    expect(sockets.where((s) => s.uri.path == '/attach'), isEmpty);

    await t.tap(find.byKey(const ValueKey('terminal-session:s1:0')));
    await t.pump(const Duration(milliseconds: 200));
    final link = at('/attach');
    link.out('0', 'hello');
    await t.pump();
    await t.pump();
    expect(deskTermOutput(term), contains('hello'));
    expect(link.sent, isEmpty);
    term.textInput('x');
    await t.pump();
    expect(link.ops, ['in 0']);

    link.out('0', '', alive: false);
    await t.pump();
    await t.pump();
    expect(find.text('Stopped'), findsNWidgets(2));
  });

  final lost = find.textContaining('What you type is not sent');

  desktop('typing while a machine is away is never sent later', (t) async {
    final c = await open(t, shells: [
      {'id': '1', 'alive': true},
      {'id': '2', 'alive': true},
    ]);
    final term = c.byId('1')!.terminal;
    at('/shells').out('1', 'before');
    await t.pump();
    term.textInput('a');
    await t.pump();
    expect(at('/shells').ops.where((o) => o == 'in 1'), hasLength(1));

    final before = sockets.length;
    unawaited(at('/shells').drop());
    await t.pump();
    term.textInput('rm -rf build');
    c.resize('2', 90, 20);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(lost, findsOneWidget);
    expect(deskTermOutput(term), contains('before'));

    await t.tap(find.text('Retry'));
    await t.pump();
    expect(sockets, hasLength(before + 1));
    term.textInput('b');
    // The second shell went while the machine was away.
    at('/shells').say({
      'op': 'list',
      'shells': [
        {'id': '1', 'alive': true},
        {'id': '2', 'alive': false},
      ]
    });
    await t.pump();
    await t.pump();
    expect(lost, findsNothing);
    expect(at('/shells').ops, isNot(contains('in 1')));
    expect(at('/shells').ops, isNot(contains('resize 2')));
    term.textInput('c');
    await t.pump();
    expect(
        utf8.decode(base64Decode(
            '${at('/shells').sent.lastWhere((f) => f['op'] == 'in')['data']}')),
        'c');
  });

  desktop('typing in a session terminal is not replayed after a drop',
      (t) async {
    final term = ClearScrollTerminal();
    await open(t, sessions: [session(term)]);
    await t.tap(find.byKey(const ValueKey('terminal-session:s1:0')));
    await t.pump(const Duration(milliseconds: 200));
    at('/attach').out('0', 'hello');
    await t.pump();
    await t.pump();

    unawaited(at('/attach').drop());
    await t.pump();
    term.textInput('x');
    await t.pump(const Duration(milliseconds: 500));
    expect(lost, findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    at('/attach').out('0', '');
    await t.pump();
    await t.pump();
    expect(lost, findsNothing);
    expect(at('/attach').sent, isEmpty);
    term.textInput('y');
    await t.pump();
    expect(at('/attach').ops, ['in 0']);
  });

  desktop('an open session drops terminal typing while it reconnects',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    TerminalHost? host;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
          client: client,
          sessionId: 's1',
          title: 'Fix',
          embedded: true,
          onTerminalHost: (h, _) => host = h),
    ));
    await t.pump(const Duration(milliseconds: 500));
    void snapshot() => at('/attach').say({
          'wire': 'snapshot',
          'session_id': 's1',
          'status': 'idle',
          'events': const [],
        });
    snapshot();
    await t.pump(const Duration(milliseconds: 200));
    host!.newTerminal();
    await t.pump();
    final first = at('/attach');
    final id = host!.terms.single.id;
    SessionTermView view() =>
        host!.buildView(id, mobileKeys: false) as SessionTermView;
    first.out(id, r'$ ');
    await t.pump(const Duration(milliseconds: 100));
    expect(view().attached, isTrue);

    unawaited(first.drop());
    await t.pump();
    expect(host!.attached, isFalse);
    view().onInput(Uint8List.fromList(utf8.encode('rm')));
    view().onResize(90, 20);
    await t.pump(const Duration(milliseconds: 300));
    expect(at('/attach'), isNot(first));
    view().onInput(Uint8List.fromList(utf8.encode('rm')));
    snapshot();
    await t.pump(const Duration(milliseconds: 200));
    expect(host!.attached, isTrue);
    expect(at('/attach').ops, isNot(contains('in $id')));
    expect(at('/attach').ops, contains('resize $id'));
  });

  Future<TerminalHost? Function()> openSession(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    TerminalHost? host;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
          client: client,
          sessionId: 's1',
          title: 'Fix',
          embedded: true,
          onTerminalHost: (h, _) => host = h),
    ));
    await t.pump(const Duration(milliseconds: 500));
    return () => host;
  }

  Future<void> list(WidgetTester t, List<Map<String, Object?>> shells) async {
    at('/attach').say({'op': 'list', 'shells': shells});
    await t.pump(const Duration(milliseconds: 200));
  }

  Future<void> snapshot(WidgetTester t) async {
    at('/attach').say({
      'wire': 'snapshot',
      'session_id': 's1',
      'status': 'idle',
      'events': const [],
    });
    await t.pump(const Duration(milliseconds: 200));
  }

  for (final on in [TargetPlatform.linux, TargetPlatform.android]) {
    for (final shells in [
      <Map<String, Object?>>[],
      [
        {'id': '7', 'alive': true},
        {'id': '0', 'alive': false},
      ],
    ]) {
      desktop('a list of ${shells.length} shells opens no terminal on $on',
          on: on, (t) async {
        final host = await openSession(t);
        await list(t, shells);
        await snapshot(t);
        expect(host()?.terms ?? const [], isEmpty);
        expect(at('/attach').uri.queryParameters['term_inventory'],
            on == TargetPlatform.linux ? '1' : null);
        expect(at('/attach').ops.where((o) => !o.startsWith('null')), isEmpty);
      });
    }
  }

  desktop('the list settles a session terminal before typing reaches it',
      (t) async {
    final host = await openSession(t);
    await list(t, const []);
    await snapshot(t);
    host()!.newTerminal();
    await t.pump();
    final id = host()!.terms.single.id;
    SessionTermView view() =>
        host()!.buildView(id, mobileKeys: false) as SessionTermView;
    // Not listed yet, and still starting.
    await list(t, const []);
    expect(view().ended, isFalse);
    at('/attach').out(id, r'$ ');
    await t.pump(const Duration(milliseconds: 100));

    Future<void> comeBack(List<Map<String, Object?>> shells) async {
      final was = at('/attach');
      unawaited(was.drop());
      await t.pump();
      view().onResize(90, 20);
      await t.pump(const Duration(milliseconds: 1000));
      expect(at('/attach'), isNot(was));
      expect(at('/attach').uri.queryParameters['term_inventory'], '1');
      expect(host()!.attached, isFalse);
      await list(t, shells);
      expect(host()!.attached, isTrue);
      expect(host()!.terms, hasLength(1));
    }

    await comeBack([
      {'id': id, 'alive': true}
    ]);
    expect(view().alive, isTrue);
    expect(at('/attach').ops, contains('resize $id'));

    await comeBack(const []);
    expect(view().ended, isTrue);
    expect(deskTermOutput(view().terminal), contains('[process exited]'));
    view().onInput(Uint8List(1));
    await t.pump();
    expect(at('/attach').ops, isNot(contains('resize $id')));
    expect(at('/attach').ops, isNot(contains('in $id')));
  });

  desktop('the list says which terminals of a closed session still run',
      (t) async {
    final term = ClearScrollTerminal();
    await open(t, sessions: [session(term)]);
    await t.tap(find.byKey(const ValueKey('terminal-session:s1:0')));
    await t.pump(const Duration(milliseconds: 200));
    expect(at('/attach').uri.queryParameters['term_inventory'], '1');
    await list(t, [
      {'id': '0', 'alive': true}
    ]);
    expect(lost, findsNothing);
    // The filter alone.
    expect(find.text('Stopped'), findsOneWidget);
    expect(deskTermOutput(term).trim(), isEmpty);

    await list(t, const []);
    expect(find.text('Stopped'), findsNWidgets(2));
    term.textInput('x');
    await t.pump();
    expect(at('/attach').sent, isEmpty);
  });

  desktop('nothing overflows at 200% in the narrowest list', (t) async {
    await open(t, scale: 2, shells: [
      {'id': '1', 'alive': true},
      {'id': '2', 'alive': false},
    ], sessions: [
      session(ClearScrollTerminal())
    ]);
    expect(t.takeException(), isNull);
  });

  testWidgets('the rail tool opens the page from a fresh start', (t) async {
    final daemon = await t.runAsync(FakeDaemon.start);
    await mountShell(t, daemon!);
    await settle(t);
    await t.tap(find.bySemanticsLabel('Terminal'));
    await settle(t);
    expect(find.byType(DeskTerminalsPage), findsOneWidget);
    expect(find.byKey(const ValueKey('terminals-search-open')), findsOneWidget);
    await closeShell(t);
    await t.runAsync(() => daemon.server.close(force: true));
  });
}
