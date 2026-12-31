import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/canvas/artifact_cards.dart';
import 'package:snippet/desk/artifacts/artifact_model.dart';
import 'package:snippet/quiet_icons.dart';
import 'package:snippet/screens/artifact_viewer.dart' show artifactIcon;

ArtifactCard _c(String kind,
        {String sub = '', String title = 't', String? author, DateTime? at}) =>
    ArtifactCard(
        id: 's/$title',
        kind: kind,
        subkind: sub,
        title: title,
        author: author,
        updatedAt: at);

void main() {
  const names = {'sashy': 'Sashy', 'lead': 'Lead'};

  test('a file is named by its extension, its own or its path\'s', () {
    expect(artifactType(_c('file', title: 'demo.mp4')).label, 'Video');
    expect(artifactType(_c('file', author: '/tmp/out/app.apk')).label, 'App');
    expect(artifactType(_c('file', title: 'build.log')).label, 'File');
    expect(artifactType(_c('document', sub: 'csv')).label, 'Table');
  });

  test('a type has one icon on the Artifacts page and everywhere else', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    String drawn(String icon) => quietIconFor(icon) ?? icon;
    for (final (card, kind) in [
      (_c('canvas'), 'canvas'),
      (_c('image'), 'image'),
      (_c('pdf'), 'pdf'),
      (_c('document'), 'markdown'),
      (_c('document', sub: 'html'), 'html'),
      (_c('document', sub: 'csv'), 'csv'),
      (_c('document', sub: 'code'), 'code'),
      (_c('file'), 'file'),
    ]) {
      expect(drawn(artifactType(card).icon), drawn(artifactIcon(kind)),
          reason: kind);
    }
  });

  test('the source leaves out a maker that is not a known agent', () {
    expect(artifactSource(_c('document', author: 'sashy'), names),
        'Document from Sashy');
    expect(
        artifactSource(_c('image', author: 'LEAD'), names), 'Image from Lead');
    expect(
        artifactSource(_c('canvas', author: 'user'), names), 'Canvas from you');
    expect(artifactSource(_c('file', author: '/tmp/a.zip'), names), 'Archive');
    expect(artifactSource(_c('pdf'), names), 'PDF');
  });

  test('sections run newest first and keep every card once', () {
    final now = DateTime(2026, 12, 22, 15);
    final s = artifactSections([
      _c('pdf', title: 'old', at: DateTime(2026, 12, 21, 9)),
      _c('pdf', title: 'a', at: DateTime(2026, 12, 22, 9)),
      _c('pdf', title: 'b', at: DateTime(2026, 12, 22, 10)),
      _c('pdf', title: 'b', at: DateTime(2026, 12, 22, 10)),
    ], now);
    expect([for (final x in s) x.$2.map((c) => c.title).join(',')],
        ['b,a', 'old']);
  });

  test('columns drop at 1240 and 924', () {
    expect([1240.0, 1239.0, 924.0, 923.0].map(artifactColumns), [4, 3, 3, 2]);
  });

  test('first lines skip front matter, code, rules and tables', () {
    final lines = artifactFirstLines('''
---
title: x
---
# Build **spec**

First line
joined on.

```
code
```
---
| a | b |
- one
- two
''');
    expect(lines.first, (text: 'Build spec', heading: true));
    expect(lines[1].text, 'First line joined on.');
    expect(lines, hasLength(4));
    expect(lines.map((l) => l.text).join(), isNot(contains('code')));
    expect(artifactFirstLines('a\n\nb\n\nc', max: 2), hasLength(2));
  });
}
