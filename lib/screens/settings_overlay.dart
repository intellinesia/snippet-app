import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../platform.dart';
import '../desktop_layout.dart';
import 'settings_panel.dart';
import 'settings_sheet.dart';

export 'settings_panel.dart' show SettingsPage;
export 'settings_pages.dart'
    show
        kSettingsGroups,
        settingsPageLabel,
        settingsPageIcon,
        settingsPageKeywords;

SettingsPage _lastPage = SettingsPage.general;
BuildContext? _openContext;

/// True while the Settings sheet is up.
bool get settingsOverlayOpen => _openContext != null;

/// Closes the open Settings overlay, if any (the shortcut toggles it).
void closeSettingsOverlay() {
  final c = _openContext;
  if (c != null && c.mounted) Navigator.of(c).maybePop();
}

/// Settings on the phone: a sheet over whatever is open. Desktop shows it in
/// the shell instead.
Future<void> showSettings(
  BuildContext context, {
  required DaemonClient client,
  required List<Instance> instances,
  required Instance? active,
  required void Function(Instance) onRemove,
  void Function(Instance, String)? onRename,
  void Function(Instance)? onSelect,
  void Function(Instance)? onAdd,
  SettingsPage? page,
  String? backLabel,
  String? targetId,
  ValueChanged<String>? onSearchAll,
}) {
  // Session-scoped: a plain reopen lands where the user last was.
  if (page != null) _lastPage = page;
  final host = SettingsHost(
    client: client,
    instances: instances,
    active: active,
    onRemove: onRemove,
    onRename: onRename,
    onSelect: onSelect,
    onAdd: onAdd,
    page: _lastPage,
    startOnPage: page != null,
    deepLink: page != null && backLabel != null,
    backLabel: backLabel,
    targetId: page == null ? null : targetId,
    onSearchAll: onSearchAll,
    onPage: (p) => _lastPage = p,
  );
  return showSettingsSheet(context, host: host, register: _register)
      .whenComplete(() => _openContext = null);
}

void _register(BuildContext ctx) => _openContext = ctx;

/// What the desktop page and the sheet both need: page bodies' data and callbacks,
/// the page to open on and the deep-link origin.
class SettingsHost {
  const SettingsHost({
    required this.client,
    required this.instances,
    required this.active,
    required this.onRemove,
    required this.page,
    required this.onPage,
    this.onRename,
    this.onSelect,
    this.onAdd,
    this.startOnPage = false,
    this.deepLink = false,
    this.backLabel,
    this.targetId,
    this.onSearchAll,
  });

  final DaemonClient client;
  final List<Instance> instances;
  final Instance? active;
  final void Function(Instance) onRemove;
  final void Function(Instance, String)? onRename;
  final void Function(Instance)? onSelect;
  final void Function(Instance)? onAdd;
  final SettingsPage page;
  final ValueChanged<SettingsPage> onPage;

  /// The caller named a page (phone: open on it at large, not the index).
  final bool startOnPage;
  final bool deepLink;
  final String? backLabel;

  /// Page-local row id a deep link scrolls to and highlights (spec X2.5).
  final String? targetId;
  final ValueChanged<String>? onSearchAll;

  Widget body(
    SettingsPage page, {
    ValueChanged<SettingsPage>? onOpenPage,
    SettingsBreadcrumbController? breadcrumb,
    Key? sectionKey,
  }) =>
      SettingsChromeScope(
          breadcrumb: breadcrumb,
          child: SettingsSectionView(
            key: sectionKey ?? ValueKey('settings-body-${page.name}'),
            client: client,
            instances: instances,
            active: active,
            page: page,
            targetId: page == this.page ? targetId : null,
            onSelectPage: onOpenPage,
            chromeless: true,
            v5Desktop: !kMobile,
            onRemove: onRemove,
            onRename: onRename,
            onSelect: onSelect,
            onAdd: onAdd,
          ));
}
