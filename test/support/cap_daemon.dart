// Sample data for a whole desktop: sessions, chats, lanes, pull requests,
// tasks and settings, served by a loopback daemon. Tests pick what the
// data holds with [capFlags].
// Screen captures for the desktop redesign. Not part of the suite.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'cap_pr_fixtures.dart' as pr;
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'agent_shell_harness.dart' show agentJson;

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000; // seconds

Map<String, dynamic> _ev(String kind, Map<String, dynamic> m) =>
    {'kind': kind, ...m};

List<Map<String, dynamic>> leadEvents() => [
      _ev('user_input', {'text': 'What needs me tonight?'}),
      _ev('assistant_text', {
        'text':
            'One thing needs you, and two agents are working.\n\n**Rust PR Reviewer** finished checks on *Add iOS runner and icons* (#359). It wants your OK to merge into main.\n\n**Snippet** is on the desktop sidebar polish, 2 of 4 lanes done.\n\n**Docs Writer** is drafting the alpha.19 release notes.'
      }),
      _ev('user_input', {'text': 'Merge it after Snippet lands the sidebar.'}),
      _ev('assistant_text', {
        'text':
            'Got it. I will hold #359 until the sidebar branch merges, then merge it and tell you.'
      }),
    ];

List<Map<String, dynamic>> polishEvents() => [
      _ev('user_input', {'text': 'Tighten the desktop sidebar rows and check the 320px layout.'}),
      _ev('assistant_text', {'text': 'On it. I will start with the row spacing, then send you screenshots.'}),
      if (capFlags.contains('NOTE'))
        _ev('system_decision', {'step': 'turn_restarted', 'reasoning': 'Claude Code went silent for 10 minutes mid-turn, so it was restarted and asked to carry on.'}),
      _ev('tool_call', {'tool_name': 'search_content', 'arguments': {'pattern': 'SidebarRow', 'path': 'lib'}}),
      _ev('tool_result', {'tool_name': 'search_content', 'result': {'data': {'matches': [
        {'path': 'lib/screens/sidebar.dart', 'line': 120, 'text': 'class SidebarRow extends StatelessWidget {'},
        {'path': 'lib/screens/sidebar.dart', 'line': 410, 'text': '      SidebarRow(item: item, selected: picked),'},
      ]}}}),
      _ev('tool_call', {'tool_name': 'read_file', 'arguments': {'path': 'lib/screens/sidebar.dart', 'start_line': 110, 'end_line': 130}}),
      _ev('tool_result', {'tool_name': 'read_file', 'result': {'data': {'content': 'class SidebarRow extends StatelessWidget {\n  const SidebarRow({super.key, required this.item});\n  final SidebarItem item;\n\n  @override\n  Widget build(BuildContext context) => Padding(\n        padding: const EdgeInsets.symmetric(vertical: 6),\n        child: Text(item.title),\n      );\n}'}}}),
      _ev('tool_call', {'tool_name': 'code_run', 'arguments': {'code': "const pr = await bash({command: 'gh pr view 373 --json state'});\nawait task.post({kind: 'result', body: 'PR 373 passes review'});\nawait task.review({verdict: 'approve'});\nreturn {state: pr.data.stdout.trim()};"}}),
      _ev('tool_call', {'tool_name': 'post_task_coordination', 'arguments': {'kind': 'result', 'body': 'PR 373 passes review'}}),
      _ev('tool_result', {'tool_name': 'post_task_coordination', 'result': {'status': 'success', 'data': {'posted': true}}}),
      _ev('tool_call', {'tool_name': 'submit_review', 'arguments': {'verdict': 'approve'}}),
      _ev('tool_result', {'tool_name': 'submit_review', 'result': {'status': 'success', 'data': {'recorded': true}}}),
      _ev('tool_result', {'tool_name': 'code_run', 'result': {'schema_version': 1, 'status': 'success', 'data': {'status': 'completed', 'run_id': 'a1b2c3d4e5f6', 'result': {'state': 'MERGED'}, 'calls': 3, 'logs': ['checked PR 373']}}}),
      _ev('tool_call', {'tool_name': 'change_files', 'arguments': {'path': 'lib/screens/sidebar.dart', 'action': 'replace', 'find': '        padding: const EdgeInsets.symmetric(vertical: 6),\n        child: Text(item.title),', 'with': '        padding: const EdgeInsets.symmetric(vertical: 4),\n        child: Text(item.title, maxLines: 1),'}}),
      _ev('tool_result', {'tool_name': 'change_files', 'result': {'status': 'ok'}}),
      _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter test test/sidebar_test.dart'}}),
      _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 1, 'stdout': '00:02 +3: sidebar rows are 36px\n00:03 +3 -1: sidebar collapses under 320px [E]\n  Expected: <320.0>\n    Actual: <336.0>\n00:03 +3 -1: Some tests failed.'}}}),
      _ev('tool_call', {'tool_name': 'web_search', 'arguments': {'query': 'flutter LayoutBuilder collapse sidebar breakpoint'}}),
      _ev('tool_result', {'tool_name': 'web_search', 'result': {'data': {'results': [
        {'title': 'LayoutBuilder class - widgets library', 'url': 'https://api.flutter.dev/flutter/widgets/LayoutBuilder-class.html'},
      ]}}}),
      _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter test test/sidebar_test.dart'}}),
      _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': '00:03 +4: All tests passed!'}}}),
      _ev('agent_message', {'agent_id': 'docs', 'body': 'Can you send me the final row heights for the release notes?\nI want to quote them exactly.'}),
      _ev('model_error', {'message': 'The model is overloaded. Retrying in 20 seconds.'}),
      if (capFlags.contains('STACK')) ...[
        for (final f in const [
          ('sidebar-320.png', 'The sidebar at 320px'),
          ('sidebar-dark.png', 'Dark, with the agent rows'),
          ('headers-pinned.png', 'Headers pinned while scrolling'),
          ('group-light.png', 'Group chat in light'),
          ('prs.png', 'Pull requests'),
          ('settings.png', 'Settings'),
          ('tasks.png', 'Tasks'),
          ('release-notes.md', 'Release notes draft'),
          ('sidebar-report.pdf', 'Spacing report'),
          ('preview.html', 'Interactive preview'),
        ])
          _ev('file_presented', {'path': '/home/saurav/snippet-app/shots/${f.$1}', 'caption': f.$2}),
      ] else
        _ev('file_presented', {'path': '/home/saurav/snippet-app/shots/sidebar-320.png', 'caption': 'The sidebar at 320px'}),
      _ev('assistant_text', {'text': 'Row spacing and the 320px layout are done, and the sidebar tests pass. Next I am adding section headers.'}),
      _ev('turn_changes', {'status': 'done', 'add': 58, 'del': 14, 'total_files': 2, 'files': [
        {'path': 'lib/screens/sidebar.dart', 'add': 40, 'del': 12},
        {'path': 'test/sidebar_test.dart', 'add': 18, 'del': 2},
      ]}),
      if (capFlags.contains('BUSY')) ...[
        _ev('user_input', {'text': 'Add the section headers and keep them pinned.'}),
        _ev('assistant_text', {'text': 'Adding the headers now. I will reuse the list header style.'}),
        if (capFlags.contains('NOTES')) ...[
          _ev('agent_message', {'agent_id': 'reviewer', 'body': 'Heads up: #359 touches sidebar_tiles.dart too. Rebase before you push so the header change does not conflict.'}),
          _ev('agent_message', {'agent_id': 'docs', 'outbound': true, 'body': 'Rows are 36px tall with 8px gaps, and the sidebar folds to icons under 320px. Headers land next.'}),
        ],
        for (final (t, a, r) in const [
          ('read_file', {'path': 'lib/screens/sidebar_header.dart'}, {'data': {'content': 'a\nb\nc'}}),
          ('search_content', {'pattern': 'SliverPersistentHeader', 'path': 'lib'}, {'data': {'count': 4}}),
          ('change_files', {'path': 'lib/screens/sidebar.dart', 'action': 'replace', 'find': 'a', 'with': 'b\nc'}, {'status': 'ok'}),
          ('change_files', {'path': 'lib/screens/sidebar_header.dart', 'action': 'replace', 'find': 'x', 'with': 'y\nz\nw'}, {'status': 'ok'}),
          ('bash', {'command': 'flutter analyze lib/screens'}, {'data': {'exit_code': 0, 'stdout': 'No issues found!'}}),
          ('bash', {'command': 'flutter test test/sidebar_test.dart'}, {'data': {'exit_code': 1, 'stdout': '00:02 +5 -1: headers stay pinned [E]\n  Expected: <0.0>\n    Actual: <36.0>\nsidebar_test.dart:142'}}),
          ('read_file', {'path': 'test/sidebar_test.dart'}, {'data': {'content': 'x\ny'}}),
          ('change_files', {'path': 'lib/screens/sidebar.dart', 'action': 'replace', 'find': 'q', 'with': 'r'}, {'status': 'ok'}),
          ('bash', {'command': 'flutter test test/sidebar_test.dart'}, {'data': {'exit_code': 0, 'stdout': 'All tests passed!'}}),
        ]) ...[
          _ev('tool_call', {'tool_name': t, 'arguments': a}),
          _ev('tool_result', {'tool_name': t, 'result': r}),
        ],
        _ev('assistant_text', {'text': 'The headers are in and stay pinned. One test failed on the first try, and passes now.'}),
        if (capFlags.contains('NOTES')) ...[
          _ev('agent_message', {'agent_id': 'agent:acra', 'body': 'Lane map is up: credential redaction owns src/harness, memory work owns src/memory. No overlap.'}),
          _ev('agent_message', {'agent_id': 'agent:acra', 'body': 'One more: the review lane on 6f44f301 still holds 6.8G in /tmp.'}),
          _ev('agent_message', {'agent_id': 'acra', 'outbound': true, 'body': 'Thanks. Stop that run and move its target to disk.'}),
          _ev('agent_message', {'agent_id': 'acra', 'body': 'Done. /tmp is back to 9G free.'}),
        ],
        _ev('user_input', {'text': 'Great. Check the light theme too.'}),
        for (final (t, a, r) in const [
          ('bash', {'command': 'flutter test test/sidebar_light_test.dart'}, {'data': {'exit_code': 0, 'stdout': 'All tests passed!'}}),
          ('read_file', {'path': 'lib/theme.dart'}, {'data': {'content': 'x'}}),
          ('web_search', {'query': 'flutter contrast ratio light theme'}, {'data': {'results': [{'url': 'x'}, {'url': 'y'}]}}),
        ]) ...[
          _ev('tool_call', {'tool_name': t, 'arguments': a}),
          _ev('tool_result', {'tool_name': t, 'result': r}),
        ],
        _ev('assistant_text', {'text': 'Light looks right: every row holds 4.5 to 1. Pushing the branch next.'}),
        if (capFlags.contains('LANES')) ...[
          _ev('agent_message', {'agent_id': 'lane «Row spacing»', 'body': 'Rows are 36px tall now with 8px gaps; the list keeps its scroll position when a row grows.'}),
          _ev('agent_message', {'agent_id': 'lane «320px layout»', 'body': 'The sidebar folds to icons under 320px and the tooltips show the full names on hover.'}),
          _ev('agent_message', {'agent_id': 'lane «Row spacing»', 'body': 'Also fixed the hover colour on the last row, which was a shade lighter than the rest.'}),
          _ev('agent_message', {'agent_id': 'lane «Screenshots»', 'body': 'Light and dark screenshots of every width are in the folder now.'}),
          if (capFlags.contains('MIXED')) ...[
            _ev('profile_switched', {'from': 'opus', 'to': 'gpt-astra'}),
            _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'git status'}}),
            _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0}}}),
            _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter analyze'}}),
            _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 1, 'stderr': '2 issues found'}}}),
          ],
          _ev('agent_message', {'agent_id': 'lane «Section headers»', 'body': 'Should the section headers stay pinned while the list scrolls, or scroll away with their rows?'}),
          _ev('profile_switched', {'from': 'gpt-astra', 'to': 'opus'}),
          _ev('agent_message', {'agent_id': 'lane «Icon export»', 'body': 'The icon export failed: the build machine has no rsvg-convert, so no PNGs were written.'}),
          _ev('assistant_text', {'text': 'Short reply.'}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'git push origin sidebar-polish'}}),
          _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0}}}),
          _ev('assistant_text', {'text': 'The headers question is with the lane. I pushed the branch so the review can start, and I will rerun the screenshots once the icons export; the reviewer has the link and the light theme notes.'}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': "for f in test/*_test.dart; do flutter test \$f || break; done"}}),
        ],
        if (capFlags.contains('NOTES'))
          _ev('agent_message', {'agent_id': 'reviewer', 'body': 'Approved.'}),
        if (capFlags.contains('MESSY')) ...[
          // A messy lead chat, as the real ones run: agents messaging both
          // ways between runs with no message in between, a run of one step
          // and one of fifty, long commands and ids, failures, notes, an
          // owed reply cut by the service, nested lists and code.
          _ev('user_input', {'text': 'Ship #373 to main once the reviewer and the disk lane are happy. Watch the Android build too.'}),
          _ev('assistant_text', {'text': 'On it. I will check the review, the disk lane and the Android build, then merge.'}),
          _ev('tool_call', {'tool_name': 'read_task', 'arguments': {'task_id': '561a550c-13e0-4cd5-a956-9b8706e2f1aa'}}),
          _ev('tool_result', {'tool_name': 'read_task', 'result': {'data': {'title': 'Fix fail-open credential redaction on malformed headers'}}}),
          _ev('agent_message', {'agent_id': 'acra', 'body': 'The rust lane is green. Disk lane still holds 6.8G in /tmp from 6f44f301.'}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'cd /home/snippet/code/snippet-service && gh pr view 373 --json state,mergeable,statusCheckRollup --jq .state'}}),
          _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': 'OPEN'}}}),
          _ev('tool_call', {'tool_name': 'read_chat', 'arguments': {'task': 'task:561a550c-13e0-4cd5-a956-9b8706e2f1aa'}}),
          _ev('tool_result', {'tool_name': 'read_chat', 'result': {'data': {'messages': 3}}}),
          _ev('agent_message', {'agent_id': 'acra', 'outbound': true, 'body': 'Please clear /tmp on the disk lane and tell me when it is under 2G.'}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': "python3 - <<'PY'\nimport json,sys\nprint(json.load(open('/tmp/lanes.json'))['disk'])\nPY"}}),
          _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': '6.8G'}}}),
          _ev('agent_message', {'agent_id': 'reviewer', 'body': 'Review done on #373: two nits, no blockers. Approving.'}),
          for (var i = 0; i < 5; i++) ...[
            _ev('tool_call', {'tool_name': i.isEven ? 'read_file' : 'bash', 'arguments': i.isEven ? {'path': 'android/app/src/main/kotlin/com/snippet/app/MainActivity$i.kt'} : {'command': 'C=61da4a3c690e0b30923efeb5590d05d795b037bf; git checkout -q --detach \$C && git rev-parse HEAD && ./gradlew assembleRelease --stacktrace --no-daemon -Pflavor=prod'}}),
            _ev('tool_result', {'tool_name': i.isEven ? 'read_file' : 'bash', 'result': i.isEven ? {'data': {'content': 'a\nb'}} : {'data': {'exit_code': 0, 'stdout': '61da4a3c690e0b30923efeb5590d05d795b037bf'}}}),
          ],
          _ev('agent_message', {'agent_id': 'acra', 'body': 'Done. /tmp is at 1.4G now.'}),
          _ev('assistant_text', {'text': 'Here is where it stands:\n\n1. **Review:** approved, with two nits:\n   - rename `redact_headers` to `redact_header_values`\n   - add a test for an empty `Authorization` header\n2. **Disk lane:** cleared to 1.4G.\n3. **Android:** the release build passes.\n\n```rust\nfn redact_header_values(h: &mut HeaderMap) {\n    for v in h.values_mut() { *v = HeaderValue::from_static("[redacted]"); }\n}\n```\n\nShould I merge #373 into main?'}),
          _ev('user_input', {'text': '<owed_reply from="agent:acra" thread_id="dm:acra" event_id="e991" waiting_minutes="42"><note>This question or blocker is still waiting.</note><body>Can you confirm the disk lane should keep the 6f44f301 artefacts for the bisect, or can I drop them? They are 4.1G and the next build needs room on the volume, which is down to the last few gigabytes (65G of 70G used) and the review lane writes its own target dir there as well, so if we keep both the next nightly will fail with no space left on device before it reaches the Android step, which is what happened on Monday when the volume filled and the whole run had to start again from the top</body></owed_reply>'}),
          _ev('system_decision', {'step': 'turn_restarted', 'reasoning': 'Claude Code went silent for 10 minutes mid-turn, so it was restarted and asked to carry on.'}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'df -h /home'}}),
          _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': '/dev/vda 70G 65G 5G 93% /home'}}}),
          for (var i = 0; i < 50; i++) ...[
            _ev('tool_call', {'tool_name': i % 3 == 0 ? 'read_file' : i % 3 == 1 ? 'change_files' : 'bash', 'arguments': i % 3 == 0 ? {'path': 'src/harness/redact_$i.rs'} : i % 3 == 1 ? {'path': 'src/harness/redact_$i.rs', 'action': 'replace', 'find': 'a', 'with': 'b\nc'} : {'command': 'cargo test -p harness redact_$i -- --nocapture'}}),
            _ev('tool_result', {'tool_name': i % 3 == 0 ? 'read_file' : i % 3 == 1 ? 'change_files' : 'bash', 'result': i % 3 == 2 && i == 20 ? {'data': {'exit_code': 101, 'stdout': "thread 'redact_20' panicked at src/harness/redact_20.rs:41:5:\nassertion failed: out.contains(\"[redacted]\")"}} : i % 3 == 0 ? {'data': {'content': 'x'}} : i % 3 == 1 ? {'status': 'ok'} : {'data': {'exit_code': 0, 'stdout': 'test result: ok. 1 passed'}}}),
          ],
          _ev('file_presented', {'path': '/home/saurav/snippet-app/shots/missing-android-build.png', 'caption': 'Android release build'}),
          _ev('turn_changes', {'status': 'done', 'add': 412, 'del': 97, 'total_files': 16, 'files': [
            for (var i = 0; i < 16; i++)
              {'path': i < 12 ? 'src/harness/redact_$i.rs' : 'android/app/src/main/kotlin/com/snippet/app/very/long/package/name/MainActivity$i.kt', 'add': 10 + i * 3, 'del': i},
          ]}),
          _ev('assistant_text', {'text': 'The redaction fix is in, and 49 of 50 test runs passed on the first try. The one that failed now passes.'}),
          _ev('artifact_presented', {'id': 'art-shot', 'version': 1, 'title': 'Transcript C, agent chat', 'artifact_kind': 'image'}),
          if (!capFlags.contains('LONEPIC')) ...[
            _ev('artifact_presented', {'id': 'art-page', 'version': 2, 'title': 'Cadence setup directions', 'artifact_kind': 'html'}),
            _ev('artifact_presented', {'id': 'art-doc', 'version': 1, 'title': 'Release notes for alpha.19', 'artifact_kind': 'markdown'}),
            _ev('artifact_presented', {'id': 'art-code', 'version': 1, 'title': 'redact.rs', 'artifact_kind': 'code'}),
          ],
          _ev('assistant_text', {'text': 'The four are above. One more:'}),
          _ev('artifact_presented', {'id': 'art-table', 'version': 1, 'title': 'Test runs by lane', 'artifact_kind': 'csv'}),
          if (const int.fromEnvironment('LIVE') != 1) ...[
            _ev('user_input', {'text': '<reaction from="agent:cadence" emoji="check" to_message="evt-41"><note>Acknowledgment only; it does not answer a question or authorize action.</note></reaction>'}),
            _ev('agent_message', {'agent_id': 'docs', 'body': 'I added #373 to the release notes under Security.'}),
            _ev('user_input', {'text': '<reaction from="agent:snippet" emoji="check" to_message="evt-42"><note>Acknowledgment only; it does not answer a question or authorize action.</note></reaction>'}),
            _ev('agent_message', {'agent_id': 'acra', 'body': 'Bisect artefacts kept on the big volume.'}),
          ],
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter build apk --release --target-platform android-arm64 --split-per-abi'}}),
          if (const int.fromEnvironment('LIVE') >= 2) ...[
            _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': 'Built build/app/outputs/flutter-apk/app-arm64-v8a-release.apk'}}}),
            _ev('agent_message', {'agent_id': 'reviewer', 'body': 'Release notes look right. Ship when the APK is up.'}),
            _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'gh release upload v0.19.0 build/app/outputs/flutter-apk/app-arm64-v8a-release.apk'}}),
          ],
          if (const int.fromEnvironment('LIVE') >= 3) ...[
            _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': ''}}}),
            _ev('assistant_text', {'text': 'The APK is built and attached to the v0.19.0 release.'}),
          ],
        ],
        if (capFlags.contains('LONG120')) ...[
          // A long run: 120 steps in turns of reads, edits and commands,
          // with two failed test runs.
          for (var i = 0; i < 120; i++) ...[
            if (i == 47 || i == 95) ...[
              _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter test test/sidebar_${i}_test.dart'}}),
              _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 1, 'stdout': '00:02 +5 -1: rows hold 36px [E]\n  Expected: <36.0>\n    Actual: <40.0>'}}}),
            ] else if ((i ~/ 12) % 3 == 0) ...[
              _ev('tool_call', {'tool_name': 'read_file', 'arguments': {'path': 'lib/screens/sidebar_part_$i.dart'}}),
              _ev('tool_result', {'tool_name': 'read_file', 'result': {'data': {'content': 'a\nb\nc'}}}),
            ] else if ((i ~/ 12) % 3 == 1) ...[
              _ev('tool_call', {'tool_name': 'change_files', 'arguments': {'path': 'lib/screens/sidebar_part_$i.dart', 'action': 'replace', 'find': 'a\nb', 'with': 'b\nc\nd\ne'}}),
              _ev('tool_result', {'tool_name': 'change_files', 'result': {'status': 'ok'}}),
            ] else ...[
              _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter analyze lib/screens/sidebar_part_$i.dart'}}),
              _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': 'No issues found!'}}}),
            ],
          ],
          _ev('assistant_text', {'text': 'All 40 sidebar parts are tidied. Two test runs failed on the way, and both pass now.'}),
        ],
        if (capFlags.contains('LONG')) ...[
          _ev('tool_call', {'tool_name': 'read_file', 'arguments': {'path': 'docs/sidebar.md'}}),
          _ev('tool_result', {'tool_name': 'read_file', 'result': {'data': {'content': 'x'}}}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter test'}}),
          _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': 'All tests passed!'}}}),
          _ev('assistant_text', {'text': 'Here is what changed in the sidebar, so you can check it before I push. The rows are 36 pixels tall instead of 40, with the title and the second line closer together, and the section headers stay pinned while the list scrolls under them. Below 320 pixels the sidebar folds to its icons, and the tests now cover both widths in dark and light, with the pinned headers checked at the top, the middle and the end of a long list.'}),
        ],
        if (capFlags.contains('RUNNING')) ...[
          _ev('tool_call', {'tool_name': 'read_file', 'arguments': {'path': 'test/sidebar_light_test.dart'}}),
          _ev('tool_result', {'tool_name': 'read_file', 'result': {'data': {'content': 'x'}}}),
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'flutter test test/sidebar_light_test.dart'}}),
          if (capFinished) ...[
            _ev('tool_result', {'tool_name': 'bash', 'result': {'data': {'exit_code': 0, 'stdout': 'All tests passed!'}}}),
            _ev('assistant_text', {'text': 'The light theme tests pass too. Pushing the branch now.'}),
          ],
        ],
      ],
      if (_ask.isNotEmpty) ...[
        _ev('user_question', {'questions': {'questions': [
          {'id': 'q0', 'text': 'Should the section headers stay pinned while you scroll?'}
        ]}}),
        _ev('user_input', {'text': 'Should the section headers stay pinned while you scroll?\n→ Yes, keep them pinned'}),
        if (capFlags.contains('STACK'))
          _ev('file_presented', {'path': '/home/saurav/snippet-app/shots/headers-pinned.png', 'caption': 'Pinned headers'}),
        _ev('assistant_text', {'text': 'Pinned it is. I will push the branch once the tests pass.'}),
        if (capFlags.contains('NOTES'))
          _ev('agent_message', {'agent_id': 'reviewer', 'body': 'Is the sidebar branch ready for review? I can take it right after #359.'}),
        _ev('decision', {'request': 'approval', 'outcome': 'approved', 'by': 'user', 'tool_name': 'bash', 'summary': 'flutter test', 'at': _now - 400}),
        _ev('decision', {'request': 'approval', 'outcome': 'denied', 'by': 'lead', 'tool_name': 'bash', 'summary': 'git push --force origin main', 'at': _now - 300}),
        if (_ask == 'approval')
          _ev('tool_call', {'tool_name': 'bash', 'arguments': {'command': 'git push origin sidebar-polish'}}),
        if (_ask == 'approval')
          _ev('approval_request', {'tool_name': 'bash', 'request_id': 'r1', 'summary': 'git push origin sidebar-polish', 'reason': 'Push the finished sidebar branch so you can review it.', 'index': 1, 'total': 1}),
      ],
    ];

