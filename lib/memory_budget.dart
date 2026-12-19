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
}
