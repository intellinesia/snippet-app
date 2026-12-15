import '../../tool_activity.dart';

export '../../tool_activity.dart' show ToolStep;

/// What a step does, for grouping and icons. Replaces `LedgerKind._kindOf`,
/// the activity sheet's `_kindOf` and `isLookupStep`/`isSearchStep` in step 2.
enum StepKind { search, read, web, edit, command, other }

/// Where a step stands. `pending` is a call whose result never came because
/// its run is no longer live (cut off); `running` is the same inside a live run.
enum StepStatus { pending, running, done, failed }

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

/// The one failure predicate: exit status, error status, or a verify command
/// whose output reports failures despite exiting 0.
StepStatus stepStatus(ToolStep s, {bool live = true}) {
  if (s.running) return live ? StepStatus.running : StepStatus.pending;
  return s.failed || verifyOutputFailed(s)
      ? StepStatus.failed
      : StepStatus.done;
}
