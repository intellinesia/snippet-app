import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/web_search_screen.dart';

class _Fake extends DaemonClient {
  _Fake() : super('http://web-search-test', 't');
  final saved = <String>[];

  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({
        'web_search': {'key_set': true}
      });

  @override
  Future<bool> setWebSearchKey(String apiKey) async {
    saved.add(apiKey);
    return apiKey.isNotEmpty;
  }
}

void main() {
  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('removing the web search key asks first, $platform',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      final client = _Fake();
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: WebSearchScreen(client: client))));
      await t.pumpAndSettle();
      final remove = find.text(_removeLabel(platform));

      await t.tap(remove);
      await t.pumpAndSettle();
      expect(find.text('Cancel'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(client.saved, isEmpty);

      await t.tap(remove);
      await t.pumpAndSettle();
      await t.tap(find.text('Remove').last);
      await t.pump(const Duration(milliseconds: 400));
      expect(client.saved, ['']);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

String _removeLabel(TargetPlatform p) =>
    p == TargetPlatform.android ? 'Remove key' : 'Remove';
