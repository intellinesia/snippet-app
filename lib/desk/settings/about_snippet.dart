import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../api.dart';
import '../../settings_form.dart';
import '../../theme.dart';
import '../../widgets.dart' show AppIcon;
import '../desk_lines.dart' show DeskLineLoading;

/// What is installed here, and whether it can reach its machine.
class AboutSnippet extends StatefulWidget {
  const AboutSnippet({super.key, required this.client});
  final DaemonClient client;

  @override
  State<AboutSnippet> createState() => _AboutSnippetState();
}

class _AboutSnippetState extends State<AboutSnippet> {
  PackageInfo? _app;
  Object? _error;
  bool? _online;
  bool _copied = false;
  Timer? _again, _shown;

  @override
  void initState() {
    super.initState();
    _read();
    _check();
    _again = Timer.periodic(const Duration(seconds: 15), (_) => _check());
  }

  @override
  void dispose() {
    _again?.cancel();
    _shown?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    setState(() => _error = null);
    try {
      final app = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _app = app);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _check() async {
    final ok = await widget.client.health().catchError((_) => false);
    if (mounted && ok != _online) setState(() => _online = ok);
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _shown?.cancel();
    setState(() => _copied = true);
    _shown = Timer(const Duration(seconds: 2),
        () => mounted ? setState(() => _copied = false) : null);
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    final version = app?.version ?? '', build = app?.buildNumber ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        Row(children: [
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Image.asset('assets/icon.png',
                  width: 44, height: 44, cacheWidth: 132),
            ),
          ),
          const SizedBox(width: 12),
          Text('Snippet',
              style: sans(20,
                  height: 26 / 20,
                  spacing: -0.3,
                  weight: FontWeight.w500,
                  color: AppColors.fg1)),
        ]),
        if (_error case final e?)
          SettingsGroup(header: 'Installation', children: [
            SettingsFailed("Couldn't load app details",
                error: e, onRetry: _read),
          ])
        else if (app == null)
          const Padding(
            padding: EdgeInsets.only(top: 32),
            child: DeskLineLoading('Loading app details', side: 0),
          )
        else ...[
          SettingsGroup(header: 'Installation', children: [
            if (version.isNotEmpty) SettingsRow(label: 'Version', value: version),
            if (build.isNotEmpty) SettingsRow(label: 'Build', value: build),
            if (_online case final on?)
              SettingsRow(
                  label: 'Status', value: on ? 'Connected' : 'Offline'),
          ]),
          if (version.isNotEmpty)
            SettingsGroup(header: 'Support', children: [
              Semantics(
                liveRegion: _copied,
                child: SettingsRow(
                  label: _copied ? 'Copied' : 'Copy version and build',
                  trailing: AppIcon(_copied ? 'check' : 'copy',
                      size: 16, color: AppColors.fg2),
                  onTap: () => _copy(build.isEmpty
                      ? 'Snippet $version'
                      : 'Snippet $version ($build)'),
                ),
              ),
            ]),
        ],
      ],
    );
  }
}
