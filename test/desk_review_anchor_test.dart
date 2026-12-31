import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/pull_request_detail.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets('review opens immediately below its header action', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topRight,
                child: Padding(
                    padding: const EdgeInsets.all(40),
                    child: Builder(
                        builder: (anchor) => TextButton(
                            onPressed: () => submitPrReviewFlow(anchor,
                                anchor: anchor,
                                client: DaemonClient(
                                    'https://daemon.invalid', 'test'),
                                session: 's',
                                number: 1,
                                pending: [],
                                isAuthor: false),
                            child: const Text('Review'))))))));
    final button = t.getRect(find.byType(TextButton));
    await t.tap(find.text('Review'));
    await t.pumpAndSettle();
    final title = t.getRect(find.text('Finish your review'));
    expect(title.top, inInclusiveRange(button.bottom + 6, button.bottom + 32));
    expect(title.right, inInclusiveRange(button.right - 28, button.right));
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });
}
