import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/envelope.dart';
import 'package:snippet/models.dart';

void main() {
  group('harness envelope stripping', () {
    const deskEvents = '<desk_events count="1"><event id="ev-1" kind="group" '
        'reply_thread="group:g1">[Harness] human [msg:m1]: check visibility</event>'
        '<note>Handle this internally.</note></desk_events>';

    test('removes a transport envelope inside real prose', () {
      expect(stripHarnessEnvelopes('Cisco open-sourced it. $deskEvents'),
          'Cisco open-sourced it.');
      expect(stripHarnessEnvelopes('before $deskEvents after'), 'before after');
    });

    test('detects transport-only messages without touching ordinary markup',
        () {
      expect(isHarnessEnvelopeOnly(deskEvents), isTrue);
      expect(isHarnessEnvelopeOnly('<b>hi</b> there'), isFalse);
      expect(stripHarnessEnvelopes('<b>hi</b> there'), '<b>hi</b> there');
      expect(
          stripHarnessEnvelopes('I compared <desk_events count="1"> examples'),
          'I compared <desk_events count="1"> examples');
    });

    test('coordination events expose only the visible prose', () {
      final mixed = CoordinationEvent.fromJson({
        'event_id': 'e1',
        'payload': {'body': 'Real update. $deskEvents'},
      });
      final only = CoordinationEvent.fromJson({
        'event_id': 'e2',
        'payload': {'body': deskEvents},
      });

      expect(mixed.body, 'Real update.');
      expect(only.body, '');
    });
  });
}
