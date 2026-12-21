import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../platform.dart';

/// Grows a small phone control's touch area to [kPhoneTarget] without moving
/// anything. It needs a [HitPadScope] above it, because a parent ignores
/// touches outside its own box. Desktop is unchanged.
class HitPad extends StatelessWidget {
  const HitPad({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      kMobile ? _HitPad(_PadScope.maybeOf(context), child: child) : child;
}

/// Hands touches that land just outside a [HitPad] to it. Put one around a
/// whole surface: a chat, the composer, an overlay.
class HitPadScope extends StatefulWidget {
  const HitPadScope({super.key, required this.child});
  final Widget child;

  @override
  State<HitPadScope> createState() => _HitPadScopeState();
}

class _HitPadScopeState extends State<HitPadScope> {
  final Set<_RenderHitPad> _pads = {};

  @override
  Widget build(BuildContext context) => _PadScope(
      pads: _pads, child: _HitScope(pads: _pads, child: widget.child));
}

class _PadScope extends InheritedWidget {
  const _PadScope({required this.pads, required super.child});
  final Set<_RenderHitPad> pads;

  static Set<_RenderHitPad>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PadScope>()?.pads;

  @override
  bool updateShouldNotify(_PadScope old) => old.pads != pads;
}

class _HitScope extends SingleChildRenderObjectWidget {
  const _HitScope({required this.pads, super.child});
  final Set<_RenderHitPad> pads;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHitScope(pads);
}

class _RenderHitScope extends RenderProxyBox {
  _RenderHitScope(this.pads);
  final Set<_RenderHitPad> pads;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    _RenderHitPad? best;
    var near = double.infinity;
    for (final pad in pads) {
      if (!pad.attached || !pad.hasSize || !pad.reachableFrom(this)) continue;
      final at = pad.globalToLocal(localToGlobal(position));
      // On a control itself, the ordinary hit test is right.
      if (pad.size.contains(at)) {
        best = null;
        break;
      }
      final d = (at - pad.size.center(Offset.zero)).distance;
      if (pad.reach.contains(at) && d < near) {
        best = pad;
        near = d;
      }
    }
    // First into the result wins the tap over anything underneath.
    best?.hitFromOutside(result);
    return super.hitTest(result, position: position) || best != null;
  }
}

class _HitPad extends SingleChildRenderObjectWidget {
  const _HitPad(this.pads, {super.child});
  final Set<_RenderHitPad>? pads;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitPad(pads);

  @override
  void updateRenderObject(BuildContext context, _RenderHitPad renderObject) =>
      renderObject.pads = pads;
}

class _RenderHitPad extends RenderProxyBox {
  _RenderHitPad(this._pads);

  Set<_RenderHitPad>? _pads;
  set pads(Set<_RenderHitPad>? v) {
    if (v == _pads) return;
    if (attached) _pads?.remove(this);
    _pads = v;
    if (attached) _pads?.add(this);
    markNeedsSemanticsUpdate();
  }

  Rect get reach => Rect.fromCenter(
      center: size.center(Offset.zero),
      width: math.max(size.width, kPhoneTarget),
      height: math.max(size.height, kPhoneTarget));

  /// False while scrolled out of a list or covered by an offstage parent.
  bool reachableFrom(RenderObject scope) {
    final centre = localToGlobal(size.center(Offset.zero));
    for (RenderObject? r = parent; r != null && r != scope; r = r.parent) {
      if (r is RenderOffstage && r.offstage) return false;
      if (r is RenderIgnorePointer && r.ignoring) return false;
      if (r is RenderViewportBase &&
          !(Offset.zero & r.size).contains(r.globalToLocal(centre))) {
        return false;
      }
    }
    return true;
  }

  void hitFromOutside(BoxHitTestResult result) {
    final centre = size.center(Offset.zero);
    result.addWithRawTransform(
      transform: Matrix4.tryInvert(getTransformTo(null)),
      position: localToGlobal(centre),
      hitTest: (r, _) => hitTest(r, position: centre),
    );
  }

  @override
  Rect get semanticBounds => _pads == null ? super.semanticBounds : reach;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (_pads == null) return;
    // Its own node, so a screen reader sees the same area as a finger.
    config.isSemanticBoundary = true;
    config.isMergingSemanticsOfDescendants = true;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pads?.add(this);
  }

  @override
  void detach() {
    _pads?.remove(this);
    super.detach();
  }
}
