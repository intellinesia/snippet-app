import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import '../widgets.dart';
import '../tap_detector.dart';

/// Phone: a command's full output in a sheet, in the step page's plain form:
/// the command as one quiet line, what it printed in a frame, and what it
/// printed as errors in a second frame in the danger colour. Each part has
/// its own Copy; there are no tabs or headings.
Future<void> showToolOutputSheet(
  BuildContext context, {
  required String input,
  required String output,
  required String error,
}) {
  return showModalBottomSheet<void>(
    sheetAnimationStyle: sheetMotion,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ToolOutputSheet(input: input, output: output, error: error),
  );
}

class ToolOutputSheet extends StatelessWidget {
  const ToolOutputSheet({
    super.key,
    required this.input,
    required this.output,
    required this.error,
  });

  final String input;
  final String output;
  final String error;

  @override
  Widget build(BuildContext context) {
    void copy(String text) {
      HapticFeedback.selectionClick();
      Clipboard.setData(ClipboardData(text: text));
      toast(context, 'Copied');
    }

    final out = output.trimRight();
    final err = error.trimRight();
    final mono = codeMono(13, height: 1.5, color: AppColors.fg1);
    return AppSheetSurface(
      // Read under the surface: the iPhone card already clears the indicator.
      child: Builder(
        builder: (context) => Padding(
          key: const ValueKey('tool-output-body'),
          padding:
              EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.7),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (input.trim().isNotEmpty)
                      StepInputLine(
                          icon: 'terminal',
                          text: input.trim(),
                          onCopy: () => copy(input.trim())),
                    const SizedBox(height: 8),
                    StepOutBlock(
                      onCopy: out.isEmpty ? null : () => copy(out),
                      child: SelectableText(out.isEmpty ? 'No output' : out,
                          style: out.isEmpty
                              ? mono.copyWith(color: AppColors.fg3)
                              : mono),
                    ),
                    if (err.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      StepOutBlock(
                        onCopy: () => copy(err),
                        child: SelectableText(err,
                            style: mono.copyWith(color: AppColors.danger)),
                      ),
                    ],
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a step was given, as one quiet line with its icon, and Copy at the
/// right, in line with the Copy of the frame under it.
class StepInputLine extends StatelessWidget {
  const StepInputLine(
      {super.key,
      required this.icon,
      required this.text,
      required this.onCopy});
  final String icon;
  final String text;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: AppIcon(icon, size: 16, color: AppColors.fg3),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SelectableText(text,
                  style: codeMono(13.5, height: 1.5, color: AppColors.fg2)),
            ),
          ),
          // The frame below draws a 1px edge, and its Copy sits inside it.
          Padding(
            padding: const EdgeInsets.only(right: StepOutBlock.edge),
            child: StepCopyButton(onTap: onCopy, label: 'Copy'),
          ),
        ],
      );
}

/// What came back, in a plain frame with its own Copy in the corner.
class StepOutBlock extends StatelessWidget {
  const StepOutBlock({super.key, required this.child, this.onCopy});
  final Widget child;
  final VoidCallback? onCopy;

  static const edge = 1.0;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border, width: edge),
        ),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, 12, onCopy == null ? 14 : 44, 12),
            child: child,
          ),
          if (onCopy != null)
            Positioned(
                top: 0,
                right: 0,
                child: StepCopyButton(onTap: onCopy!, label: 'Copy output')),
        ]),
      );
}

class StepCopyButton extends StatelessWidget {
  const StepCopyButton({super.key, required this.onTap, required this.label});
  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: TapDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child:
                Center(child: AppIcon('copy', size: 16, color: AppColors.fg3)),
          ),
        ),
      );
}
