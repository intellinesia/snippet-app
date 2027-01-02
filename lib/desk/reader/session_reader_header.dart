import 'package:flutter/material.dart';

import '../desk_seam.dart';
import 'reader_header.dart';

/// The header of a session: steps through the visible list on the left, its
/// own actions and the panel on the right.
class SessionReaderHeader extends StatelessWidget {
  const SessionReaderHeader({
    super.key,
    required this.itemKey,
    this.title,
    this.detail,
    this.status,
    this.extra = const [],
  });

  /// This session's key in the list; null for one the list never shows.
  final String? itemKey;
  final String? title;
  final String? detail;
  final Widget? status;
  final List<Widget> extra;

  Widget _step(String key, int delta) {
    final to = DeskSeam.instance.neighbour(key, delta);
    return ReaderIconButton(
      delta < 0 ? 'chevron-up' : 'chevron-down',
      key: ValueKey(delta < 0 ? 'reader-previous' : 'reader-next'),
      tooltip: delta < 0 ? 'Previous' : 'Next',
      onTap: to == null ? null : () => DeskSeam.instance.open?.call(to),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: DeskSeam.instance.order,
        builder: (_, __, ___) => ReaderHeader(
          leading: [
            if (itemKey case final key?) ...[_step(key, -1), _step(key, 1)],
          ],
          title: title,
          detail: detail,
          status: status,
          actions: [
            ...extra,
            const ReaderPanelButton(),
          ],
        ),
      );
}
