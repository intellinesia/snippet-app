import 'package:flutter/material.dart';

import '../desk/desk_tip.dart';
import '../theme.dart';
import '../widgets.dart';
import 'canvas_minimap.dart';
import 'canvas_models.dart';
import 'canvas_viewport.dart';
import 'canvas_zoom.dart';

/// Top-level labelled command bar for desktop canvas. All primary commands
/// live here; the canvas itself stays free of competing corner controls.
class CanvasCommandBar extends StatelessWidget {
  const CanvasCommandBar({
    super.key,
    required this.title,
    required this.revision,
    required this.frameCount,
    required this.zoom,
    required this.openPins,
    required this.pinCount,
    required this.selectActive,
    required this.pinModeActive,
    required this.handActive,
    required this.pinsActive,
    required this.stepsActive,
    required this.onBack,
    required this.onSelectMode,
    required this.onPinMode,
    required this.onHandMode,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
    required this.onFrames,
    required this.onPins,
    required this.onSteps,
    required this.onShare,
  });

  final String title;
  final int? revision;
  final int frameCount;
  final double zoom;
  final int openPins;
  final int pinCount;
  final bool selectActive;
  final bool pinModeActive;
  final bool handActive;
  final bool pinsActive;
  final bool stepsActive;
  final VoidCallback? onBack;
  final VoidCallback onSelectMode;
  final VoidCallback onPinMode;
  final VoidCallback onHandMode;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final VoidCallback onFrames;
  final VoidCallback onPins;
  final VoidCallback onSteps;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final width = c.maxWidth.isFinite ? c.maxWidth : 1200.0;
      final identity = _CanvasIdentity(
        title: title,
        revision: revision,
        frameCount: frameCount,
        compact: width < 620,
        onBack: onBack,
      );
      final iconOnly = width < 420;
      final modes = _CommandGroup(children: [
        _CommandButton(
          icon: 'scan',
          label: iconOnly ? '' : 'Select',
          shortcut: 'V',
          semanticLabel: 'Select tool, shortcut V',
          active: selectActive,
          onTap: onSelectMode,
        ),
        _CommandButton(
          icon: 'pin',
          label: iconOnly ? '' : 'Pin',
          shortcut: 'P',
          semanticLabel: 'Pin tool, shortcut P',
          active: pinModeActive,
          onTap: onPinMode,
        ),
        _CommandButton(
          icon: 'hand',
          label: iconOnly ? '' : 'Hand',
          shortcut: 'H',
          semanticLabel: 'Hand tool, shortcut H',
          active: handActive,
          onTap: onHandMode,
        ),
      ]);
      final zoomControls = _CommandGroup(children: [
        _CommandButton(
          icon: 'minus',
          label: '',
          semanticLabel: 'Zoom out',
          onTap: onZoomOut,
          narrow: true,
        ),
        _ZoomReadout(zoom: zoom),
        _CommandButton(
          icon: 'plus',
          label: '',
          semanticLabel: 'Zoom in',
          onTap: onZoomIn,
          narrow: true,
        ),
        const _GroupDivider(),
        _CommandButton(
          icon: 'expand',
          label: iconOnly ? '' : 'Fit',
          shortcut: 'F',
          semanticLabel: 'Fit canvas, shortcut F',
          onTap: onFit,
        ),
        _CommandButton(
          icon: 'grid',
          label: iconOnly ? '' : 'Frames',
          shortcut: '/',
          semanticLabel: 'Frame navigator, shortcut slash',
          onTap: onFrames,
        ),
      ]);
      final actions = Row(mainAxisSize: MainAxisSize.min, children: [
        _CommandButton(
          icon: 'pin',
          label: pinCount == 0 ? 'Pins' : 'Pins $pinCount',
          active: pinsActive,
          semanticLabel: 'Pins, $pinCount total, $openPins open',
          onTap: onPins,
        ),
        SizedBox(width: S.s8),
        _CommandButton(
          icon: 'history',
          label: 'Steps',
          active: stepsActive,
          onTap: onSteps,
        ),
        SizedBox(width: S.s8),
        _CommandButton(
          icon: 'share',
          label: 'Share',
          primary: true,
          onTap: onShare,
        ),
      ]);

