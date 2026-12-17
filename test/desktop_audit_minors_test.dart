import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifacts_screen.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/screens/sidebar_tiles.dart';
import 'package:snippet/screens/tasks/task_rows.dart';
import 'package:snippet/screens/wake_rows.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';
import 'package:snippet/widgets.dart';

class _EmptyArtifactsClient extends DaemonClient {
  _EmptyArtifactsClient() : super('https://daemon.invalid', 'test');

  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void desktop(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  Future<void> pump(WidgetTester tester, Widget child,
      {Size size = const Size(1000, 700)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: child),
    ));
    await tester.pump();
  }

  desktop('empty artifacts collapses to one empty state', (tester) async {
    await pump(tester, ArtifactsScreen(client: _EmptyArtifactsClient()));
    await tester.pump();

    expect(find.text('No artifacts'), findsOneWidget);
    expect(find.text('Select an artifact'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  desktop('chat markdown table headers align left with an 8px gap to the text',
      (tester) async {
    late BuildContext context;
    await pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 600,
          child: Builder(builder: (c) {
            context = c;
            return MarkdownBody(
              data: 'Before\n\n'
                  '| Owner | Wakes | Next |\n'
                  '|---|---|---|\n'
                  '| Mira | 3 | today 09:00 |\n\n'
                  'After',
              extensionSet: md.ExtensionSet.gitHubFlavored,
              styleSheet: chatMarkdownStyle(c, mine: false),
              builders: {'pre': PreBlockBuilder()},
            );
          }),
        ),
      ),
    );

    expect(
        chatMarkdownStyle(context, mine: false).tableHeadAlign, TextAlign.left);
    final table = tester.getRect(find.byType(Table));
    final header = tester.getRect(find.text('Owner'));
    expect(header.left, closeTo(table.left + 8, 0.5));
    final after = tester.getRect(find.text('After'));
    // 4px block spacing plus the paragraph's own 4px padding.
    expect(after.top - table.bottom, closeTo(8, 0.5));
  });

  desktop('long desktop code shows an end fade only while scrolled away',
      (tester) async {
    final longLine = 'final value = \'${'x' * 240}\';';
    await pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 520,
          child: Builder(builder: (c) {
            return MarkdownBody(
              data: '```dart\n$longLine\n```',
              extensionSet: md.ExtensionSet.gitHubFlavored,
              styleSheet: chatMarkdownStyle(c, mine: false),
              builders: {'pre': PreBlockBuilder()},
            );
          }),
        ),
      ),
    );
    await tester.pump();

    final body = find.byType(MarkdownBody);
    final scroll = tester.widget<SingleChildScrollView>(find
        .descendant(of: body, matching: find.byType(SingleChildScrollView))
        .first);
    expect(scroll.controller!.position.maxScrollExtent, greaterThan(1));
    expect(find.descendant(of: body, matching: find.byType(ShaderMask)),
        findsOneWidget);

    scroll.controller!.jumpTo(scroll.controller!.position.maxScrollExtent);
    expect(scroll.controller!.position.pixels,
        scroll.controller!.position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(scroll.controller!.position.pixels,
        scroll.controller!.position.maxScrollExtent);
  });

  desktop('sidebar section title and link targets are at least 24px high',
      (tester) async {
    await pump(
      tester,
      SizedBox(
        width: 240,
        child: SidebarSectionHeader(
          'Agents',
          onToggle: () {},
          link: 'View all',
          onLink: () {},
        ),
      ),
    );

    final titleTarget = find.ancestor(
      of: find.text('Agents'),
      matching: find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.minHeight == 24),
    );
    expect(titleTarget, findsOneWidget);
    expect(tester.getSize(titleTarget).height, greaterThanOrEqualTo(24));
    final linkText = find.text('View all');
    final linkContainer = tester.widget<Container>(
      find.ancestor(of: linkText, matching: find.byType(Container)).first,
    );
    expect(linkContainer.constraints?.minHeight, 24);
  });

  desktop('tab close and task status controls meet the 24px desktop minimum',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    final tab = ShellTab.session(
      client: client,
      instanceUrl: 'https://daemon.invalid',
      sessionId: 's1',
      title: 'Session',
    );
    final task = TaskItem.fromJson(
        {'id': 't-1', 'title': 'Desktop task', 'status': 'todo'});
    await pump(
      tester,
      Column(children: [
        TopWorkspaceTabChip(
          tab: tab,
          isActive: true,
          status: null,
          canClose: true,
          onTap: () {},
          onClose: () {},
        ),
        DenseTaskRow(task: task, onTap: () {}, onStatus: (_) {}),
      ]),
    );

    expect(
      find.descendant(
        of: find.byType(TopWorkspaceTabChip),
        matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 24 && w.height == 24),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(DenseTaskRow),
        matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 24 && w.height == 32),
      ),
      findsOneWidget,
    );
  });

  desktop('pending wake state uses neutral ink and tone', (tester) async {
    await pump(tester, const SizedBox.shrink());
    expect(wakeStatusTone(WakeStatus.pending), Tone.neutral);
    expect(wakeStatusInk(WakeStatus.pending), AppColors.fg2);
  });
}
