import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/session_list_row.dart';
import 'package:snippet/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shell needs-you count adds agent flags without double-counting', () {
    CoordinationAgent agent(String id, int needsYou) =>
        CoordinationAgent.fromJson({
          'id': id,
          'display_name': id,
          'needs_you': needsYou,
        });
    SessionInfo waiting(String id, String agentId) => SessionInfo.fromJson({
          'id': id,
          'title': id,
          'agent_id': agentId,
          'status': 'waiting_for_input',
        });

    final count = shellNeedsYouCount(
      [waiting('s1', 'a'), waiting('s2', 'c')],
      [agent('a', 1), agent('b', 2), agent('c', 0)],
    );

    expect(count, 3);
  });

  test('a session an agent runs counts only for an approval', () {
    SessionInfo run(String id, {String? ask}) => SessionInfo.fromJson({
          'id': id,
          'title': id,
          'agent_id': 'a',
          'managed_by': 'agent',
          'status': 'waiting_for_input',
          if (ask != null) 'attention': {'type': ask},
        });
    expect(shellNeedsYouCount([run('s1')], const []), 0);
    expect(shellNeedsYouCount([run('s1', ask: 'question')], const []), 0);
    expect(shellNeedsYouCount([run('s1', ask: 'approval')], const []), 1);
  });

  test('typography baseline resolves Snippet Text UI and Snippet Code', () {
    ThemeManager.instance.resetForTest();
    expect(ThemeManager.defaultFont, 'SnippetText');
    expect(ThemeManager.defaultMonoFont, 'SnippetCode');
    expect(sans(11).fontFamily, 'SnippetText');
    expect(mono(11).fontFamily, 'SnippetCode');
    expect(codeMono(11).fontFamily, 'SnippetCode');
  });
}
