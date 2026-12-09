/// Semantic zoom tiers for the canvas. The scale is the viewport scale where
/// 1.0 is 100%.
enum CanvasZoomTier { orient, navigate, inspect, detail }

CanvasZoomTier canvasZoomTier(double scale) {
  if (scale >= 1.41) return CanvasZoomTier.detail;
  if (scale >= 0.80) return CanvasZoomTier.inspect;
  if (scale >= 0.46) return CanvasZoomTier.navigate;
  return CanvasZoomTier.orient;
}

String canvasZoomTierName(CanvasZoomTier tier) => switch (tier) {
      CanvasZoomTier.orient => 'Orient',
      CanvasZoomTier.navigate => 'Navigate',
      CanvasZoomTier.inspect => 'Inspect',
      CanvasZoomTier.detail => 'Detail',
    };

String canvasZoomTierSummary(CanvasZoomTier tier) => switch (tier) {
      CanvasZoomTier.orient =>
        'Frame miniatures, titles and the map dominate orientation.',
      CanvasZoomTier.navigate =>
        'Titles, dimensions, pins and the viewport stay visible.',
      CanvasZoomTier.inspect =>
        'Server-rendered content is primary; pins remain actionable.',
      CanvasZoomTier.detail =>
        'Element selection, pin threads and pixel-level audit.',
    };
