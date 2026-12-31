import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/session_quick_send.dart' show refusalWords;
import 'package:snippet/api.dart';
import 'package:snippet/chat/attachment_model.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/open_threads/open_thread.dart';

import 'support/uploads.dart';

Map<String, Object?> _note(String id, [String md = 'Words']) =>
    {'id': id, 'md': md};

Matcher _refuses(String reason) => throwsA(isA<FormatException>()
    .having((e) => e.message, 'reason', startsWith(reason)));

ComposerAttachmentController _tray([List<String>? toasts]) {
  final tray = ComposerAttachmentController(
      client: DaemonClient('https://daemon.invalid', 'test'),
      onToast: (message, {danger = false}) => toasts?.add(message));
  addTearDown(tray.dispose);
  return tray;
}

void main() {
  group('an item that is sent', () {
    test('has an id, one source and starts hidden', () {
      final [item] = parseMessageItems([
        {'id': 'cost', 'ref': 'upload:a1', 'title': 'Costs.csv'}
      ]);
      expect(item.attach, isFalse);
      expect(item.toJson(),
          {'id': 'cost', 'ref': 'upload:a1', 'title': 'Costs.csv'});
    });

    for (final (why, raw, reason) in [
      ('an upper-case id', {'id': 'Cost', 'md': 'x'}, 'invalid_id'),
      ('a long id', {'id': 'a' * 33, 'md': 'x'}, 'invalid_id'),
      ('no source', {'id': 'a'}, 'invalid_source'),
      (
        'two sources',
        {'id': 'a', 'md': 'x', 'ref': 'upload:b'},
        'invalid_source'
      ),
      (
        'an unknown field',
        {'id': 'a', 'md': 'x', 'path': '/tmp/x'},
        'invalid_item'
      ),
      ('a file path', {'id': 'a', 'ref': '/tmp/uploads/x.png'}, 'invalid_ref'),
      (
        'a path behind upload',
        {'id': 'a', 'ref': 'upload:/tmp/x.png'},
        'invalid_ref'
      ),
      (
        'a canvas without a screen',
        {'id': 'a', 'ref': 'canvas:c1@3'},
        'invalid_ref'
      ),
      (
        'attach as text',
        {'id': 'a', 'md': 'x', 'attach': 'true'},
        'invalid_attach'
      ),
      (
        'a note over 32 KiB',
        {'id': 'a', 'md': 'é' * (16 * 1024 + 1)},
        'invalid_md'
      ),
      (
        'extra over 1 KiB',
        {
          'id': 'a',
          'md': 'x',
          'extra': {'k': 'v' * 1024}
        },
        'extra_too_large'
      ),
      (
        'extra that is not text',
        {
          'id': 'a',
          'md': 'x',
          'extra': {'k': 1}
        },
        'invalid_extra'
      ),
    ]) {
      test('refuses $why',
          () => expect(() => parseMessageItems([raw]), _refuses(reason)));
    }

    test('refuses a ninth item, a repeated id and notes in a circle', () {
      expect(
          () => parseMessageItems([for (var i = 0; i < 9; i++) _note('n$i')]),
          _refuses('invalid_meta'));
      expect(() => parseMessageItems([_note('a'), _note('a')]),
          _refuses('duplicate_id'));
      expect(
          () => parseMessageItems(
              [_note('a', '[b](meta:b)'), _note('b', '[a](meta:a)')]),
          _refuses('item_cycle'));
    });

    test('a canvas screen at one version is accepted', () {
      expect(
          parseMessageItems([
            {'id': 'a', 'ref': 'canvas:c1/home@3'}
          ]).single.ref,
          'canvas:c1/home@3');
    });

    test('needs words or an attached item', () {
      const hidden = MessageItem(id: 'a', md: 'x');
      const shown = MessageItem(id: 'a', md: 'x', attach: true);
      expect(() => validateMessageItems('', [hidden]),
          _refuses('nothing_visible'));
      validateMessageItems('', [shown]);
      validateMessageItems('Hello', [hidden]);
      expect(() => validateMessageItems('[x](meta:gone)', [hidden]),
          _refuses('missing_item'));
    });
  });

  test('a received list the app cannot read opens nothing', () {
    expect(storedMessageItems('nonsense'), isEmpty);
    expect(storedMessageItems([_note('a'), _note('a')]), isEmpty);
    // The service may add fields and leave out a note's text.
    expect(
        storedMessageItems([
          {'id': 'a', 'title': 'Why', 'added_later': 1}
        ]).single.title,
        'Why');
  });

  test('the stored shape keeps its items, a send leaves out what it refuses',
      () {
    final [note, file] = storedMessageItems([
      for (final (id, kind) in [('how', 'note'), ('rows', 'file')])
        {
          'id': id,
          'kind': kind,
          'ref': 'sha256:0a1b.csv',
          'title': id,
          'size': 12,
          'attach': false,
          'voice_note': false,
          'extra': <String, String>{},
        }
    ]);
    expect((note.isNote, note.isFile), (true, false));
    expect((file.isNote, file.isFile), (false, true));
    expect(
        MessageAttachment.of(
            const MessageItem(id: 'take', ref: 'upload:a', kind: 'file', size: 3),
            voiceNote: true).toSend(),
        {'id': 'take', 'ref': 'upload:a', 'voice_note': true});
  });

  group('links in the words', () {
    test('count only where Markdown draws them', () {
      const body = 'See [the plan](meta:plan) and `[code](meta:plan)`.\n\n'
          '```\n[fenced](meta:plan)\n```\n\nAgain: **[plan](meta:plan)**';
      expect(messageItemLinks(body).map((l) => l.label), ['the plan', 'plan']);
      expect(
          visibleMessageWords(body),
          'See the plan and `[code](meta:plan)`.\n\n'
          '```\n[fenced](meta:plan)\n```\n\nAgain: **plan**');
    });

    test('a preview cut inside a link shows no syntax', () {
      expect(visibleMessageWords('Read [the plan](meta:pl'), 'Read the plan');
    });

    test('unlinking one item leaves the others', () {
      expect(unlinkMessageItem('[a](meta:x) [b](meta:y) [c](meta:x)', 'x'),
          'a [b](meta:y) c');
    });
  });

  group('the message box', () {
    MessageItemInput box(String text) => MessageItemInput(text: text);

    test('turns selected words into a link once', () {
      final input = box('Read the plan today')
        ..selection = const TextSelection(baseOffset: 5, extentOffset: 13);
      expect(linkSelectedWords(input, 'plan'), isTrue);
      expect(input.text, 'Read [the plan](meta:plan) today');
      input.selection = const TextSelection(baseOffset: 6, extentOffset: 14);
      expect(linkSelectedWords(input, 'other'), isFalse);
    });

    test('does not link words in code', () {
      final input = box('Run `make it` now')
        ..selection = const TextSelection(baseOffset: 5, extentOffset: 9);
      expect(linkSelectedWords(input, 'a'), isFalse);
      expect(input.text, 'Run `make it` now');
    });

    test('Backspace at the end of a link leaves plain words', () {
      final input = box('Read [plan](meta:a)');
      input.value = const TextEditingValue(
          text: 'Read [plan](meta:a',
          selection: TextSelection.collapsed(offset: 18));
      expect(input.text, 'Read plan');
      expect(input.selection.extentOffset, 9);
    });

    test('changing the words keeps the link', () {
      final input = box('Read [plan](meta:a)');
      input.value = const TextEditingValue(
          text: 'Read [plans](meta:a)',
          selection: TextSelection.collapsed(offset: 11));
      expect(input.text, 'Read [plans](meta:a)');
    });
  });

  group('a draft', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('keeps notes, files, versions and how each shows', () async {
      final tray = _tray()
        ..addItem(const MessageItem(id: 'why', title: 'Why', md: 'Because'))
        ..addItem(const MessageItem(id: 'home', ref: 'canvas:c1/home@3'));
      tray.items.first.attach = false;
      await tray.ingest([
        (name: 'a.pdf', localPath: null, readBytes: () async => Uint8List(1))
      ], upload: (_, name) async => uploadedAt('/tmp/$name'));
      final before = [for (final a in tray.outgoing()) a.toSend()];

      final again = _tray()
        ..restore([
          for (final d in tray.readyDrafts())
            DraftAttachment.fromJson(
                jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>)
        ]);

      expect([for (final a in again.outgoing()) a.toSend()], before);
      expect(before.map((m) => m['attach']), [null, true, true]);
      expect(before[1]['ref'], 'canvas:c1/home@3');
    });

    test('a file saved without a service name has to be sent again', () {
      final tray = _tray()
        ..restore(const [
          DraftAttachment(name: 'old.pdf', remotePath: '/tmp/old.pdf')
        ]);
      expect(tray.outgoing(), isEmpty);
      expect(tray.checkSendable(focusFailure: false), isFalse);
    });

    test('the same send keeps its key after a restart, an edited one does not',
        () async {
      final drafts = Drafts.instance;
      drafts.keepAttempt('chat', 'signature', 'key-1');
      await pumpEventQueue();
      expect(
          (await SharedPreferences.getInstance())
              .getString('draft-attempt:chat'),
          isNotNull);
      final keys = RequestKeys()
        ..resume('composer', 'signature', drafts.attempt('chat', 'signature')!);
      expect(keys.take('composer', 'signature'), 'key-1');
      expect(keys.take('composer', 'edited'), isNot('key-1'));
      expect(drafts.attempt('chat', 'edited'), isNull);
      drafts.settleAttempt('chat');
      expect(drafts.attempt('chat', 'signature'), isNull);
    });
  });

  test('an unsendable message says what to do', () {
    final toasts = <String>[];
    final tray = _tray(toasts)..addItem(const MessageItem(id: 'a', md: 'x'));
    expect(tray.checkMessage(''), isTrue, reason: 'a new note shows');
    tray.items.single.attach = false;
    expect(tray.checkMessage(''), isFalse);
    expect(tray.checkMessage('Hi [there](meta:gone)'), isFalse);
    expect(tray.checkMessage('Hi [there](meta:a)'), isTrue);
    expect(toasts, [
      'Add words or attach an item to send.',
      'A link in your words opens an item that is not here. '
          'Remove the link or add the item.',
    ]);
  });

  test('a refusal reaches the writer without codes or ids', () {
    expect(
        DaemonClient.errorDetail(
            '{"error":"source_unavailable","message":"upload `ab12` is gone"}'),
        'An attached file is no longer available. Remove it and add it again.');
    expect(DaemonClient.errorDetail('{"error":"room is closed"}'),
        'room is closed');
    expect(refusalWords('the words link to missing item `item1`', 'missing_item'),
        isNot(contains('item1')));
    expect(refusalWords('it is archived'), 'It is archived.');
  });
}