String get _ask => capAsk;

String _ago(int mins) => DateTime.now()
    .toUtc()
    .subtract(Duration(minutes: mins))
    .toIso8601String();

Map<String, dynamic> polishExtras() => {
      'title': 'Desktop sidebar polish',
      'total_tokens': 184200,
      'prompt_tokens': 162400,
      'completion_tokens': 21800,
      'cache_read_tokens': 120300,
      'last_prompt_tokens': 61200,
      'context_window': 200000,
      'rate_limit': {
        'primary': {'used_percent': 34, 'window_minutes': 300, 'resets_at': _now + 7200},
        'secondary': {'used_percent': 12, 'window_minutes': 10080, 'resets_at': _now + 400000},
      },
      'lanes': [
        {'id': 'l1', 'title': 'Row spacing', 'status': 'done', 'started_at': _ago(40), 'summary': 'Rows are 36px with 8px gaps.'},
        {'id': 'l2', 'title': '320px layout', 'status': 'done', 'started_at': _ago(30), 'summary': 'Sidebar collapses to icons under 320px.'},
        {'id': 'l3', 'title': 'Section headers', 'status': 'running', 'started_at': _ago(12), 'activity': 'Editing sidebar_tiles.dart', 'activity_kind': 'edit', 'activity_at': _ago(1)},
        {'id': 'l4', 'title': 'Screenshots', 'status': 'queued', 'started_at': _ago(1)},
        if (capFlags.contains('LANES'))
          {'id': 'l5', 'title': 'Icon export', 'status': 'failed', 'started_at': _ago(3)},
      ],
      'checkpoints': [
        {'id': 'c1', 'label': 'Before sidebar changes', 'created_at': _ago(42), 'event_index': 0, 'message_index': 0},
        {'id': 'c2', 'label': 'Row spacing done', 'created_at': _ago(28), 'event_index': 5, 'message_index': 1},
        {'id': 'c3', 'label': '320px layout done', 'created_at': _ago(14), 'event_index': 8, 'message_index': 2},
      ],
    };

