import 'dart:io';

import 'package:http/http.dart' as http;

import 'plain_error.dart';

/// Every request address carries the access token, and network errors quote the
/// address. This takes it out before an error can be stored or shown.
class ScrubbedClient extends http.BaseClient {
  ScrubbedClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      final r = await _inner.send(request);
      return http.StreamedResponse(
        r.stream.handleError(
            (Object e, StackTrace s) => Error.throwWithStackTrace(_scrub(e), s)),
        r.statusCode,
        contentLength: r.contentLength,
        request: r.request,
        headers: r.headers,
        isRedirect: r.isRedirect,
        persistentConnection: r.persistentConnection,
        reasonPhrase: r.reasonPhrase,
      );
    } catch (e, s) {
      Error.throwWithStackTrace(_scrub(e), s);
    }
  }

  @override
  void close() => _inner.close();
}

Object _scrub(Object e) => switch (e) {
      // http's own socket error is both kinds; callers test for either.
      SocketException() => SocketException(redactToken(e.message),
          osError: e.osError, address: e.address, port: e.port),
      http.ClientException() =>
        http.ClientException(redactToken(e.message), _bare(e.uri)),
      HttpException() =>
        HttpException(redactToken(e.message), uri: _bare(e.uri)),
      _ => e,
    };

Uri? _bare(Uri? uri) => uri == null
    ? null
    : Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: uri.path);
