import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io' show Platform;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

import 'platform.dart';

/// Decoded images kept after they leave the screen, on desktop. Flutter's
/// default is 100 MB and 1000 images, which a desktop app sitting in the
/// menu bar holds on to for no benefit; images on screen are never evicted.
const int kDesktopImageCacheBytes = 32 << 20;
const int kDesktopImageCacheCount = 200;

/// Caps the image cache on desktop. Phones keep Flutter's defaults, since
/// iOS and Android already trim the cache on memory warnings.
void applyMemoryBudget({bool? mobile, ImageCache? cache}) {
  if (mobile ?? kMobile) return;
  final c = cache ?? PaintingBinding.instance.imageCache;
  c.maximumSizeBytes = kDesktopImageCacheBytes;
  c.maximumSize = kDesktopImageCacheCount;
}

/// Drops cached images once the desktop window is hidden (closed to the menu
/// bar or minimized). Whatever comes back on screen decodes again.
void trimMemoryForLifecycle(AppLifecycleState state,
    {bool? mobile, ImageCache? cache}) {
  if (mobile ?? kMobile) return;
  if (state != AppLifecycleState.hidden && state != AppLifecycleState.paused) {
    return;
  }
  final c = cache ?? PaintingBinding.instance.imageCache;
  c.clear();
  c.clearLiveImages();
  // The decoded pixels are released over the next frames; give the allocator
  // back what they freed once that has happened.
  scheduleMemoryRelief();
}

Timer? _reliefTimer;

/// Returns freed heap pages to the system a few seconds from now, once.
/// Repeated calls inside that window share one relief.
void scheduleMemoryRelief({Duration after = const Duration(seconds: 3)}) {
  if (kMobile || _reliefTimer?.isActive == true) return;
  _reliefTimer = Timer(after, releaseFreedMemory);
}

typedef _ZoneReliefC = ffi.Size Function(ffi.Pointer<ffi.Void>, ffi.Size);
typedef _ZoneRelief = int Function(ffi.Pointer<ffi.Void>, int);
typedef _TrimC = ffi.Int32 Function(ffi.Size);
typedef _Trim = int Function(int);

_ZoneRelief? _zoneRelief;
_Trim? _trim;
bool _reliefLooked = false;

/// Asks the C allocator to hand freed pages back to the system: what the app
/// let go of stops counting toward its memory in Activity Monitor or `top`.
/// macOS: `malloc_zone_pressure_relief`; Linux: `malloc_trim`. A no-op
/// elsewhere or when the call is missing. Returns bytes released where the
/// platform reports it, else 0.
int releaseFreedMemory() {
  if (kMobile) return 0;
  try {
    if (!_reliefLooked) {
      _reliefLooked = true;
      final lib = ffi.DynamicLibrary.process();
      if (Platform.isMacOS && lib.providesSymbol('malloc_zone_pressure_relief')) {
        _zoneRelief = lib.lookupFunction<_ZoneReliefC, _ZoneRelief>(
            'malloc_zone_pressure_relief');
      } else if (Platform.isLinux && lib.providesSymbol('malloc_trim')) {
        _trim = lib.lookupFunction<_TrimC, _Trim>('malloc_trim');
      }
    }
    if (_zoneRelief != null) return _zoneRelief!(ffi.nullptr, 0);
    _trim?.call(0);
  } catch (_) {}
  return 0;
}
