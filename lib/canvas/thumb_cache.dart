import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

/// Decoded thumbnail scales. Those under [kCanvasMinFetchScale] are decoded
/// down from a larger PNG and never requested from the daemon.
const List<double> kCanvasThumbScales = <double>[
  0.0625,
  0.125,
  0.25,
  0.5,
  1.0,
  2.0,
];

/// Smallest scale requested from `/canvas/frames/{id}/thumb.png?scale=`.
const double kCanvasMinFetchScale = 0.25;

/// Miniature kept per frame so zooming out never finds it blank.
const double kCanvasMiniScale = 0.125;

/// Chooses the appropriate thumbnail scale bucket for the current [zoom] and [devicePixelRatio].
double pickThumbScaleBucket(double zoom, {double devicePixelRatio = 1.0}) {
  final effective = zoom * devicePixelRatio;
  if (effective <= 0.15) return 0.125;
  if (effective <= 0.30) return 0.25;
  if (effective <= 0.65) return 0.5;
  if (effective <= 1.35) return 1.0;
  return 2.0;
}

/// Largest scale up to [wanted] at which frames covering [worldArea] fit in
/// [budgetBytes], so visible frames never evict each other.
double fitThumbScale(double wanted, double worldArea, int budgetBytes) {
  for (final scale in kCanvasThumbScales.reversed) {
    if (scale <= wanted && worldArea * scale * scale * 4 <= budgetBytes) {
      return scale;
    }
  }
  return kCanvasThumbScales.first;
}

/// Cache key identifying a frame thumbnail by content (revision and theme) and scale.
class ThumbCacheKey {
  const ThumbCacheKey({
    required this.frameId,
    required this.rev,
    required this.scale,
    this.theme = '',
  });

  final String frameId;
  final int rev;
  final double scale;

  /// Theme token identity: a theme edit restyles frames without moving [rev].
  final String theme;

  bool sameContent(ThumbCacheKey other) =>
      other.frameId == frameId && other.rev == rev && other.theme == theme;

  @override
  bool operator ==(Object other) =>
      other is ThumbCacheKey &&
      other.frameId == frameId &&
      other.rev == rev &&
      other.scale == scale &&
      other.theme == theme;

  @override
  int get hashCode => Object.hash(frameId, rev, scale, theme);

  @override
  String toString() => 'ThumbCacheKey($frameId@$rev@${scale}x)';
}

class _CacheEntry<T> {
  _CacheEntry(this.value, this.bytes);
  final T value;
  final int bytes;
}

/// Byte-budgeted LRU cache for decoded frame thumbnails.
class ThumbLruCache<T> {
  ThumbLruCache({
    required this.maxBytes,
    this.onEvict,
  }) : assert(maxBytes > 0);

  static const int desktopBudgetBytes = 80 * 1024 * 1024;
  static const int phoneBudgetBytes = 40 * 1024 * 1024;

  final int maxBytes;

  /// What the frames on screen may use; the rest stays with miniatures.
  int get visibleBudgetBytes => maxBytes * 3 ~/ 4;

  static bool _isSmall(ThumbCacheKey key) => key.scale <= kCanvasMinFetchScale;

  final void Function(ThumbCacheKey key, T value)? onEvict;

  final LinkedHashMap<ThumbCacheKey, _CacheEntry<T>> _entries =
      LinkedHashMap<ThumbCacheKey, _CacheEntry<T>>();
  final Map<String, Set<ThumbCacheKey>> _keysByFrame =
      <String, Set<ThumbCacheKey>>{};

  int _currentBytes = 0;
  int _smallBytes = 0;
  int _evictionCount = 0;

  int get currentBytes => _currentBytes;
  int get length => _entries.length;
  int get evictionCount => _evictionCount;

  bool containsKey(ThumbCacheKey key) => _entries.containsKey(key);

  /// Whether any scale of [key]'s exact content is cached.
  bool hasContent(ThumbCacheKey key) =>
      _keysByFrame[key.frameId]?.any(key.sameContent) ?? false;

  /// Fetches [key] and marks it most-recently used.
  T? get(ThumbCacheKey key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry;
    return entry.value;
  }

  /// Peeks without altering LRU order.
  T? peek(ThumbCacheKey key) => _entries[key]?.value;

  /// Inserts or replaces [key] with [bytes] footprint, evicting LRU entries over budget.
  void put(ThumbCacheKey key, T value, int bytes) {
    final safeBytes = bytes < 0 ? 0 : bytes;
    final existing = _entries.remove(key);
    if (existing != null) {
      _forgetBytes(key, existing.bytes);
      if (!identical(existing.value, value)) {
        onEvict?.call(key, existing.value);
      }
    }

    // Drop oversized items before evicting so a single huge image cannot wipe the cache.
    if (safeBytes > maxBytes) {
      _removeFrameKey(key);
      onEvict?.call(key, value);
      return;
    }

    while (_entries.isNotEmpty && _currentBytes + safeBytes > maxBytes) {
      final oldestKey = _nextVictim();
      final removed = _entries.remove(oldestKey)!;
      _removeFrameKey(oldestKey);
      _forgetBytes(oldestKey, removed.bytes);
      _evictionCount++;
      onEvict?.call(oldestKey, removed.value);
    }

    _entries[key] = _CacheEntry<T>(value, safeBytes);
    (_keysByFrame[key.frameId] ??= <ThumbCacheKey>{}).add(key);
    _currentBytes += safeBytes;
    if (_isSmall(key)) _smallBytes += safeBytes;
  }

  void _forgetBytes(ThumbCacheKey key, int bytes) {
    _currentBytes -= bytes;
    if (_isSmall(key)) _smallBytes -= bytes;
  }

