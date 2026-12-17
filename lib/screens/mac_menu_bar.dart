import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../text_size.dart';

/// Whether the native macOS menu bar is ours to build: a real Mac, not a
/// platform override in a test or the Linux audit harness.
bool get kNativeMacMenus =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS && Platform.isMacOS;

/// The macOS menu bar: the app's own commands where Mac users look for them.
/// The shell's key handler sees each shortcut first; a menu item fires when it
/// is clicked or the key reaches the menu unhandled, so neither runs twice.
class MacMenuBar extends StatelessWidget {
  const MacMenuBar({
    super.key,
    required this.child,
    required this.onSettings,
    required this.onNewChat,
    required this.onNewTab,
    required this.onCloseTab,
    required this.onToggleSidebar,
    required this.sidebarHidden,
    required this.onShortcuts,
    this.enabled,
  });

  final Widget child;
  final VoidCallback onSettings;
  final VoidCallback onNewChat;
  final VoidCallback onNewTab;
  final VoidCallback onCloseTab;
  final VoidCallback onToggleSidebar;
  final bool sidebarHidden;
  final VoidCallback onShortcuts;

  /// Tests force the bar on; otherwise it is built only on a real Mac.
  final bool? enabled;

  static void _edit(Intent intent) {
    final ctx = primaryFocus?.context;
    if (ctx != null) Actions.maybeInvoke(ctx, intent);
  }

  static const _kb = SelectionChangedCause.keyboard;

  List<PlatformMenuItem> menus() {
    PlatformProvidedMenuItem provided(PlatformProvidedMenuItemType t) =>
        PlatformProvidedMenuItem(type: t);
    PlatformMenuItem item(String label, VoidCallback onSelected,
            [MenuSerializableShortcut? shortcut]) =>
        PlatformMenuItem(
            label: label, onSelected: onSelected, shortcut: shortcut);
    SingleActivator cmd(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, meta: true, shift: shift);
    final text = TextSize.instance;
    return [
      PlatformMenu(label: 'Snippet', menus: [
        PlatformMenuItemGroup(
            members: [provided(PlatformProvidedMenuItemType.about)]),
        PlatformMenuItemGroup(members: [
          item('Settings\u2026', onSettings, cmd(LogicalKeyboardKey.comma)),
        ]),
        PlatformMenuItemGroup(
            members: [provided(PlatformProvidedMenuItemType.servicesSubmenu)]),
        PlatformMenuItemGroup(members: [
          provided(PlatformProvidedMenuItemType.hide),
          provided(PlatformProvidedMenuItemType.hideOtherApplications),
          provided(PlatformProvidedMenuItemType.showAllApplications),
        ]),
        PlatformMenuItemGroup(
            members: [provided(PlatformProvidedMenuItemType.quit)]),
      ]),
      PlatformMenu(label: 'File', menus: [
        PlatformMenuItemGroup(members: [
          item('New Chat', onNewChat, cmd(LogicalKeyboardKey.keyN)),
          item('New Tab', onNewTab, cmd(LogicalKeyboardKey.keyT)),
        ]),
        PlatformMenuItemGroup(members: [
          item('Close Tab', onCloseTab, cmd(LogicalKeyboardKey.keyW)),
        ]),
      ]),
      // The bar replaces the template menus, Edit included, so it is rebuilt
      // here and routed to whatever holds focus.
      PlatformMenu(label: 'Edit', menus: [
        PlatformMenuItemGroup(members: [
          item('Undo', () => _edit(const UndoTextIntent(_kb)),
              cmd(LogicalKeyboardKey.keyZ)),
          item('Redo', () => _edit(const RedoTextIntent(_kb)),
              cmd(LogicalKeyboardKey.keyZ, shift: true)),
        ]),
        PlatformMenuItemGroup(members: [
          item('Cut', () => _edit(const CopySelectionTextIntent.cut(_kb)),
              cmd(LogicalKeyboardKey.keyX)),
          item('Copy', () => _edit(CopySelectionTextIntent.copy),
              cmd(LogicalKeyboardKey.keyC)),
          item('Paste', () => _edit(const PasteTextIntent(_kb)),
              cmd(LogicalKeyboardKey.keyV)),
          item('Select All', () => _edit(const SelectAllTextIntent(_kb)),
              cmd(LogicalKeyboardKey.keyA)),
        ]),
      ]),
      PlatformMenu(label: 'View', menus: [
        PlatformMenuItemGroup(members: [
          item(sidebarHidden ? 'Show Sidebar' : 'Hide Sidebar',
              onToggleSidebar, cmd(LogicalKeyboardKey.keyB)),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(
              label: 'Bigger',
              onSelected: text.canGrow ? text.bigger : null,
              shortcut: const CharacterActivator('+', meta: true)),
          PlatformMenuItem(
              label: 'Smaller',
              onSelected: text.canShrink ? text.smaller : null,
              shortcut: const CharacterActivator('-', meta: true)),
          PlatformMenuItem(
              label: 'Actual Size',
              onSelected: text.isDefault ? null : text.reset,
              shortcut: const CharacterActivator('0', meta: true)),
        ]),
        PlatformMenuItemGroup(
            members: [provided(PlatformProvidedMenuItemType.toggleFullScreen)]),
      ]),
      PlatformMenu(label: 'Window', menus: [
        PlatformMenuItemGroup(members: [
          provided(PlatformProvidedMenuItemType.minimizeWindow),
          provided(PlatformProvidedMenuItemType.zoomWindow),
        ]),
        PlatformMenuItemGroup(members: [
          provided(PlatformProvidedMenuItemType.arrangeWindowsInFront),
        ]),
      ]),
      PlatformMenu(label: 'Help', menus: [
        item('Keyboard Shortcuts', onShortcuts,
            cmd(LogicalKeyboardKey.slash)),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!(enabled ?? kNativeMacMenus)) return child;
    // Text size enables Bigger, Smaller and Actual Size at the ends.
    return ValueListenableBuilder<double>(
      valueListenable: TextSize.instance,
      builder: (_, __, child) => PlatformMenuBar(menus: menus(), child: child!),
      child: child,
    );
  }
}
