import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/settings/about_snippet.dart';
import 'package:snippet/desktop_layout.dart';

class _Machine extends DaemonClient {
  _Machine() : super('http://127.0.0.1:1', 'private-token');

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;
}

void main() {
  testWidgets('shows what is installed and copies only version and build',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    PackageInfo.setMockInitialValues(
        appName: 'snippet',
        packageName: 'snippet',
        version: '1.2.3',
        buildNumber: '45',
        buildSignature: '');
    String? copied;
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsChromeScope(
          child: SettingsReadingColumn(
              children: [AboutSnippet(client: _Machine())]),
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(find.text('1.2.3'), findsOneWidget);
    expect(find.text('45'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    await t.tap(find.text('Copy version and build'));
    await t.pump();
    expect(copied, 'Snippet 1.2.3 (45)');
    expect(find.text('Copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pumpWidget(const SizedBox());
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a stamped build shows its short commit and copies the whole one',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    PackageInfo.setMockInitialValues(
        appName: 'snippet',
        packageName: 'snippet',
        version: '1.2.3',
        buildNumber: '45',
        buildSignature: '');
    String? copied;
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsChromeScope(
          child: SettingsReadingColumn(
              children: [
            AboutSnippet(client: _Machine(), commit: '5b08299212345678abcd')
          ]),
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(find.text('1.2.3 · 5b082992'), findsOneWidget);
    expect(find.text('45'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    await t.tap(find.text('Copy version and build'));
    await t.pump();
    expect(copied, 'Snippet 1.2.3 (45) 5b08299212345678abcd');
    expect(find.text('Copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pumpWidget(const SizedBox());
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    debugDefaultTargetPlatformOverride = null;
  });
}
