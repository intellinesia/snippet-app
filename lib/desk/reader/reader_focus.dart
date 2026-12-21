import 'package:flutter/widgets.dart';

import '../../platform.dart';
import '../desk_seam.dart';

/// Lets the list put the caret in this reader's composer.
mixin ReaderComposerFocus<T extends StatefulWidget> on State<T> {
  /// This reader's key in [DeskSeam].
  String get deskKey;
  FocusNode get deskFocus;

  @override
  void initState() {
    super.initState();
    if (kMobile) return;
    DeskSeam.instance.composerFocus.addListener(_take);
    WidgetsBinding.instance.addPostFrameCallback((_) => _take());
  }

  @override
  void dispose() {
    DeskSeam.instance.composerFocus.removeListener(_take);
    super.dispose();
  }

  void _take() {
    if (!mounted || !DeskSeam.instance.takeComposerFocus(deskKey)) return;
    // The request can land while its tab is still being shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) deskFocus.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}
