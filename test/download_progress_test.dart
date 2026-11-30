import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';

void main() {
  test('downloads ask for no compression so progress has a total', () async {
    // The test binding answers every request with 400; this needs a real socket.
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final body = List<int>.filled(200000, 65);
    String? asked;
    server.listen((req) async {
      asked = req.headers.value(HttpHeaders.acceptEncodingHeader);
      // Like the daemon: compress when the client allows it, which drops the length.
      if ((asked ?? '').contains('gzip')) {
        req.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.response.add(gzip.encode(body));
      } else {
        req.response.contentLength = body.length;
        req.response.add(body);
      }
      await req.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('dl');
    try {
      final client = DaemonClient('http://127.0.0.1:${server.port}', 'tok');
      final totals = <int?>[];
      final out = await client.downloadToFile('/x', File('${dir.path}/x'),
          onProgress: (_, total) => totals.add(total));
      expect(asked, 'identity');
      expect(totals, isNotEmpty);
      expect(totals.every((t) => t == body.length), isTrue);
      expect(await out.length(), body.length);
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test('a dropped download resumes from the last byte', () async {
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final body = List<int>.generate(300000, (i) => i % 251);
    final ranges = <String?>[];
    server.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      if (range == null) {
        // Promise the whole file, send part of it, then drop the socket the
        // way a frozen app's connection dies.
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.add('HTTP/1.1 200 OK\r\ncontent-length: ${body.length}\r\n\r\n'
            .codeUnits);
        socket.add(body.sublist(0, 120000));
        await socket.flush();
        socket.destroy();
        return;
      }
      final start = int.parse(range.substring(6, range.indexOf('-')));
      req.response
        ..statusCode = HttpStatus.partialContent
        ..headers.set(HttpHeaders.contentRangeHeader,
            'bytes $start-${body.length - 1}/${body.length}')
        ..contentLength = body.length - start
        ..add(body.sublist(start));
      await req.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('dl');
    try {
      final client = DaemonClient('http://127.0.0.1:${server.port}', 'tok');
      final out = await client.downloadToFile('/x', File('${dir.path}/x'));
      expect(ranges.length, 2);
      expect(ranges.last, startsWith('bytes='));
      expect(ranges.last, isNot('bytes=0-'));
      expect(await out.readAsBytes(), body);
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });
}