  /// Oldest entry, sparing miniatures while they stay within their share.
  ThumbCacheKey _nextVictim() {
    if (_smallBytes <= maxBytes - visibleBudgetBytes) {
      for (final key in _entries.keys) {
        if (!_isSmall(key)) return key;
      }
    }
    return _entries.keys.first;
  }

  void _removeFrameKey(ThumbCacheKey key) {
    final set = _keysByFrame[key.frameId];
    if (set == null) return;
    set.remove(key);
    if (set.isEmpty) {
      _keysByFrame.remove(key.frameId);
    }
  }

  /// Closest cached scale of this exact content. [allowOlder] also accepts the
  /// frame's previous render, to hold the picture while its update loads.
  T? bestAvailable(
    String frameId, {
    required int rev,
    required double preferredScale,
    String theme = '',
    bool allowOlder = false,
  }) {
    final wanted = ThumbCacheKey(
        frameId: frameId, rev: rev, scale: preferredScale, theme: theme);
    final exact = get(wanted);
    if (exact != null) return exact;

    final frameKeys = _keysByFrame[frameId];
    if (frameKeys == null || frameKeys.isEmpty) return null;

    ThumbCacheKey? bestKey;
    for (final key in frameKeys) {
      if (!key.sameContent(wanted) && (!allowOlder || key.rev > rev)) continue;
      if (bestKey == null || _isBetterFallback(key, bestKey, wanted)) {
        bestKey = key;
      }
    }
    // Marks it used, so a frame on screen is never the next one evicted.
    return bestKey != null ? get(bestKey) : null;
  }

  static bool _isBetterFallback(
    ThumbCacheKey candidate,
    ThumbCacheKey current,
    ThumbCacheKey wanted,
  ) {
    final candExact = candidate.sameContent(wanted);
    if (candExact != current.sameContent(wanted)) return candExact;
    if (!candExact && candidate.rev != current.rev) {
      return candidate.rev > current.rev;
    }
    final candDiff = (candidate.scale - wanted.scale).abs();
    final currDiff = (current.scale - wanted.scale).abs();
    if ((candDiff - currDiff).abs() > 1e-6) return candDiff < currDiff;
    return candidate.scale > current.scale;
  }

  /// Smallest cached scale of the same content at or above [key]'s scale.
  ThumbCacheKey? sourceFor(ThumbCacheKey key) {
    ThumbCacheKey? best;
    for (final k in _keysByFrame[key.frameId] ?? const <ThumbCacheKey>{}) {
      if (!k.sameContent(key) || k.scale < key.scale) continue;
      if (best == null || k.scale < best.scale) best = k;
    }
    return best;
  }

  /// Removes renders of [keep]'s frame that show any other content.
  void dropOtherContent(ThumbCacheKey keep) {
    final frameId = keep.frameId;
    final frameKeys = _keysByFrame[frameId];
    if (frameKeys == null) return;
    final toRemove = <ThumbCacheKey>[
      for (final k in frameKeys)
        if (!k.sameContent(keep)) k,
    ];
    for (final key in toRemove) {
      final removed = _entries.remove(key);
      _removeFrameKey(key);
      if (removed != null) {
        _forgetBytes(key, removed.bytes);
        onEvict?.call(key, removed.value);
      }
    }
  }

  void clear() {
    final items = _entries.entries.toList(growable: false);
    _entries.clear();
    _keysByFrame.clear();
    _currentBytes = 0;
    _smallBytes = 0;
    for (final item in items) {
      onEvict?.call(item.key, item.value.value);
    }
  }
}

/// Downloaded thumbnail PNGs, kept in memory across canvas opens. A revision
/// plus theme never changes its pixels, so a hit needs no revalidation.
class CanvasPngCache {
  CanvasPngCache({required int maxBytes})
      : _pngs = ThumbLruCache<Uint8List>(maxBytes: maxBytes);

  static const int desktopBudgetBytes = 48 * 1024 * 1024;
  static const int phoneBudgetBytes = 16 * 1024 * 1024;

  static final Expando<CanvasPngCache> _byOwner = Expando<CanvasPngCache>();

  /// The cache that lives as long as [owner], the daemon connection.
  static CanvasPngCache of(Object owner, {required int maxBytes}) =>
      _byOwner[owner] ??= CanvasPngCache(maxBytes: maxBytes);

  final ThumbLruCache<Uint8List> _pngs;
  final Map<String, int> _latestRev = <String, int>{};

  int get currentBytes => _pngs.currentBytes;

  /// A canvas whose revision went backwards was recreated: its numbers now
  /// name different content. Returns true when that emptied the cache.
  bool noteRev(String canvasId, int rev) {
    final recreated = rev < (_latestRev[canvasId] ?? 0);
    if (recreated) _pngs.clear();
    _latestRev[canvasId] = rev;
    return recreated;
  }

  static ThumbCacheKey _scoped(String canvasId, ThumbCacheKey key) =>
      ThumbCacheKey(
        frameId: '$canvasId/${key.frameId}',
        rev: key.rev,
        scale: key.scale,
        theme: key.theme,
      );

  /// PNG able to serve [key] and the scale it was rendered at.
  ({Uint8List png, double scale})? lookup(String canvasId, ThumbCacheKey key) {
    final source = _pngs.sourceFor(_scoped(canvasId, key));
    if (source == null) return null;
    return (png: _pngs.get(source)!, scale: source.scale);
  }

  void put(String canvasId, ThumbCacheKey key, Uint8List png) =>
      _pngs.put(_scoped(canvasId, key), png, math.max(1, png.length));
}