bool capFinished = false;

class CapSocket extends StreamChannelMixin implements WebSocketChannel {
  static final all = <CapSocket>[];

  /// Sends the polish session again, as it now stands.
  static void resend() {
    for (final c in all) {
      final s = c.uri.queryParameters['session'] ?? '';
      if (!c.uri.path.contains('attach') || !s.contains('polish')) continue;
      c._c.add(jsonEncode({
        'wire': 'snapshot',
        'status': capFinished ? 'idle' : 'running',
        'workspace': '/home/saurav/snippet-app',
        'events': polishEvents(),
        ...polishExtras(),
      }));
    }
  }

  CapSocket(this.uri) {
    all.add(this);
    final s = uri.queryParameters['session'];
    // ignore: avoid_print
    print('WS ${uri.path} $s');
    if (uri.path.contains('attach') && s != null) {
      Timer(const Duration(milliseconds: 30), () {
        final lead = s.contains('lead');
        _c.add(jsonEncode({
          'wire': 'snapshot',
          'status': _ask.isNotEmpty && s.contains('polish')
              ? 'waiting_for_input'
              : lead || !s.contains('polish') || capFlags.contains('IDLE') ? 'idle' : 'running',
          if (_ask == 'question' && s.contains('polish'))
            'pending_question': {
              'questions': [
                {
                  'id': 'q1',
                  'text': 'Which width should the sidebar collapse at?',
                  'answer_kind': {
                    'kind': 'single_choice',
                    'choices': [
                      {'value': '320', 'label': '320px', 'description': 'What the tests check today'},
                      {'value': '360', 'label': '360px', 'description': 'Room for longer names'},
                    ],
                  },
                },
              ],
            },
          'workspace': '/home/saurav/snippet-app',
          'events': lead ? leadEvents() : polishEvents(),
          if (!lead) ...polishExtras(),
        }));
      });
    }
  }
  final Uri uri;
  final _c = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => _c.stream;
  @override
  late final WebSocketSink sink = _Sink(_c.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  _Sink(this._sink);
  final StreamSink _sink;
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => _sink.close();
  @override
  Future get done => _sink.done;
}

Map<String, dynamic> _dm(int i, String who, String text, String agent) => {
      'event_id': '$agent-e$i',
      'thread_id': 'direct:human:local:agent:$agent',
      'partition_key': agent,
      'sequence': i + 1,
      'event_type': 'direct_message',
      'actor_kind': who,
      'actor_id': who == 'human' ? 'local' : agent,
      'payload_version': 1,
      'payload': {'body': text},
      'idempotency_key': '$agent-e$i',
      'created_at': _ago(i < 8 ? 50 - i * 10 : 12 - i),
    };

const _threads = <String, List<(String, String)>>{
  'snippet': [
    ('human', 'Can you take the desktop sidebar polish next?'),
    ('agent', 'On it. I will start with the row spacing, then send you screenshots.'),
    ('human', 'Also check the 320px layout.'),
    ('agent', 'Done with the first pass. Both widths look right and the sidebar tests pass. I opened a session for the rest: section headers and screenshots.'),
  ],
  'reviewer': [
    ('human', 'Please review #359 when CI is green.'),
    ('agent', 'Checks passed on #359. Should I merge it into main?'),
  ],
  'docs': [
    ('human', 'Draft the alpha.19 release notes.'),
    ('agent', 'Drafting now. I have the fixes listed and I am writing the highlights.'),
  ],
  'tester': [
    ('agent', 'All 1955 tests passed on main this morning.'),
  ],
};

const _groupPosts = <(String, String, int)>[
  ('human', 'Where are we on alpha.19? I want to ship tonight.', 40),
  ('docs', 'Release notes are drafted. I am waiting on the final list of fixes.', 36),
  ('reviewer', 'CI is green on #359. It is ready to merge once the sidebar lands.', 31),
  ('snippet', 'Sidebar polish is two of four lanes done.', 26),
  ('snippet', 'Screenshots are coming in a few minutes, dark and light.', 25),
  ('snippet', 'The 320px layout passes too.', 25),
  // Artifacts sent as separate messages, then words a minute later.
  ('snippet', 'ART:art-shot:image:Transcript C, agent chat', 20),
  ('snippet', 'ART:art-doc:markdown:Release notes for alpha.19', 20),
  ('snippet', 'ART:art-page:html:Cadence setup directions', 20),
  ('snippet', 'Here are the three: the screenshot, the notes and the setup page.', 19),
  ('human', 'Great. Docs, add the sidebar polish to the highlights.', 12),
  ('docs', 'Added it to the top of the highlights.', 10),
  ('docs', 'I also linked the screenshots once they land.', 9),
];

Object? capRoutes(String path, Map<String, String> q) {
  if (capFlags.contains('PRS')) {
    switch (path) {
      case '/github/status':
        return pr.githubStatus();
      case '/github/prs':
        return {'prs': pr.prList(q['filter'] ?? 'open')};
      case '/github/pr':
        return pr.prDetail(int.tryParse(q['number'] ?? '') ?? 362);
      case '/github/pr/diff':
        return {'diff': pr.prDiff};
      case '/github/commit/diff':
        return {'diff': pr.prDiff};
    }
  }
  // Tasks in every state, each with an empty history.
  final taskMatch = RegExp(r'^/coordination/tasks/([^/]+)(/.*)?$').firstMatch(path);
  if (path == '/coordination/tasks') {
    final want = (q['status'] ?? '').split(',').where((x) => x.isNotEmpty).toSet();
    return [
      for (final t in capTasks)
        if (want.isEmpty || want.contains(t['status'])) t
    ];
  }
  if (taskMatch != null) {
    final id = taskMatch.group(1)!;
    final rest = taskMatch.group(2) ?? '';
    final t = capTasks.where((x) => x['id'] == id).firstOrNull;
    if (rest.isEmpty) return t;
    if (rest == '/agents' || rest == '/turns') return [];
    if (rest == '/log') return {'entries': []};
    if (rest == '/links') return {};
    return [];
  }
  if (path.startsWith('/coordination/threads/') && path.endsWith('/events')) {
    return {'events': []};
  }
  // Background jobs, the worktree's changes and its folders.
  if (path == '/bg') {
    return {
      'processes': [
        {'id': 'j1', 'command': 'flutter test --no-pub test/sidebar_test.dart', 'running': true, 'started_at': _now - 90},
        {'id': 'j2', 'command': 'dart format lib', 'running': false, 'exit_code': 0, 'started_at': _now - 900, 'ended_at': _now - 880},
        {'id': 'j3', 'command': 'flutter build linux', 'running': false, 'exit_code': 1, 'started_at': _now - 1800, 'ended_at': _now - 1700},
      ],
    };
  }
  if (path == '/git/status') {
    return {
      'ok': true,
      'branch': 'sidebar-polish',
      'upstream': 'origin/sidebar-polish',
      'ahead': 2,
      'behind': 0,
      'clean': false,
      'files': [
        {'path': 'lib/screens/sidebar.dart', 'x': 'M', 'y': ' ', 'staged': true},
        {'path': 'lib/screens/sidebar_header.dart', 'x': ' ', 'y': 'M', 'unstaged': true},
        {'path': 'test/sidebar_rows_test.dart', 'x': '?', 'y': '?', 'untracked': true},
        {'path': 'lib/screens/a_rather_long_folder_name/with_a_long_file_name_for_the_row.dart', 'x': ' ', 'y': 'M', 'unstaged': true},
      ],
    };
  }
  if (path == '/git/diff') {
    return {
      'diff': 'diff --git a/lib/screens/sidebar.dart b/lib/screens/sidebar.dart\n'
          '--- a/lib/screens/sidebar.dart\n+++ b/lib/screens/sidebar.dart\n'
          '@@ -10,4 +10,5 @@ class Sidebar {\n   final rows = <Row>[];\n'
          '-  static const height = 32.0;\n+  static const height = 36.0;\n'
          '+  static const gap = 8.0;\n   void build() {}\n',
    };
  }
  if (path == '/fs') {
    final at = q['path'] ?? '/home/saurav/snippet-app';
    final root = at == '/home/saurav/snippet-app';
    return {
      'path': at,
      'parent': root ? '/home/saurav' : '/home/saurav/snippet-app',
      'entries': [
        if (root) ...[
          {'name': 'lib', 'path': '$at/lib', 'is_dir': true},
          {'name': 'test', 'path': '$at/test', 'is_dir': true},
          {'name': 'README.md', 'path': '$at/README.md', 'size': 2048, 'modified': _now - 86400},
          {'name': 'pubspec.yaml', 'path': '$at/pubspec.yaml', 'size': 1400, 'modified': _now - 3600, 'git_status': 'M'},
        ] else ...[
          {'name': 'sidebar.dart', 'path': '$at/sidebar.dart', 'size': 18000, 'modified': _now - 600, 'git_status': 'M'},
          {'name': 'sidebar_header.dart', 'path': '$at/sidebar_header.dart', 'size': 4000, 'modified': _now - 900},
        ],
      ],
    };
  }
  if (path == '/fs/files') {
    return {'files': ['lib/screens/sidebar.dart', 'lib/screens/sidebar_header.dart', 'README.md', 'pubspec.yaml']};
  }
  if (path == '/fs/file') {
    final at = q['path'] ?? '';
    final md = at.endsWith('.md');
    final content = md
        ? capNotesMd
        : 'class Sidebar {\n  final rows = <Row>[];\n  static const height = 36.0;\n'
            '  static const gap = 8.0;\n\n  void build() {\n    for (final r in rows) {\n'
            '      r.layout(height: height, gap: gap);\n    }\n  }\n}\n';
    return {'path': at, 'content': content, 'size': content.length, 'hash': 'h1'};
  }
  // A canvas with three frames, by any id.
  if (path == '/canvas') {
    return {
      'canvas_id': q['canvas_id'] ?? 'a-plan',
      'rev': 5,
      'tokens_css': '',
      'frames': [
        for (final (i, t) in const ['Sidebar 320', 'Sidebar 480', 'Settings'].indexed)
          {'id': 'f$i', 'title': t, 'x': i * 400.0, 'y': 0, 'w': 360, 'h': 640, 'rev': 5},
      ],
    };
  }
  // A session's documents, each with one version to read.
  if (path == '/artifacts' && (q['session'] ?? '').startsWith('polish')) {
    return {
      'artifacts': [
        for (final (id, kind, title) in const [
          ('a-notes', 'markdown', 'Release notes for alpha.19'),
          ('a-page', 'html', 'Settings page mock'),
        ])
          {
            'id': id,
            'title': title,
            'kind': kind,
            'versions': [
              {'n': 1, 'created_at': _now - 600, 'entry': kind == 'html' ? 'index.html' : 'notes.md', 'url': '/artifact-files/$id/1'},
            ],
          },
      ],
    };
  }
  if (path == '/artifacts' && (q['session'] ?? '').isEmpty) {
    return {
      'artifacts': [
        {'id': 'polish/a-notes', 'kind': 'markdown', 'title': 'Release notes for alpha.19', 'session': 'polish', 'updated_at': _now - 600, 'rev': 3, 'author': 'docs'},
        {'id': 'a-plan', 'kind': 'canvas', 'title': 'Sidebar layout plan', 'session': 'polish', 'updated_at': _now - 3600, 'rev': 5, 'author': 'snippet'},
        {'id': 'polish/a-page', 'kind': 'html', 'title': 'Settings page mock', 'session': 'polish', 'updated_at': _now - 7200, 'rev': 1, 'author': 'snippet'},
      ],
    };
  }
  if (path == '/wakes/runs') {
    return {
      'runs': [
        {'id': 'r1', 'wake_id': 'w-standup', 'owner': 'snippet', 'started_at': _now - 6 * 3600, 'ended_at': _now - 6 * 3600 + 90, 'status': 'ok', 'summary': 'Two PRs waiting on review; CI is green.'},
        {'id': 'r2', 'wake_id': 'w-ci', 'owner': 'snippet', 'started_at': _now - 9 * 3600, 'ended_at': _now - 9 * 3600 + 30, 'status': 'failed', 'error': 'The CI token has expired.'},
      ],
    };
  }
  if (path == '/notifications') return {'notifications': []};
  if (path == '/health') return {'ok': true};
  switch (path) {
    case '/agents':
      return [
        if (capFlags.contains('RAIL')) agentJson('lead', 'Lead', 'Coordinator'),
        agentJson('snippet', 'Snippet', 'Implementer', profile: 'opus'),
        agentJson('reviewer', 'Rust PR Reviewer', 'Code reviewer'),
        agentJson('docs', 'Docs Writer', 'Writer'),
        agentJson('tester', 'Test Runner', 'QA'),
      ];
    case '/lead/open':
      return {'id': 'lead-1'};
    case '/sessions':
      return [
        {
          'id': 'polish-1',
          'profile': 'opus',
          'folder': '/home/saurav/snippet-app',
          'title': 'Desktop sidebar polish',
          'status': 'running',
          'running': true,
          'last_active': _now - 60,
          'running_since': _now - 1800,
          'agent_id': 'snippet',
          'branch': 'sidebar-polish',
          'changes': {'files': 3, 'added': 124, 'removed': 31},
        },
        {
          'id': 'pr-359',
          'folder': '/home/saurav/snippet',
          'title': 'Review #359: iOS runner and icons',
          'status': 'waiting_for_input',
          'last_active': _now - 600,
          'agent_id': 'reviewer',
        },
        {
          'id': 'notes-1',
          'folder': '/home/saurav/snippet',
          'title': 'Release notes for alpha.19',
          'status': 'running',
          'running': true,
          'last_active': _now - 120,
          'agent_id': 'docs',
        },
        {
          'id': 'ws-1',
          'profile': 'gpt',
          'folder': '/home/saurav/snippet',
          'title': 'Fix websocket reconnect on wake',
          'status': 'idle',
          'last_active': _now - 4000,
          'agent_id': 'snippet',
          'result_summary': 'Found the socket stays closed after sleep; the fix is ready to try.',
          'branch': 'snippet/ws-reconnect-fix',
          'changes': {'files': 4, 'added': 86, 'removed': 12},
          'pr': {'number': 358, 'title': 'Websocket reconnect after the Mac wakes', 'state': 'OPEN'},
        },
        {
          'id': 'flaky-1',
          'profile': 'grok-old',
          'folder': '/home/saurav/snippet',
          'title': 'Flaky lane timer test',
          'status': 'idle',
          'last_active': _now - 9000,
          'agent_id': 'tester',
          'result_summary': 'Ran it 50 times; it fails once in twelve on a slow machine.',
        },
        {
          'id': 'local-1',
          'profile': 'local',
          'folder': '/home/saurav/scratch',
          'title': 'Try the local model on the docs',
          'status': 'idle',
          'last_active': _now - 20000,
          'agent_id': 'docs',
          'result_summary': 'Summaries are close; it misses the code blocks.',
        },
      ];
    case '/coordination/direct/threads':
      return [
        for (final (i, a) in ['snippet', 'reviewer', 'docs', 'tester'].indexed)
          {
            'thread_id': 'direct:human:local:agent:$a',
            'title': a,
            'peer_kind': 'agent',
            'peer_id': a,
            'unread': a == 'reviewer' ? 1 : 0,
            'last_sequence': (_threads[a] ?? const []).length,
            'created_at': _ago(60 + i),
          },
      ];
    case '/coordination/direct/messages':
      final a = q['peer_id'] ?? 'snippet';
      return {
        'events': [
          for (final (i, (who, text)) in (_threads[a] ?? const []).indexed)
            _dm(i, who, text, a),
          if (capFlags.contains('CHOICES') && a == 'snippet') ...[
            {
              ..._dm(8, 'agent',
                  'All four PRs are green. This would merge only. No deploy, restart, or release.',
                  a),
              'payload': {
                'body':
                    'All four PRs are green. This would merge only. No deploy, restart, or release.',
                'choices': ['Yes, merge all four', 'Do not merge'],
              },
            },
            {
              ..._dm(9, 'human', 'Yes, merge all four', a),
              'payload': {
                'body': 'Yes, merge all four',
                'in_reply_to': '$a-e8',
              },
            },
            {
              ..._dm(10, 'agent', 'Which lane should take the Android build?', a),
              'payload': {
                'body': 'Which lane should take the Android build?',
                'choices': ['Disk lane', 'Rust lane', 'Leave it'],
              },
            },
          ],
        ],
      };
    case '/groups':
      return [
        {
          'id': 'g-launch',
          'title': 'Alpha.19 launch',
          'members': [
            {'kind': 'human', 'id': 'local'},
            {'kind': 'agent', 'id': 'snippet'},
            {'kind': 'agent', 'id': 'docs'},
            {'kind': 'agent', 'id': 'reviewer'},
          ],
          'last_event_at': _ago(3),
          'created_at': _ago(90),
          'status': 'active',
          'last_message': {
            'from_kind': 'agent',
            'from_id': 'reviewer',
            'body': 'CI is green on #359.'
          },
        },
      ];
    case '/groups/g-launch/events':
      if ((int.tryParse(q['after'] ?? '0') ?? 0) > 0) return [];
      return [
        for (final (i, (who, text, mins)) in _groupPosts.indexed)
          {
            'event_id': 'g-e$i',
            'thread_id': 'group:g-launch',
            'partition_key': 'g-launch',
            'sequence': i + 1,
            'event_type': 'group_message',
            'actor_kind': who == 'human' ? 'human' : 'agent',
            'actor_id': who == 'human' ? 'local' : who,
            'payload_version': 1,
            'payload': text.startsWith('ART:')
                ? {
                    'body': '',
                    'artifact': {
                      'id': text.split(':')[1],
                      'session': 'polish-1',
                      'kind': text.split(':')[2],
                      'title': text.split(':').skip(3).join(':'),
                      'version': 1,
                    }
                  }
                : {'body': text},
            'idempotency_key': 'g-e$i',
            'created_at': _ago(mins),
          },
      ];
    case '/wakes':
      return {
        'wakes': [
          {
            'id': 'w-standup',
            'name': 'Standup',
            'kind': 'every',
            'owner': q['owner'] ?? 'snippet',
            'title': 'Morning standup',
            'brief': 'Check open PRs and CI, then report what changed.',
            'schedule': '0 9 * * 1-5',
            'schedule_text': 'Weekdays at 09:00',
            'enabled': true,
            'set_by': 'human',
            'report': {'to': 'lead', 'only_on_change': true},
            'max_runs_per_day': 4,
            'runs_last_day': 1,
            'next_run_at': _now + 18 * 3600,
            'last_run_at': _now - 6 * 3600,
            'last_status': 'ok',
          },
          {
            'id': 'w-ci',
            'name': 'CI watch',
            'kind': 'every',
            'owner': q['owner'] ?? 'snippet',
            'title': 'Watch CI on main',
            'brief': 'Look at the latest main run and flag failures.',
            'schedule': '*/30 * * * *',
            'schedule_text': 'Every 30 minutes',
            'enabled': false,
            'set_by': 'human',
            'report': {'to': 'lead', 'only_on_change': true},
            'next_run_at': 0,
          },
        ],
        'limits': {},
      };
    case '/vault':
      return {
        'names': ['GITHUB_TOKEN', 'EXA_API_KEY', 'SENTRY_DSN', 'APPLE_TEAM_ID']
      };
    case '/accounts':
      return {
        'claude-code': [
          {
            'id': 'cc-1',
            'label': 'Work',
            'active': true,
            'usage': {
              'primary': {
                'used_percent': 38,
                'window_minutes': 300,
                'resets_at': _now + 7200
              },
              'secondary': {
                'used_percent': 61,
                'window_minutes': 10080,
                'resets_at': _now + 3 * 86400
              },
            },
          },
          {'id': 'cc-2', 'label': 'Personal', 'active': false},
        ],
        'chatgpt': [
          {
            'id': 'gpt-1',
            'label': 'Saurav',
            'active': true,
            'usage': {
              'primary': {
                'used_percent': 12,
                'window_minutes': 300,
                'resets_at': _now + 9000
              },
            },
          },
        ],
      };
    case '/usage':
      return {
        'providers': [
          {
            'provider': 'anthropic',
            'profile': 'opus',
            'model': 'claude-opus',
            'calls': 412,
            'sessions': 18,
            'total_tokens': 18400000,
            'prompt_tokens': 15200000,
            'completion_tokens': 1900000,
            'cache_read_tokens': 11800000,
            'models': [
              {
                'model': 'claude-opus',
                'calls': 412,
                'total_tokens': 18400000,
                'prompt_tokens': 15200000,
                'completion_tokens': 1900000,
                'cache_read_tokens': 11800000
              },
            ],
          },
          {
            'provider': 'anthropic',
            'profile': 'sonnet',
            'model': 'claude-sonnet',
            'calls': 236,
            'sessions': 9,
            'total_tokens': 6100000,
            'prompt_tokens': 5300000,
            'completion_tokens': 640000,
            'cache_read_tokens': 3900000,
            'models': [],
          },
        ],
      };
    case '/config':
      return {
        'active': 'opus',
        'routing': {
          'lead': ['opus', 'sonnet'],
          'inbox': ['sonnet'],
        },
        'profiles': [
          {'name': 'opus', 'provider': 'anthropic', 'model': 'claude-opus'},
          {'name': 'sonnet', 'provider': 'anthropic', 'model': 'claude-sonnet'},
          {'name': 'gpt', 'provider': 'openai', 'model': 'gpt-5'},
          {'name': 'local', 'provider': 'ollama', 'model': 'qwen3'},
        ],
      };
  }
  if (path.startsWith('/agents/') && path.endsWith('/reach')) {
    return {
      'policy': {
        'question': ['push', 'chat'],
        'blocker': ['push', 'voice', 'chat'],
        'result': ['chat'],
        'status': ['task_room'],
      },
      'channels': {
        'push': {'enabled': true, 'quiet_hours': true},
        'chat': {'enabled': true},
        'voice': {'enabled': false},
        'task_room': {'enabled': true},
      },
    };
  }
  if (path.startsWith('/agents/') &&
      (path.endsWith('/inbox') || path.endsWith('/board'))) {
    return {'entries': [], 'awaiting': []};
  }
  if (path.endsWith('/inbox') ||
      path.endsWith('/board') ||
      path.startsWith('/memory')) {
    return [];
  }
  return null;
}

class CapDaemon {
  CapDaemon._(this.server);
  final HttpServer server;
  final requests = <String>{};
  static Future<CapDaemon> start() async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final d = CapDaemon._(server);
    server.listen((req) async {
      req.response.persistentConnection = false;
      d.requests.add('${req.method} ${req.uri.path}');
      if (req.uri.path == '/fs/download') {
        const dir = String.fromEnvironment('STACK_DIR');
        final name = (req.uri.queryParameters['path'] ?? '').split('/').last;
        final f = File('$dir/$name');
        if (dir.isNotEmpty && f.existsSync()) {
          req.response.headers.contentType = ContentType('image', 'png');
          req.response.add(f.readAsBytesSync());
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
        return;
      }
      if (req.uri.path.startsWith('/artifact-files/')) {
        final html = req.uri.path.contains('a-page');
        req.response.headers.contentType =
            html ? ContentType.html : ContentType.text;
        req.response.write(html ? capPageHtml : capNotesMd);
        await req.response.close();
        return;
      }
      final body = capRoutes(req.uri.path, req.uri.queryParameters);
      req.response.headers.contentType = ContentType.json;
      if (body == null) {
        req.response.statusCode = 404;
        req.response.write('{}');
      } else {
        req.response.write(jsonEncode(body));
      }
      await req.response.close();
    });
    return d;
  }

