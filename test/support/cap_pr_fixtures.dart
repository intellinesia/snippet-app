// Pull request test data for the desktop captures: a list across states,
// a detail with reviews, comments, commits, checks and a thread, and a diff.

const prDiff = r'''diff --git a/lib/screens/sidebar.dart b/lib/screens/sidebar.dart
index 1a2b3c4..5d6e7f8 100644
--- a/lib/screens/sidebar.dart
+++ b/lib/screens/sidebar.dart
@@ -12,14 +12,17 @@ class Sidebar extends StatelessWidget {
   @override
   Widget build(BuildContext context) {
-    const rowHeight = 40.0;
-    const gap = 12.0;
+    // Rows are 36 tall with 8 between them, as the spec asks.
+    const rowHeight = 36.0;
+    const gap = 8.0;
     return LayoutBuilder(builder: (context, box) {
-      if (box.maxWidth < 300) return const _Icons();
+      if (box.maxWidth < 320) return const _Icons();
       return ListView(
         padding: const EdgeInsets.symmetric(vertical: gap),
         children: [
+          const SectionHeader('Needs you'),
           for (final s in sessions) SidebarRow(s, height: rowHeight),
+          const SectionHeader('Earlier today'),
         ],
       );
     });
   }
diff --git a/lib/screens/section_header.dart b/lib/screens/section_header.dart
new file mode 100644
index 0000000..9a8b7c6
--- /dev/null
+++ b/lib/screens/section_header.dart
@@ -0,0 +1,14 @@
+import 'package:flutter/material.dart';
+
+/// A pinned header over a group of sidebar rows.
+class SectionHeader extends StatelessWidget {
+  const SectionHeader(this.label, {super.key});
+  final String label;
+
+  @override
+  Widget build(BuildContext context) => Padding(
+        padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
+        child: Text(label, style: Theme.of(context).textTheme.labelSmall),
+      );
+}
+
diff --git a/test/sidebar_test.dart b/test/sidebar_test.dart
index 3c4d5e6..7f8a9b0 100644
--- a/test/sidebar_test.dart
+++ b/test/sidebar_test.dart
@@ -40,4 +40,6 @@ void main() {
   testWidgets('sidebar rows', (t) async {
     await t.pumpWidget(app());
-    expect(t.getSize(find.byType(SidebarRow).first).height, 40);
+    expect(t.getSize(find.byType(SidebarRow).first).height, 36);
+    expect(find.text('Needs you'), findsOneWidget);
+    expect(find.text('Earlier today'), findsOneWidget);
   });
diff --git a/lib/screens/old_sidebar.dart b/lib/screens/old_sidebar.dart
deleted file mode 100644
index 2b3c4d5..0000000
--- a/lib/screens/old_sidebar.dart
+++ /dev/null
@@ -1,6 +0,0 @@
-import 'package:flutter/material.dart';
-
-/// The sidebar before the redesign.
-class OldSidebar extends StatelessWidget {
-  const OldSidebar({super.key});
-}
''';

String _ago(int mins) => DateTime.now()
    .toUtc()
    .subtract(Duration(minutes: mins))
    .toIso8601String();

List<Map<String, dynamic>> _checks(String state) => [
      {'name': 'analyze', 'workflowName': 'CI', 'status': 'COMPLETED', 'conclusion': 'SUCCESS'},
      {'name': 'test (macos)', 'workflowName': 'CI', 'status': 'COMPLETED', 'conclusion': state == 'fail' ? 'FAILURE' : 'SUCCESS'},
      {'name': 'test (linux)', 'workflowName': 'CI', 'status': state == 'run' ? 'IN_PROGRESS' : 'COMPLETED', 'conclusion': state == 'run' ? '' : 'SUCCESS'},
    ];

Map<String, dynamic> _summary(int n, String title, String author, String head,
        {String state = 'OPEN', bool draft = false, String decision = 'REVIEW_REQUIRED', String checks = 'ok', int add = 24, int del = 10, int mins = 30}) =>
    {
      'number': n,
      'title': title,
      'author': {'login': author},
      'headRefName': head,
      'baseRefName': 'main',
      'isDraft': draft,
      'state': state,
      'reviewDecision': decision,
      'statusCheckRollup': _checks(checks),
      'additions': add,
      'deletions': del,
      'updatedAt': _ago(mins),
      'url': 'https://github.com/intellinesia/snippet-app/pull/$n',
      'reviewRequests': [
        {'login': 'reviewer'}
      ],
    };

