import '../../tool_activity.dart';

export '../../tool_activity.dart' show StepMark, ToolStep;

/// What a step does, for grouping, icons and the activity sheet filters.
enum StepKind { search, read, web, edit, command, other }

/// Where a step stands. `pending` is a call whose result never came because
/// its run is no longer live (cut off); `running` is the same inside a live run.
/// `skipped` is a call the daemon declined by policy: neutral, never failed.
enum StepStatus { pending, running, done, failed, skipped }

StepKind stepKind(ToolStep s) {
  switch (toolBaseName(s.tool)) {
    case 'search_content' ||
          'grep_search' ||
          'find_by_name' ||
          'glob' ||
          'list_dir':
      return StepKind.search;
    case 'read_file' || 'view_file' || 'view_image':
      return StepKind.read;
    case 'web_search' || 'web_read':
      return StepKind.web;
    case 'change_files':
      return StepKind.edit;
    case 'bash':
      return switch (stepCommand(s)?.kind) {
        CommandKind.search => StepKind.search,
        CommandKind.read => StepKind.read,
        _ => StepKind.command,
      };
  }
  return StepKind.other;
}

StepStatus stepStatus(ToolStep s, {bool live = true}) {
  if (s.running) return live ? StepStatus.running : StepStatus.pending;
  if (s.skipped) return StepStatus.skipped;
  return stepFailed(s) ? StepStatus.failed : StepStatus.done;
}

/// The user or a restart ended the call before it had a result.
bool stepStopped(ToolStep s) {
  if (s.mark == StepMark.stopped) return true;
  final r = s.result;
  final error = r is Map ? r['error'] : null;
  return error is Map && error['code'] == 'interrupted';
}

/// The one failure predicate: exit status, error status, or a verify command
/// whose output reports failures despite exiting 0.
bool stepFailed(ToolStep s) =>
    !s.running && !s.skipped && (s.failed || verifyOutputFailed(s));