      final wide = width >= 980;
      final body = wide
          ? Row(children: [
              Flexible(flex: 3, child: identity),
              modes,
              SizedBox(width: S.s8),
              zoomControls,
              const Spacer(),
              actions,
            ])
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (width < 560)
                  Align(alignment: Alignment.centerLeft, child: identity)
                else
                  Row(children: [
                    Expanded(child: identity),
                    actions,
                  ]),
                if (width < 560) ...[
                  SizedBox(height: S.s6),
                  Align(alignment: Alignment.centerLeft, child: actions),
                ],
                SizedBox(height: S.s6),
                Align(
                  alignment:
                      width < 560 ? Alignment.centerLeft : Alignment.center,
                  child: Wrap(
                    spacing: S.s8,
                    runSpacing: S.s6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [modes, zoomControls],
                  ),
                ),
              ],
            );

      return Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(S.s12, S.s6, S.s12, S.s6),
        decoration: BoxDecoration(
          color: AppColors.bg,
          border: Border(
            bottom: BorderSide(
                color: AppColors.paneLine, width: AppColors.hairline),
          ),
        ),
        child: body,
      );
    });
  }
}

class _CanvasIdentity extends StatelessWidget {
  const _CanvasIdentity({
    required this.title,
    required this.revision,
    required this.frameCount,
    required this.compact,
    required this.onBack,
  });

  final String title;
  final int? revision;
  final int frameCount;
  final bool compact;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final subtitle = revision == null
        ? 'Canvas'
        : 'Canvas · r$revision · $frameCount ${frameCount == 1 ? 'frame' : 'frames'}';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (onBack != null) ...[
        _CommandButton(
          icon: 'arrow-left',
          label: '',
          semanticLabel: 'Back from canvas',
          onTap: onBack!,
          narrow: true,
        ),
        SizedBox(width: S.s8),
      ],
      Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(R.of(6)),
          border: Border.all(color: AppColors.accentLine),
        ),
        alignment: Alignment.center,
        child: AppIcon('grid', size: 14, color: AppColors.accent),
      ),
      if (!compact) ...[
        SizedBox(width: S.s8),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, weight: W.label, color: AppColors.fg1)),
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(11, color: AppColors.fg3)),
            ],
          ),
        ),
      ],
    ]);
  }
}

class _CommandGroup extends StatelessWidget {
  const _CommandGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(R.of(8)),
          border:
              Border.all(color: AppColors.paneLine, width: AppColors.hairline),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
}

class _GroupDivider extends StatelessWidget {
  const _GroupDivider();
  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 24,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: AppColors.paneLine,
      );
}

class _ZoomReadout extends StatelessWidget {
  const _ZoomReadout({required this.zoom});
  final double zoom;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 62, minHeight: 44),
        alignment: Alignment.center,
        child: Text('${(zoom * 100).round()}%',
            style: mono(12, weight: W.label, color: AppColors.fg1)),
      );
}

