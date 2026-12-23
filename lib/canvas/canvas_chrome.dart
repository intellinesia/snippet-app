import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'canvas_minimap.dart';
import 'canvas_models.dart';
import 'canvas_viewport.dart';

/// Inspector body for a selected frame or element, in a phone sheet.
class CanvasInspectorView extends StatelessWidget {
  const CanvasInspectorView({
    super.key,
    required this.frame,
    required this.element,
    required this.framePins,
    required this.onCopyLink,
    required this.onAddPin,
  });

  final CanvasFrame frame;
  final CanvasElementRect? element;
  final List<CanvasPin> framePins;
  final VoidCallback onCopyLink;
  final VoidCallback onAddPin;

  @override
  Widget build(BuildContext context) {
    final el = element;
    final open = framePins.where((p) => !p.isResolved).length;
    return ListView(
      padding: EdgeInsets.all(S.s12),
      children: [
        Text(
            'Canvas / ${frame.title.isEmpty ? frame.id : frame.title}${el == null ? '' : ' / ${el.id}'}',
            style: mono(11, color: AppColors.fg3)),
        SizedBox(height: S.s12),
        Container(
          padding: EdgeInsets.all(S.s12),
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(R.of(8)),
            border: Border.all(
                color: AppColors.paneLine, width: AppColors.hairline),
          ),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(frame.title.isEmpty ? frame.id : frame.title,
                style: sans(13, weight: W.label, color: AppColors.fg1)),
            SizedBox(height: S.s4),
            Text('Server render current · ${frame.w.round()} px',
                style: sans(11, color: AppColors.fg3)),
            Text(
                '$open open ${open == 1 ? 'pin' : 'pins'} · ${framePins.length - open} resolved',
                style: sans(11, color: AppColors.fg3)),
          ]),
        ),
        SizedBox(height: S.s16),
        if (el != null) ...[
          Text('Element',
              style: sans(11, weight: W.label, color: AppColors.fg3)),
          SizedBox(height: S.s8),
          _InspectorRow(
              label: 'Type', value: el.tag.isEmpty ? 'Element' : el.tag),
          if (el.text.trim().isNotEmpty)
            _InspectorRow(label: 'Text', value: el.text.trim()),
          _InspectorRow(
              label: 'Position', value: 'x ${el.x.round()} y ${el.y.round()}'),
          _InspectorRow(
              label: 'Size', value: '${el.w.round()} × ${el.h.round()}'),
          _InspectorRow(label: 'Layer', value: el.id),
        ] else ...[
          Text('Frame', style: sans(11, weight: W.label, color: AppColors.fg3)),
          SizedBox(height: S.s8),
          _InspectorRow(
              label: 'Position',
              value: 'x ${frame.x.round()} y ${frame.y.round()}'),
          _InspectorRow(
              label: 'Size', value: '${frame.w.round()} × ${frame.h.round()}'),
          _InspectorRow(label: 'Revision', value: 'r${frame.rev}'),
        ],
        SizedBox(height: S.s16),
        Row(children: [
          Expanded(
            child: _InspectorAction(
              icon: 'copy',
              label: 'Copy link',
              onTap: onCopyLink,
            ),
          ),
          SizedBox(width: S.s8),
          Expanded(
            child: _InspectorAction(
              icon: 'pin',
              label: 'Add pin',
              onTap: onAddPin,
            ),
          ),
        ]),
        SizedBox(height: S.s12),
        Text(
            'Selection stays on the canvas while this panel is open. Esc closes the inspector.',
            style: sans(11, color: AppColors.fg3)),
      ],
    );
  }
}

class _InspectorRow extends StatelessWidget {
  const _InspectorRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 28),
        decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(
                  color: AppColors.paneLine, width: AppColors.hairline)),
        ),
        child: Row(children: [
          SizedBox(
              width: 82,
              child: Text(label, style: sans(11, color: AppColors.fg3))),
          Expanded(
            child: Text(value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(12, color: AppColors.fg2)),
          ),
        ]),
      );
}

class _InspectorAction extends StatelessWidget {
  const _InspectorAction(
      {required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.of(7)),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(R.of(7)),
            child: Container(
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.of(7)),
                border: Border.all(color: AppColors.paneLine),
              ),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                AppIcon(icon, size: 13, color: AppColors.fg2),
                SizedBox(width: S.s6),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, weight: W.label, color: AppColors.fg2)),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Persistent phone orientation cue. Android reads as a full-width band;