  String get url => 'http://127.0.0.1:${server.port}';
}


/// Which parts of the sample data are on, such as BUSY, LANES or PRS.
final capFlags = <String>{};

/// The question a session asks, or empty.
String capAsk = '';

/// Sample tasks, one in each state.
final capTasks = <Map<String, dynamic>>[
  for (final (i, (status, title)) in const [
    ('in_review', 'Fix message-items crash, daemon-ownership and pasted-block blockers'),
    ('in_progress', 'Tighten the desktop sidebar rows'),
    ('blocked', 'Ship the iOS runner once signing is sorted'),
    ('todo', 'Write the alpha.19 release notes'),
    ('done', 'Move the settings pages into the shell'),
    ('failed', 'Export the icons as PNGs'),
    ('cancelled', 'Try the local model on the docs'),
  ].indexed)
    {
      'id': 't$i',
      'thread_id': 'task-thread-$i',
      'title': title,
      'description': 'Continue the branch in the existing worktree, keep the '
          'work that is there, and record what was checked before any commit.',
      'status': status,
      'priority': 2,
      'created_at': DateTime.fromMillisecondsSinceEpoch((_now - 3600 * (i + 1)) * 1000).toUtc().toIso8601String(),
      'updated_at': DateTime.fromMillisecondsSinceEpoch((_now - 600 * (i + 1)) * 1000).toUtc().toIso8601String(),
      if (status == 'blocked') 'status_reason': 'Waiting for the signing certificate.',
    },
];

/// The sample documents' words.
const capNotesMd = """# Release notes for alpha.19

## Highlights

- The sidebar rows are 36px with 8px gaps, and collapse to icons under 320px.
- Section headers fold, and remember it.

## Fixes

1. A pasted block no longer loses its last line.
2. Reconnecting after sleep keeps the open chat.

| Lane | Tests | Time |
| --- | --- | --- |
| Desktop | 1,955 | 9m |
| Phone | 1,204 | 7m |

```dart
final gap = kGapMedium; // 12
```
""";

const capPageHtml = '<!doctype html><html><body><h1>Settings</h1>'
    '<p>Machines, models and agents.</p></body></html>';

/// A turn's changes, as its card in the transcript carries them.
final capTurnChanges = _ev('turn_changes', {
  'status': 'done',
  'add': 58,
  'del': 14,
  'total_files': 3,
  'files': [
    {'path': 'lib/screens/sidebar.dart', 'add': 40, 'del': 12},
    {'path': 'test/sidebar_test.dart', 'add': 18, 'del': 2},
    {'path': 'lib/screens/a_rather_long_folder_name/with_a_long_file_name_for_the_row.dart', 'add': 0, 'del': 0},
  ],
});