class _CommandButton extends StatelessWidget {
  const _CommandButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.shortcut,
    this.semanticLabel,
    this.active = false,
    this.primary = false,
    this.narrow = false,
  });

  final String icon;
  final String label;
  final String? shortcut;
  final String? semanticLabel;
  final VoidCallback onTap;
  final bool active;
  final bool primary;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final shownLabel =
        shortcut == null || label.isEmpty ? label : '$label $shortcut';
    final semantic = semanticLabel ??
        (shownLabel.isEmpty ? icon : shownLabel).trim() +
            (shortcut == null ? '' : '');
    final fg = primary
        ? AppColors.accentFg
        : active
            ? AppColors.fg1
            : AppColors.fg2;
    final fill = primary
        ? AppColors.accent
        : active
            ? AppColors.surface3
            : Colors.transparent;
    return Semantics(
      button: true,
      selected: active,
      label: semantic,
      excludeSemantics: true,
      child: Tooltip(
        message: semantic,
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(R.of(7)),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(R.of(7)),
            child: Container(
              constraints: BoxConstraints(
                minHeight: 40,
                minWidth: narrow ? 40 : 44,
              ),
              padding: EdgeInsets.symmetric(horizontal: narrow ? 5 : 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AppIcon(icon, size: 14, color: fg, filled: active || primary),
                if (shownLabel.isNotEmpty) ...[
                  SizedBox(width: S.s6),
                  Text(shownLabel,
                      maxLines: 1,
                      style: sans(12,
                          weight: active || primary ? W.label : W.body,
                          color: fg)),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom-left orientation surface. It can collapse to a visible map button,
/// but never disappears from desktop compact layouts.
class CanvasMapDock extends StatelessWidget {
  const CanvasMapDock({
    super.key,
    required this.frames,
    required this.contentBounds,
    required this.viewport,
    required this.viewportSize,
    required this.selectedFrameId,
    required this.collapsed,
    required this.compact,
    required this.onCollapsedChanged,
  });

  final List<CanvasFrame> frames;
  final Rect? contentBounds;
  final CanvasViewportController viewport;
  final Size viewportSize;
  final String? selectedFrameId;
  final bool collapsed;
  final bool compact;
  final ValueChanged<bool> onCollapsedChanged;

  @override
  Widget build(BuildContext context) {
    if (collapsed) {
      return _MapCollapsedButton(onTap: () => onCollapsedChanged(false));
    }
    final mapSize = compact ? const Size(132, 84) : const Size(160, 108);
    return Container(
      width: mapSize.width + 16,
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(R.of(9)),
        border:
            Border.all(color: AppColors.paneLine, width: AppColors.hairline),
      ),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 22,
          child: Row(children: [
            Text('Canvas map',
                style: sans(11, weight: W.label, color: AppColors.fg2)),
            const Spacer(),
            _MapCollapseButton(onTap: () => onCollapsedChanged(true)),
          ]),
        ),
        CanvasMinimap(
          frames: frames,
          contentBounds: contentBounds,
          viewport: viewport,
          viewportSize: viewportSize,
          selectedFrameId: selectedFrameId,
          size: mapSize,
        ),
        SizedBox(height: S.s4),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '${frames.length} ${frames.length == 1 ? 'frame' : 'frames'} · viewport shown',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sans(10, color: AppColors.fg3),
          ),
        ),
      ]),
    );
  }
}

class _MapCollapseButton extends StatelessWidget {
  const _MapCollapseButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Collapse canvas map',
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(R.xs),
          child: SizedBox(
            width: 28,
            height: 22,
            child:
                Icon(Icons.keyboard_arrow_down, size: 15, color: AppColors.fg3),
          ),
        ),
      );
}