/// iOS reads as a floating capsule, while the information stays identical.
class CanvasMobileOrientationBar extends StatelessWidget {
  const CanvasMobileOrientationBar({
    super.key,
    required this.ios,
    required this.frames,
    required this.contentBounds,
    required this.viewport,
    required this.viewportSize,
    required this.selectedFrameId,
    required this.currentTitle,
    required this.currentIndex,
    required this.onPrevious,
    required this.onNext,
    required this.onFit,
  });

  final bool ios;
  final List<CanvasFrame> frames;
  final Rect? contentBounds;
  final CanvasViewportController viewport;
  final Size viewportSize;
  final String? selectedFrameId;
  final String currentTitle;
  final int currentIndex;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final zoom = viewport.scale;
    final position = frames.isEmpty
        ? '0 of 0'
        : currentIndex >= 0
            ? '${currentIndex + 1} of ${frames.length}'
            : '${frames.length} frames';
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(children: [
        SizedBox(width: S.s8),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: CanvasMinimap(
            frames: frames,
            contentBounds: contentBounds,
            viewport: viewport,
            viewportSize: viewportSize,
            selectedFrameId: selectedFrameId,
            size: const Size(68, 40),
            includeViewport: false,
          ),
        ),
        SizedBox(width: S.s8),
        Expanded(
          child: ListenableBuilder(
            listenable: viewport,
            builder: (_, __) => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(currentTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(15, weight: W.label, color: AppColors.fg1)),
                Text('$position · ${(zoom * 100).round()}%',
                    style: sans(11, color: AppColors.fg3)),
              ],
            ),
          ),
        ),
        _OrientationButton(
            icon: 'chevron-left', label: 'Previous frame', onTap: onPrevious),
        _OrientationButton(
            icon: 'chevron-right', label: 'Next frame', onTap: onNext),
        _OrientationButton(icon: 'expand', label: 'Fit canvas', onTap: onFit),
        SizedBox(width: S.s6),
      ]),
    );

    if (ios) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface2,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: AppColors.border),
          ),
          child: content,
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface1,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: content,
    );
  }
}

class _OrientationButton extends StatelessWidget {
  const _OrientationButton(
      {required this.icon, required this.label, required this.onTap});
  final String icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            width: 44,
            height: 44,
            child: AppIcon(icon,
                size: 17, color: onTap == null ? AppColors.fgDisabled : AppColors.fg1),
          ),
        ),
      );
}

/// Mobile action dock: Pins and Steps stay grouped, with the one primary
/// creation action separated as a circular add-pin button.
class CanvasMobileDock extends StatelessWidget {
  const CanvasMobileDock({
    super.key,
    required this.pinCount,
    required this.openPins,
    required this.onPins,
    required this.onSteps,
    required this.onAddPin,
  });

  final int pinCount;
  final int openPins;
  final VoidCallback onPins;
  final VoidCallback onSteps;
  final VoidCallback onAddPin;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Spacer(),
      Container(
        height: 56,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _DockButton(
            icon: 'pin',
            label: pinCount == 0 ? 'Pins' : 'Pins $pinCount',
            semanticLabel: 'Pins, $pinCount total, $openPins open',
            onTap: onPins,
          ),
          Container(width: 1, height: 28, color: AppColors.border),
          _DockButton(icon: 'history', label: 'Steps', onTap: onSteps),
        ]),
      ),
      const Spacer(),
      Semantics(
        button: true,
        label: 'Add pin',
        excludeSemantics: true,
        child: Material(
          color: AppColors.fg1,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onAddPin,
            child: SizedBox(
              width: 56,
              height: 56,
              child: AppIcon('pin', size: 20, color: AppColors.bg),
            ),
          ),
        ),
      ),
      SizedBox(width: S.s12),
    ]);
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticLabel,
  });
  final String icon;
  final String label;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: semanticLabel ?? label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: Container(
            constraints: const BoxConstraints(minWidth: 76, minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 17, color: AppColors.fg1),
              SizedBox(width: S.s8),
              Text(label, style: sans(14, color: AppColors.fg1)),
            ]),
          ),
        ),
      );
}
