import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'plain_error.dart';
import 'platform.dart';

// The daemon counts entries before deduplicating paths.
const maxMessageAttachments = 8;

int attachmentSlots(int current, int incoming, void Function(String) warn) {
  final available = (maxMessageAttachments - current).clamp(0, incoming);
  if (available < incoming) {
    final skipped = incoming - available;
    warn('Up to $maxMessageAttachments attachments per message. '
        '$skipped ${skipped == 1 ? 'file' : 'files'} not added.');
  }
  return available;
}

class PickedLocalFile {
  final String name;
  final String path;
  final bool voiceNote;
  const PickedLocalFile({
    required this.name,
    required this.path,
    this.voiceNote = false,
  });

  Future<Uint8List> readAsBytes() => File(path).readAsBytes();
}

/// Desktop FilePicker 12 can throw MissingPluginException when the federated
/// Linux/macOS implementation never registered (stale runner or Linux host).
/// Fall back to a portal/zenity/osascript chooser so attach still works.
Future<List<PickedLocalFile>> pickLocalFiles({bool imagesOnly = false}) async {
  try {
    final files = await FilePicker.pickFiles(
        type: imagesOnly ? FileType.image : FileType.any);
    return [
      for (final f in files)
        if ((f.path ?? '').isNotEmpty)
          PickedLocalFile(name: f.name, path: f.path!),
    ];
  } on MissingPluginException {
    if (kMobile) rethrow;
    return _desktopChooser(imagesOnly);
  } on UnimplementedError {
    if (kMobile) rethrow;
    return _desktopChooser(imagesOnly);
  }
}

Future<List<PickedLocalFile>> _desktopChooser(bool imagesOnly) async {
  final paths = kMacOS ? await _osascriptFiles(imagesOnly) : await _linuxFiles();
  final out = <PickedLocalFile>[];
  for (final path in paths) {
    if (!await File(path).exists()) continue;
    out.add(PickedLocalFile(
      name: path.split(Platform.pathSeparator).last,
      path: path,
    ));
  }
  return out;
}

Future<List<String>> _osascriptFiles(bool imagesOnly) async {
  final result = await Process.run('osascript', [
    '-e',
    imagesOnly
        ? 'set picked to choose file of type {"public.image"} with multiple selections allowed'
        : 'set picked to choose file with multiple selections allowed',
    '-e',
    'set out to ""',
    '-e',
    'repeat with f in picked',
    '-e',
    'set out to out & POSIX path of f & linefeed',
    '-e',
    'end repeat',
    '-e',
    'return out',
  ]);
  if (result.exitCode != 0) return const [];
  return _splitChooserOutput(result.stdout.toString());
}

Future<List<String>> _linuxFiles() async {
  for (final cmd in [
    [
      'zenity',
      '--file-selection',
      '--multiple',
      '--separator=\n',
      '--title=Add context',
    ],
    ['kdialog', '--getopenfilename', '--multiple', '--separate-output'],
  ]) {
    try {
      final result = await Process.run(cmd.first, cmd.sublist(1));
      if (result.exitCode == 0) {
        return _splitChooserOutput(result.stdout.toString());
      }
    } catch (_) {}
  }
  throw SaidError(
      'No file picker available. Install zenity or rebuild the desktop app.');
}

List<String> _splitChooserOutput(String raw) {
  return raw
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

/// Ask where to write [fileName] and persist [bytes].
///
/// FilePicker 12's Linux/macOS plugin can throw MissingPluginException for
/// `save` on a stale runner. Fall back to zenity/kdialog/osascript so
/// present-file Download still works.
Future<String?> saveLocalFile({
  required String fileName,
  required Uint8List bytes,
}) async {
  try {
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes);
    return uri?.toFilePath();
  } on MissingPluginException {
    if (kMobile) rethrow;
  } on UnimplementedError {
    if (kMobile) rethrow;
  }
  final dest =
      kMacOS ? await _osascriptSave(fileName) : await _linuxSave(fileName);
  if (dest == null) return null;
  await File(dest).writeAsBytes(bytes, flush: true);
  return dest;
}

Future<String?> _osascriptSave(String fileName) async {
  final escaped = fileName.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
  final result = await Process.run('osascript', [
    '-e',
    'POSIX path of (choose file name with prompt "Save as" default name "$escaped")',
  ]);
  if (result.exitCode != 0) return null;
  final path = result.stdout.toString().trim();
  return path.isEmpty ? null : path;
}

Future<String?> _linuxSave(String fileName) async {
  for (final cmd in [
    [
      'zenity',
      '--file-selection',
      '--save',
      '--confirm-overwrite',
      '--filename=$fileName',
      '--title=Save file',
    ],
    ['kdialog', '--getsavefilename', fileName],
  ]) {
    try {
      final result = await Process.run(cmd.first, cmd.sublist(1));
      if (result.exitCode == 0) {
        final path = result.stdout.toString().trim();
        if (path.isNotEmpty) return path;
      }
    } catch (_) {}
  }
  throw SaidError(
      'No save dialog available. Install zenity or rebuild the desktop app.');
}