class _MapCollapsedButton extends StatelessWidget {
  const _MapCollapsedButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Show canvas map',
        excludeSemantics: true,
        child: IconName(
          'Show canvas map',
          child: Material(
            color: AppColors.surface1,
            borderRadius: BorderRadius.circular(R.of(8)),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(R.of(8)),
              child: Container(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(R.of(8)),
                  border: Border.all(
                      color: AppColors.paneLine, width: AppColors.hairline),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon('map', size: 15, color: AppColors.fg2),
                  SizedBox(width: S.s6),
                  Text('Map',
                      style: sans(12, weight: W.label, color: AppColors.fg2)),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Search/jump overlay invoked from the Frames command or `/`.
class CanvasFrameNavigator extends StatefulWidget {
  const CanvasFrameNavigator({
    super.key,
    required this.frames,
    required this.onSelect,
    required this.onClose,
  });

  final List<CanvasFrame> frames;
  final ValueChanged<CanvasFrame> onSelect;
  final VoidCallback onClose;

  @override
  State<CanvasFrameNavigator> createState() => _CanvasFrameNavigatorState();
}

class _CanvasFrameNavigatorState extends State<CanvasFrameNavigator> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim().toLowerCase();
    final rows = [
      for (final frame in widget.frames)
        if (q.isEmpty ||
            frame.title.toLowerCase().contains(q) ||
            frame.id.toLowerCase().contains(q))
          frame,
    ];
    return Container(
      constraints: const BoxConstraints(maxWidth: 360, maxHeight: 430),
      decoration: BoxDecoration(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(R.of(10)),
        border:
            Border.all(color: AppColors.paneLine, width: AppColors.hairline),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Frame navigator',
                        style: sans(13, weight: W.label, color: AppColors.fg1)),
                    Text('Search or jump without losing zoom',
                        style: sans(11, color: AppColors.fg3)),
                  ]),
            ),
            CanvasCloseSmallButton(onPressed: widget.onClose),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            controller: _query,
            autofocus: true,
            style: sans(13, color: AppColors.fg1),
            decoration: InputDecoration(
              hintText: 'Find a frame',
              hintStyle: sans(13, color: AppColors.fg3),
              filled: true,
              fillColor: AppColors.surface2,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.of(7)),
                borderSide: BorderSide(color: AppColors.paneLine),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.of(7)),
                borderSide: BorderSide(color: AppColors.paneLine),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.of(7)),
                borderSide: BorderSide(color: AppColors.accentLine),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        SizedBox(height: S.s8),
        Flexible(
          child: rows.isEmpty
              ? Padding(
                  padding: EdgeInsets.all(S.s24),
                  child: Text('No frames match.',
                      style: sans(12, color: AppColors.fg3)),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _FrameNavigatorRow(
                    frame: rows[i],
                    onTap: () => widget.onSelect(rows[i]),
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 9),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('/ opens search · Esc returns to canvas',
                style: sans(10, color: AppColors.fg3)),
          ),
        ),
      ]),
    );
  }
}

class CanvasCloseSmallButton extends StatelessWidget {
  const CanvasCloseSmallButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Close',
        excludeSemantics: true,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(R.xs),
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(Icons.close, size: 16, color: AppColors.fg3),
          ),
        ),
      );
}

class _FrameNavigatorRow extends StatelessWidget {
  const _FrameNavigatorRow({required this.frame, required this.onTap});
  final CanvasFrame frame;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = frame.title.isEmpty ? frame.id : frame.title;
    return Semantics(
      button: true,
      label: 'Jump to frame $title',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.xs),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Container(
              width: 34,
              height: 28,
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppColors.paneLine),
              ),
              padding: const EdgeInsets.all(5),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 3, width: 18, color: AppColors.fg3),
                    const SizedBox(height: 3),
                    Container(height: 2, width: 22, color: AppColors.surface3),
                    const SizedBox(height: 2),
                    Container(height: 2, width: 14, color: AppColors.surface3),
                  ]),
            ),
            SizedBox(width: S.s8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(12, weight: W.label, color: AppColors.fg1)),
                  Text('${frame.w.round()} × ${frame.h.round()}',
                      style: mono(10, color: AppColors.fg3)),
                ],
              ),
            ),
            Text('Enter', style: sans(10, color: AppColors.fg3)),
          ]),
        ),
      ),
    );
  }
}

/// Bounded desktop inspector body for a selected frame/element.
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

/// Calm desktop status strip. It is informational only and does not compete
/// with the command bar.
class CanvasStatusStrip extends StatelessWidget {
  const CanvasStatusStrip({
    super.key,
    required this.viewport,
    required this.viewportSize,
    required this.status,
  });

  final CanvasViewportController viewport;
  final Size viewportSize;
  final String status;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: viewport,
        builder: (context, _) {
          final world = viewport.worldViewport(viewportSize);
          final tier = canvasZoomTierName(canvasZoomTier(viewport.scale));
          final compact = viewportSize.width < 760;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(children: [
              Expanded(
                child: Text(status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sans(10, color: AppColors.fg3)),
              ),
              if (!compact)
                Text(
                    'x ${world.center.dx.round()} y ${world.center.dy.round()}',
                    style: mono(10, color: AppColors.fg3)),
              if (!compact) SizedBox(width: S.s16),
              Text('Zoom tier: $tier', style: sans(10, color: AppColors.fg3)),
              if (!compact) ...[
                SizedBox(width: S.s16),
                Text('? Shortcuts', style: sans(10, color: AppColors.fg3)),
              ],
            ]),
          );
        },
      ),
    );
  }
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
