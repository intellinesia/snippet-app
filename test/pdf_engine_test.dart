import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show Pdfrx;
import 'package:snippet/desk/reader/preview_media.dart';

/// A one-page PDF, 595 by 842, with a dark box at the top left.
Uint8List _onePage() {
  const content = '0 0 0 rg 40 700 200 100 re f';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Contents 4 0 R /Resources << >> >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, o) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$o\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    out.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
      'startxref\n$xref\n%%EOF\n');
  return Uint8List.fromList(latin1.encode(out.toString()));
}

/// A blank page that needs a password.
final _locked = base64Decode(
    'JVBERi0xLjMKJeLjz9MKMSAwIG9iago8PAovUHJvZHVjZXIgPDhkYTljM2M2YjAwM2U3OWFhMGViMDhlMzNmMGQ0MjcyY2MzZmUxMzRiMDA2Y2M2MTgxZGEyNjEzMWNhZDZhMjE+Cj4+CmVuZG9iagoyIDAgb2JqCjw8Ci9UeXBlIC9QYWdlcwovQ291bnQgMQovS2lkcyBbIDQgMCBSIF0KPj4KZW5kb2JqCjMgMCBvYmoKPDwKL1R5cGUgL0NhdGFsb2cKL1BhZ2VzIDIgMCBSCj4+CmVuZG9iago0IDAgb2JqCjw8Ci9UeXBlIC9QYWdlCi9SZXNvdXJjZXMgPDwKPj4KL01lZGlhQm94IFsgMC4wIDAuMCA1OTUgODQyIF0KL1BhcmVudCAyIDAgUgo+PgplbmRvYmoKNSAwIG9iago8PAovViA0Ci9SIDQKL0xlbmd0aCAxMjgKL1AgNDI5NDk2NzI5MgovRmlsdGVyIC9TdGFuZGFyZAovTyA8MGRiNTg1NWZjNTMyNjU2OWU3NjU5MDZjYWY2NGU0NDI5YTRjMjBkNmU5OTZmZGVmOTYzZTliNTA4MGY5ZTA4Mz4KL1UgPGZhMTU0NmZmM2RmMjE1MGFiZjBhOTQxYWQzOTg3ODQ2MjhiZjRlNWU0ZTc1OGE0MTY0MDA0ZTU2ZmZmYTAxMDg+Ci9DRiA8PAovU3RkQ0YgPDwKL0F1dGhFdmVudCAvRG9jT3BlbgovQ0ZNIC9BRVNWMgovTGVuZ3RoIDE2Cj4+Cj4+Ci9TdG1GIC9TdGRDRgovU3RyRiAvU3RkQ0YKPj4KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAxNSAwMDAwMCBuIAowMDAwMDAwMTEzIDAwMDAwIG4gCjAwMDAwMDAxNzIgMDAwMDAgbiAKMDAwMDAwMDIyMSAwMDAwMCBuIAowMDAwMDAwMzE1IDAwMDAwIG4gCnRyYWlsZXIKPDwKL1NpemUgNgovUm9vdCAzIDAgUgovSW5mbyAxIDAgUgovSUQgWyA8MzQzMTM3MzMzMDMwNjUzMzYxMzIzMzYyNjY2NjMzMzk2MjY2NjQzNDY0Mzc2MTM5MzQzMTM0MzgzOTMxNjMzND4gPDM0MzEzNzMzMzAzMDY1MzM2MTMyMzM2MjY2NjYzMzM5NjI2NjY0MzQ2NDM3NjEzOTM0MzEzNDM4MzkzMTYzMzQ+IF0KL0VuY3J5cHQgNSAwIFIKPj4Kc3RhcnR4cmVmCjYyMgolJUVPRgo=');

/// Serves [files] by name, with range reads as the service's file and
/// artifact routes do, and counts what was asked.
Future<(HttpServer, List<String>)> _serve(Map<String, List<int>> files) async {
  final asked = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final body = files[req.uri.pathSegments.last];
    final range = req.headers.value(HttpHeaders.rangeHeader);
    asked.add('${req.method} ${range ?? 'all'}');
    final res = req.response;
    if (body == null) {
      res.statusCode = 404;
      return res.close();
    }
    res.headers.contentType = ContentType('application', 'pdf');
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    final m =
        range == null ? null : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (m == null) {
      res.contentLength = body.length;
      if (req.method != 'HEAD') res.add(body);
      return res.close();
    }
    final start = int.parse(m[1]!);
    final end = m[2]!.isEmpty
        ? body.length - 1
        : int.parse(m[2]!).clamp(0, body.length - 1);
    res.statusCode = 206;
    res.headers.set(
        HttpHeaders.contentRangeHeader, 'bytes $start-$end/${body.length}');
    res.contentLength = end - start + 1;
    if (req.method != 'HEAD') res.add(body.sublist(start, end + 1));
    await res.close();
  });
  return (server, asked);
}

/// The engine's library from a desktop build, where one has been made:
/// tests have no app bundle to load it from.
String? get _engine {
  final given = Platform.environment['PDFIUM_PATH'];
  if (given != null && File(given).existsSync()) return given;
  const built = 'build/native_assets/linux/libpdfium.so';
  return File(built).existsSync() ? File(built).absolute.path : null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final engine = _engine;
  final noEngine = engine == null ? 'no PDF engine library built here' : null;
  setUpAll(() {
    if (engine != null) Pdfrx.pdfiumModulePath = engine;
    // Real network calls to the local server, not the test's stand-in.
    HttpOverrides.global = null;
    tmp = Directory.systemTemp.createTempSync('pdf-engine');
    // The app's own place for caches, as Android gives it.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tmp.path);
  });

  test(
      'a preview sets the PDF engine up itself, before anything else opens '
      'a PDF', () async {
    // Whether or not the engine can load here, the preview gives it a place
    // to keep what it reads by ranges; without one it gave up at once.
    await pdfFirstPage(Uri.parse('http://127.0.0.1:9/none.pdf'), 100);
    expect(Pdfrx.cacheDirectoryPath, tmp.path);
  });

  test(
      'the real PDF engine draws a first page read over the network, '
      'with nothing opened before it',
      skip: noEngine, () async {
    final (server, asked) = await _serve({
      'deck.pdf': _onePage(),
      'locked.pdf': _locked,
      'junk.pdf': [1, 2, 3]
    });
    addTearDown(() => server.close(force: true));
    Uri at(String name) =>
        Uri.parse('http://127.0.0.1:${server.port}/a/s/p/1/$name');

    final page = await pdfFirstPage(at('deck.pdf'), 360);
    expect(page, isNotNull, reason: 'asked: $asked');
    expect(page!.width, 360);
    expect(page.height, (360 * 842 / 595).round());
    expect(asked, isNotEmpty);

    // Locked and broken ones give no page, so their tile keeps its icon.
    expect(await pdfFirstPage(at('locked.pdf'), 360), isNull);
    expect(await pdfFirstPage(at('junk.pdf'), 360), isNull);
    expect(await pdfFirstPage(at('missing.pdf'), 360), isNull);
  });

  test('the real PDF engine draws a file in the message box', skip: noEngine,
      () async {
    final f = File('${tmp.path}/brief.pdf')..writeAsBytesSync(_onePage());
    final page = await localPdfFirstPage(path: f.path, width: 252);
    expect(page, isNotNull);
    expect(await localPdfFirstPage(bytes: _onePage(), width: 252), isNotNull);
    expect(await localPdfFirstPage(bytes: _locked, width: 252), isNull);
  });
}
