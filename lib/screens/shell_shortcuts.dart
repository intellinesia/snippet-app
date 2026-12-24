import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart' show TerminalView;
import 'package:flutter/services.dart';

import '../text_size.dart';
import '../theme.dart';
import '../widgets.dart';

/// Centralized keyboard shortcut handler for the desktop shell.
class ShellShortcutsHandler {
  final VoidCallback? onBack, onForward;
  final void Function() onCloseActiveTab;
  final void Function() onNewSession;
  final void Function(int delta) onActivateRelativeTab;
  final void Function(int index) onActivateTab;
  final void Function() onOpenActiveFiles;
  final void Function() onOpenMacGit;
  final void Function()? onToggleSidebar;
  final void Function()? onToggleRightPanel;
  final void Function()? onOpenCommandPalette;
  final void Function()? onFocusComposer;
  final void Function()? onOpenSettings;
  final void Function() onStopRunningTask;
  final void Function() onShowShortcuts;

  const ShellShortcutsHandler({
    this.onBack,
    this.onForward,
    required this.onCloseActiveTab,
    required this.onNewSession,
    required this.onActivateRelativeTab,
    required this.onActivateTab,
    required this.onOpenActiveFiles,
    required this.onOpenMacGit,
    this.onToggleSidebar,
    this.onToggleRightPanel,
    this.onOpenCommandPalette,
    this.onFocusComposer,
    this.onOpenSettings,
    required this.onStopRunningTask,
    required this.onShowShortcuts,
  });

  static bool get metaDown =>
      HardwareKeyboard.instance.isMetaPressed ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.metaLeft) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.metaRight) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.meta);

  static bool get ctrlDown =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.controlLeft) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.controlRight) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.control);

  static bool get altDown =>
      HardwareKeyboard.instance.isAltPressed ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.altLeft) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.altRight) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.alt);

  static bool get shiftDown =>
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.shiftLeft) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.shiftRight) ||
      HardwareKeyboard.instance.logicalKeysPressed
          .contains(LogicalKeyboardKey.shift);

  static bool get cmdOrCtrl => metaDown || ctrlDown;

  /// Handles global key events and invokes corresponding actions.
  /// Returns `true` if the event was handled.
  bool handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final key = event.logicalKey;

    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    if (!shiftDown && !ctrlDown && metaDown == mac && altDown != mac) {
      final back =
          mac ? LogicalKeyboardKey.bracketLeft : LogicalKeyboardKey.arrowLeft;
      final forward =
          mac ? LogicalKeyboardKey.bracketRight : LogicalKeyboardKey.arrowRight;
      final action = key == back
          ? onBack
          : key == forward
              ? onForward
              : null;
      if (action != null) {
        final focus = FocusManager.instance.primaryFocus?.context;
        if (focus?.findAncestorWidgetOfExactType<EditableText>() != null ||
            focus?.findAncestorWidgetOfExactType<TerminalView>() != null) {
          return false;
        }
        action();
        return true;
      }
    }

    // 1. Alt + 1..9 (Linux/Windows tab jumping; Option+Arrow is reserved for word navigation)
    if (!cmdOrCtrl && altDown && !shiftDown) {
      for (var i = 0; i < 9; i++) {
        if (key.keyId == LogicalKeyboardKey.digit1.keyId + i ||
            key.keyId == LogicalKeyboardKey.numpad1.keyId + i) {
          onActivateTab(i);
          return true;
        }
      }
    }

    // Help shortcut: F1 (without modifiers)
    if (key == LogicalKeyboardKey.f1 && !cmdOrCtrl && !altDown && !shiftDown) {
      onShowShortcuts();
      return true;
    }

    // Remaining shortcuts require Cmd (macOS) or Ctrl (Linux/Windows)
    if (!cmdOrCtrl) return false;

    // Close active tab: Cmd/Ctrl + W
    if (key == LogicalKeyboardKey.keyW && !shiftDown && !altDown) {
      onCloseActiveTab();
      return true;
    }

    // New session: Cmd/Ctrl + N or Cmd/Ctrl + T
    if ((key == LogicalKeyboardKey.keyN || key == LogicalKeyboardKey.keyT) &&
        !shiftDown &&
        !altDown) {
      onNewSession();
      return true;
    }

    // Toggle Left Sidebar: Cmd/Ctrl + B
    if (key == LogicalKeyboardKey.keyB && !shiftDown && !altDown) {
      if (onToggleSidebar != null) {
        onToggleSidebar!();
        return true;
      }
    }

    // Toggle Secondary/Right Panel: Cmd/Ctrl + \
    if (key == LogicalKeyboardKey.backslash && !shiftDown && !altDown) {
      if (onToggleRightPanel != null) {
        onToggleRightPanel!();
        return true;
      }
    }

    // Command Palette: Cmd/Ctrl + K or Cmd/Ctrl + P
    if ((key == LogicalKeyboardKey.keyK || key == LogicalKeyboardKey.keyP) &&
        !shiftDown &&
        !altDown) {
      if (onOpenCommandPalette != null) {
        onOpenCommandPalette!();
        return true;
      }
    }

    // Focus Composer: Cmd/Ctrl + L
    if (key == LogicalKeyboardKey.keyL && !shiftDown && !altDown) {
      if (onFocusComposer != null) {
        onFocusComposer!();
        return true;
      }
    }

    // Tab switching: Ctrl + Tab / Ctrl + Shift + Tab, Ctrl + PageUp / PageDown
    if ((key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.pageDown) &&
        ctrlDown &&
        !altDown &&
        !metaDown) {
      onActivateRelativeTab(
          key == LogicalKeyboardKey.tab && shiftDown ? -1 : 1);
      return true;
    }
    if (key == LogicalKeyboardKey.pageUp && ctrlDown && !altDown && !metaDown) {
      onActivateRelativeTab(-1);
      return true;
    }

    // Tab switching on macOS: Cmd + Shift + [ / ]
    if (metaDown && shiftDown && !altDown) {
      if (key == LogicalKeyboardKey.bracketLeft) {
        onActivateRelativeTab(-1);
        return true;
      }
      if (key == LogicalKeyboardKey.bracketRight) {
        onActivateRelativeTab(1);
        return true;
      }
    }

    // Tab switching: Cmd/Ctrl + Alt + Left / Right
    if ((key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) &&
        altDown) {
      onActivateRelativeTab(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      return true;
    }

    // File Tree: Cmd/Ctrl + Shift + E or Cmd/Ctrl + Shift + F
    if ((key == LogicalKeyboardKey.keyE || key == LogicalKeyboardKey.keyF) &&
        shiftDown &&
        !altDown) {
      onOpenActiveFiles();
      return true;
    }

    // Git Diff: Cmd/Ctrl + Shift + G
    if (key == LogicalKeyboardKey.keyG && shiftDown && !altDown) {
      onOpenMacGit();
      return true;
    }

    // Stop active running task: Cmd/Ctrl + .
    if (key == LogicalKeyboardKey.period && !shiftDown && !altDown) {
      onStopRunningTask();
      return true;
    }

    // Settings: Cmd/Ctrl + ,
    if (key == LogicalKeyboardKey.comma && !shiftDown && !altDown) {
      if (onOpenSettings != null) {
        onOpenSettings!();
        return true;
      }
    }

    // Text size: Cmd/Ctrl + = (or +), Cmd/Ctrl + -, Cmd/Ctrl + 0
    if (!altDown) {
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        TextSize.instance.bigger();
        return true;
      }
      if (!shiftDown &&
          (key == LogicalKeyboardKey.minus ||
              key == LogicalKeyboardKey.numpadSubtract)) {
        TextSize.instance.smaller();
        return true;
      }
      if (!shiftDown &&
          (key == LogicalKeyboardKey.digit0 ||
              key == LogicalKeyboardKey.numpad0)) {
        TextSize.instance.reset();
        return true;
      }
    }

    // Show shortcuts: Cmd/Ctrl + /
    if (key == LogicalKeyboardKey.slash && !shiftDown && !altDown) {
      onShowShortcuts();
      return true;
    }

    // Tab jumping: Cmd/Ctrl + 1..9
    for (var i = 0; i < 9; i++) {
      if ((key.keyId == LogicalKeyboardKey.digit1.keyId + i ||
              key.keyId == LogicalKeyboardKey.numpad1.keyId + i) &&
          !shiftDown &&
          !altDown) {
        onActivateTab(i);
        return true;
      }
    }

    return false;
  }
}