List<Map<String, dynamic>> prList(String filter) => [
      if (filter != 'closed') ...[
        _summary(362, 'Sidebar rows at 36px with pinned section headers', 'snipextt', 'sidebar-polish', mins: 12),
        _summary(359, 'iOS runner and icons', 'snippet-bot', 'ios-runner', checks: 'fail', decision: 'CHANGES_REQUESTED', add: 310, del: 42, mins: 95),
        _summary(358, 'Websocket reconnect after the Mac wakes', 'snipextt', 'ws-wake', checks: 'run', decision: '', add: 58, del: 21, mins: 240),
        _summary(355, 'Draft: voice notes in the composer', 'snipextt', 'voice-notes', draft: true, decision: '', add: 820, del: 96, mins: 1440),
      ] else ...[
        _summary(351, 'Release notes for alpha.19', 'snipextt', 'notes-19', state: 'MERGED', decision: 'APPROVED', mins: 3000),
        _summary(349, 'Old sidebar experiment', 'snipextt', 'sidebar-old', state: 'CLOSED', decision: '', mins: 5000),
      ],
    ];

Map<String, dynamic> prDetail(int n) => n == 359 ? _failing() : _detail();

/// #359: a check failed, it conflicts with main, and changes were asked for.
Map<String, dynamic> _failing() => {
      ..._summary(359, 'iOS runner and icons', 'snippet-bot', 'ios-runner', checks: 'fail', decision: 'CHANGES_REQUESTED', add: 310, del: 42, mins: 95),
      'body': 'Adds the iOS runner target and the new app icon set at every size Xcode asks for.',
      'mergeable': 'CONFLICTING',
      'mergeStateStatus': 'DIRTY',
      'createdAt': _ago(400),
      'headRefOid': 'c0ffee1',
      'reviewRequests': const [],
      'files': const [
        {'path': 'ios/Runner/Info.plist', 'additions': 6, 'deletions': 2, 'changeType': 'MODIFIED'},
      ],
      'commits': [
        {'oid': 'c0ffee1234', 'messageHeadline': 'iOS runner and icons', 'authors': [{'login': 'snippet-bot'}], 'committedDate': _ago(400)},
      ],
      'reviews': [
        {'id': 'r2', 'author': {'login': 'reviewer'}, 'state': 'CHANGES_REQUESTED', 'body': 'The 1024 icon still has an alpha channel, and App Store Connect will refuse it.', 'submittedAt': _ago(200)},
      ],
      'comments': const [],
      'threads': const [],
    };

Map<String, dynamic> _detail() => {
      ..._summary(362, 'Sidebar rows at 36px with pinned section headers', 'snipextt', 'sidebar-polish', mins: 12),
      'body': 'Rows are 36px tall with 8px gaps, and the sidebar folds to its icons under 320px.\n\nSection headers stay pinned while the list scrolls. Tests cover both widths in dark and light.',
      'mergeable': 'MERGEABLE',
      'mergeStateStatus': 'BLOCKED',
      'createdAt': _ago(180),
      'headRefOid': 'a1b2c3d',
      'files': const [
        {'path': 'lib/screens/sidebar.dart', 'additions': 7, 'deletions': 3, 'changeType': 'MODIFIED'},
        {'path': 'lib/screens/section_header.dart', 'additions': 14, 'deletions': 0, 'changeType': 'ADDED'},
        {'path': 'test/sidebar_test.dart', 'additions': 3, 'deletions': 1, 'changeType': 'MODIFIED'},
        {'path': 'lib/screens/old_sidebar.dart', 'additions': 0, 'deletions': 6, 'changeType': 'DELETED'},
      ],
      'commits': [
        {'oid': 'f1e2d3c4b5', 'messageHeadline': 'Sidebar rows at 36px with 8px gaps', 'authors': [{'login': 'snipextt'}], 'committedDate': _ago(170)},
        {'oid': 'a9b8c7d6e5', 'messageHeadline': 'Pinned section headers', 'authors': [{'login': 'snipextt'}], 'committedDate': _ago(120)},
        {'oid': 'a1b2c3d4e5', 'messageHeadline': 'Fold to icons under 320px', 'authors': [{'login': 'snipextt'}], 'committedDate': _ago(40)},
      ],
      'reviews': [
        {'id': 'r1', 'author': {'login': 'reviewer'}, 'state': 'COMMENTED', 'body': 'Looks close. One question on the gap.', 'submittedAt': _ago(90)},
      ],
      'comments': [
        {'author': {'login': 'snippet-bot'}, 'body': 'All three widths pass in dark and light.', 'createdAt': _ago(60)},
      ],
      'threads': [
        {
          'id': 't1',
          'path': 'lib/screens/sidebar.dart',
          'line': 16,
          'side': 'RIGHT',
          'resolved': false,
          'outdated': false,
          'comments': [
            {'id': 1, 'body': 'Can the 8 come from the spacing tokens instead?', 'author': 'reviewer', 'created_at': _ago(90), 'review_id': 'r1'}
          ],
        }
      ],
    };

Map<String, dynamic> githubStatus() => {
      'available': true,
      'repo': 'intellinesia/snippet-app',
      'url': 'https://github.com/intellinesia/snippet-app',
      'viewer': 'snipextt',
      'permission': 'ADMIN',
      'merge_methods': {'squash': true, 'merge': true, 'rebase': false},
      'auto_merge': true,
    };
