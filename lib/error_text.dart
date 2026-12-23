import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'plain_error.dart';
import 'platform.dart';
import 'tap_detector.dart';
import 'theme.dart';

/// An error inside a form or panel. Desktop says what failed and what to do,
/// with the technical text to copy; phones show the text without credentials.
class ErrorText extends StatelessWidget {
  const ErrorText(this.error,
      {super.key,
      this.style,
      this.textAlign,
      this.maxLines,
      this.overflow,
      this.titled = false});

  final String error;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  /// The title above already says what failed.
  final bool titled;

  @override
  Widget build(BuildContext context) {
    final raw = redactToken(error);
    final plain = kMobile ? null : plainError(raw);
    final text = Text(
        plain == null
            ? raw
            : titled
                ? plain.next
                : plainErrorText(raw),
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow);
    if (plain == null) return text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: textAlign == TextAlign.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        text,
        Semantics(
          button: true,
          child: TapDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Clipboard.setData(ClipboardData(text: raw)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('Copy details',
                  style: (style ?? sans(12)).copyWith(
                      color: AppColors.fg2, fontWeight: W.label)),
            ),
          ),
        ),
      ],
    );
  }
}
