import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/composer/chat_composer.dart';

import 'support/edge_audit.dart';
import 'task_checklist_test.dart' show ChecklistDaemon, checklist, showDetail;

class _Review extends ChecklistDaemon {
  _Review(String s) {
    status = s;
  }
}

// A task's page, in each state, measured against its own edges: the title's
// left and the line under the header's right. Nothing starts left of the
// title or ends past that line; an icon sits on its words' centre line.
void main() {
  for (final status in ['in_review', 'in_progress', 'done', 'blocked', 'failed', 'cancelled']) {
    for (final (phone, width, scale) in const [
      (false, 760.0, 1.0),
      (false, 1100.0, 1.0),
      (false, 1500.0, 1.0),
      (true, 360.0, 1.0),
      (true, 430.0, 1.0),
      (true, 390.0, 1.6),
    ]) {
      testWidgets(
          'a task $status sits on its edges, ${phone ? 'phone' : 'desktop'} '
          '${width.round()}${scale == 1 ? '' : ' text x$scale'}', (t) async {
        final d = _Review(status);
        if (status == 'in_progress') d.checklist = checklist();
        await showDetail(t, d, phone: phone, width: width, scale: scale);
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        final title = t.getRect(find.text('Prepare the release').first);
        final page = find.byKey(const ValueKey('checklist-capture'));
        // The page's right: the furthest right of anything in its header
        // row, which ends on the page's right line.
        final issues = edgeAudit(t,
            within: page,
            left: title.left,
            right: t.getRect(page).right - (phone ? 16 : 24),
            exempt: [
              EdgeExemption('the bar above the page has its own edges',
                  (e) => t.getRect(find.byElementPredicate((x) => x == e)).top <
                      title.top - 8),
              EdgeExemption(
                  'the message box has its own edges, as in every chat',
                  (e) => find
                      .ancestor(
                          of: find.byElementPredicate((x) => x == e),
                          matching: find.byType(ChatComposer))
                      .evaluate()
                      .isNotEmpty),
            ]);
        expect(issues, isEmpty, reason: issues.join('\n'));
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
