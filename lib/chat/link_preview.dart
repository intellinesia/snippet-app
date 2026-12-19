import 'dart:convert';
import 'dart:typed_data';

import '../api.dart';

/// A link's preview, fetched once by the machine and kept there: the title,
/// a short summary, the site's name and a small copy of its picture. Empty
/// fields mean the site gave nothing usable, so the card shows the domain.
class LinkPreviewData {
  const LinkPreviewData({
    this.title = '',
    this.snippet = '',
    this.site = '',
    this.image,
    this.imageWidth = 0,
    this.imageHeight = 0,
  });

  final String title;
  final String snippet;
  final String site;
  final Uint8List? image;
  final int imageWidth;
  final int imageHeight;

  bool get isEmpty =>
      title.trim().isEmpty && snippet.trim().isEmpty && image == null;

  static LinkPreviewData fromJson(Map<String, dynamic> j) {
    Uint8List? image;
    final b64 = '${j['image'] ?? ''}';
    if (b64.isNotEmpty) {
      try {
        image = base64Decode(b64);
      } catch (_) {}
    }
    int n(Object? v) => v is num ? v.toInt() : 0;
    return LinkPreviewData(
      title: '${j['title'] ?? ''}'.trim(),
      snippet: '${j['description'] ?? ''}'.trim(),
      site: '${j['site'] ?? ''}'.trim(),
      image: image,
      imageWidth: n(j['image_width']),
      imageHeight: n(j['image_height']),
    );
  }
}

typedef LinkPreviewLoader = Future<LinkPreviewData?> Function(Uri uri);

/// The machine the chat is talking to; previews come from it. Set by the
/// shell whenever the machine changes.
DaemonClient? linkPreviewClient;

/// Previews already asked for this run, by machine and link, so a chat that
/// rebuilds or scrolls back never asks twice.
final Map<String, Future<LinkPreviewData?>> _asked = {};

/// Resolves a link's kept preview. Tests may replace it.
LinkPreviewLoader? linkPreviewLoader = (uri) {
  final client = linkPreviewClient;
  if (client == null) return Future.value(null);
  final key = '${client.baseUrl} $uri';
  return _asked.putIfAbsent(key, () async {
    try {
      final j = await client.linkPreview(uri.toString());
      return j == null ? null : LinkPreviewData.fromJson(j);
    } catch (_) {
      _asked.remove(key);
      return null;
    }
  });
};
