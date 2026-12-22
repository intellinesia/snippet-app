import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_shell_harness.dart';

const _columns = {
  'desk-rail-faces': 'faces',
  'desk-rail-column': 'tools',
  'desk-list-column': 'list',
  'shell-panes': 'page',
};

/// The nearest column around the focused control.
String? _column() {
  String? found;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    if (e.widget.key case ValueKey<String>(:final value)) {
      found = _columns[value];
    }
    return found == null;
  });
  return found;
}

void main() {
  for (final settings in [false, true]) {
    testWidgets(
        'Tab goes through the strip, its tools, the list, then the page'
        '${settings ? ' in Settings' : ''}', (tester) async {
      final daemon = (await tester.runAsync(() => FakeDaemon.start()))!;
      addTearDown(() => daemon.server.close(force: true));
      await mountShell(tester, daemon);
      if (settings) {
        await tester.tap(find.byKey(const ValueKey('desk-tool-settings')));
        await settle(tester);
      }

      final round = <FocusNode>{};
      final seen = <String>[];
      while (true) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (!round.add(FocusManager.instance.primaryFocus!)) break;
        final column = _column();
        if (column != null && seen.lastOrNull != column) seen.add(column);
      }
      // A round can start partway through a column.
      if (seen.first == seen.last) seen.removeLast();
      final from = seen.indexOf('faces');
      seen.addAll(seen.sublist(0, from));
      seen.removeRange(0, from);
      expect(seen, ['faces', 'tools', 'list', 'page']);
      await settle(tester);
      await closeShell(tester);
    });
  }
}
