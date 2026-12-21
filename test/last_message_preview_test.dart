import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_card.dart';

String line(Map<String, dynamic> m) =>
    lastMessagePreviewText(AgentLastMessage.tryParse(m));

void main() {
  test('a voice note previews as just that, even with its marker cut off', () {
    expect(
        line({
          'from': 'user',
          'text': '[Audio transcript for /home/snippet/.snippet/uploads/voi',
        }),
        'You: Voice note');
    expect(
        line({
          'from': 'agent',
          'text': '[Audio transcript for /tmp/v.m4a]\nhello there',
        }),
        'Voice note');
  });

  test('reactions preview as who reacted with what', () {
    expect(line({'from': 'user', 'reaction': 'thumbs_up'}), 'You reacted 👍');
    expect(line({'from': 'agent', 'kind': 'reaction', 'text': '❤️'}),
        'Reacted ❤️');
    expect(
        line({'from': 'agent', 'reaction': 'check', 'reacted_to': 'okkk'}),
        'Reacted ✅ to “okkk”');
  });

  test('plain messages keep their direction', () {
    expect(line({'from': 'user', 'text': 'okkk'}), 'You: okkk');
    expect(line({'from': 'agent', 'text': 'Done.'}), 'Done.');
  });

  test('the preview survives withLastMessage', () {
    final a = CoordinationAgent.fromJson({
      'id': 'duke',
      'display_name': 'Duke',
      'status': 'active',
    }).withLastMessage(const AgentLastMessage(
        text: '', fromUser: true, reaction: 'thumbs_up', reactedTo: 'ship it'));
    expect(agentMessagePreview(a), 'You reacted 👍 to “ship it”');
  });
}
