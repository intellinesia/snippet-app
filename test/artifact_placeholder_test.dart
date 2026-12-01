import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/screens/artifact_placeholder.dart';
import 'package:snippet/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('artifact placeholder fits a short constrained tile',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Center(
        child: SizedBox(
          width: 64,
          height: 52.2,
          child: ArtifactPlaceholder(
            kind: 'file',
            name: 'app-release.apk',
            width: 64,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