/// Displays modal sheet with keyboard shortcuts.
void showDesktopShortcutsDialog(BuildContext context) {
  Widget shortcutRow(String keys, String label) => Padding(
        padding: EdgeInsets.symmetric(vertical: S.of(7)),
        child: Row(children: [
          Expanded(child: Text(label, style: sans(13, color: AppColors.fg1))),
          Text(keys, style: mono(11, color: AppColors.fg3)),
        ]),
      );

  showAppSheet(
    context,
    title: 'Keyboard shortcuts',
    maxWidth: 480,
    maxHeight: 620,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      shortcutRow('⌘/Ctrl N · ⌘/Ctrl T', 'New session'),
      shortcutRow('⌘/Ctrl B', 'Show or hide the list'),
      shortcutRow('↑ / ↓', 'Move through the list'),
      shortcutRow('⌘/Ctrl W', 'Close active tab'),
      shortcutRow('⌘/Ctrl 1–9 · Alt 1–9', 'Switch to tab'),
      shortcutRow(
          'Ctrl Tab · Ctrl/⌘ Alt ← / → · ⌘ ⇧ [ / ]', 'Previous / next tab'),
      shortcutRow(
          defaultTargetPlatform == TargetPlatform.macOS
              ? '⌘ [ / ]'
              : 'Alt ← / →',
          'Back / forward'),
      shortcutRow('⌘/Ctrl K · ⌘/Ctrl P', 'Command palette'),
      shortcutRow('⌘/Ctrl L', 'Focus message input'),
      shortcutRow('F6 · ⇧ F6', 'Next / previous part of the window'),
      shortcutRow('⌘/Ctrl ⇧ E · ⌘/Ctrl ⇧ F', 'File explorer'),
      shortcutRow('⌘/Ctrl ⇧ G', 'Git diff'),
      shortcutRow('⌘/Ctrl .', 'Stop active run'),
      shortcutRow('⌘/Ctrl ,', 'Settings'),
      shortcutRow('⌘/Ctrl + · − · 0', 'Text size: bigger, smaller, actual'),
      shortcutRow('⌘/Ctrl / · F1', 'Show shortcuts'),
      shortcutRow('Enter · ⌘/Ctrl Enter', 'Send message'),
      Padding(
        padding: EdgeInsets.only(top: S.of(14), bottom: S.of(4)),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('Tasks',
              style: sans(13, weight: W.label, color: AppColors.fg3)),
        ),
      ),
      shortcutRow('J / K · ↓ / ↑', 'Next / previous task'),
      shortcutRow('Enter', 'Open full view'),
      shortcutRow('X', 'Select'),
      shortcutRow('S', 'Change status'),
      shortcutRow('A', 'Assign'),
      shortcutRow('C', 'New task'),
      shortcutRow('/', 'Search tasks'),
      shortcutRow('Esc', 'Back'),
    ]),
  );
}
