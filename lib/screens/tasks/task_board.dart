import 'package:flutter/material.dart';
import '../../api.dart';
import '../../desk/tasks/desk_tasks_page.dart';

/// The desktop Tasks tab: the open task, with its list in the shell's column.
class TaskBoard extends StatelessWidget {
  const TaskBoard({super.key, required this.client});

  final DaemonClient client;

  @override
  Widget build(BuildContext context) => DeskTasksPage(client: client);
}
