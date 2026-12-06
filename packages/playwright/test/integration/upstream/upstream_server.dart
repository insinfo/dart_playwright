import 'dart:async';
import 'dart:io';

/// The test server the upstream specs expect: static files from
/// `test/assets` (a copy of upstream's `tests/assets`), plus per-test routes.
///
/// Mirrors the parts of upstream's `utils/testserver` the ported specs use:
/// [PREFIX] is `http://localhost:<port>`, [CROSS_PROCESS_PREFIX] is
/// `http://127.0.0.1:<port>` (another origin, so another process in the
/// browsers that isolate sites) and [EMPTY_PAGE] is an empty document.
class UpstreamServer {
  final List<HttpServer> _servers;
  final int port;
  final Directory _assets;
  final Map<String, void Function(HttpRequest)> _routes = {};

  UpstreamServer._(this._servers, this.port, this._assets);

  // ignore: non_constant_identifier_names
  String get PREFIX => 'http://localhost:$port';

  // ignore: non_constant_identifier_names
  String get CROSS_PROCESS_PREFIX => 'http://127.0.0.1:$port';

  // ignore: non_constant_identifier_names
  String get EMPTY_PAGE => '$PREFIX/empty.html';

  static Future<UpstreamServer> start() async {
    final v4 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final servers = [v4];
    // `localhost` may resolve to ::1 first; listen there too, on the same
    // port, so PREFIX works whichever address the browser picks.
    try {
      servers.add(await HttpServer.bind(InternetAddress.loopbackIPv6, v4.port,
          v6Only: true));
    } catch (_) {}
    final server = UpstreamServer._(servers, v4.port, _findAssets());
    for (final s in servers) {
      // Dart's HttpServer sends `X-Frame-Options: SAMEORIGIN` by default,
      // which blocks the cross-origin iframe (CROSS_PROCESS_PREFIX); the
      // upstream Node server does not.
      s.defaultResponseHeaders.remove('x-frame-options', 'SAMEORIGIN');
      // Dart's HttpServer calls `setOption(tcpNoDelay)` on every accepted
      // socket outside any handler: on macOS a connection the browser
      // already closed fails it with EINVAL, and the OSError would escape to
      // the zone that called `listen`. A closed connection is not a failure.
      runZonedGuarded(() => s.listen(server._handle), (error, stack) {
        if (error is SocketException ||
            error is OSError ||
            error is HttpException) {
          return;
        }
        Zone.current.handleUncaughtError(error, stack);
      });
    }
    return server;
  }

  static Directory _findAssets() {
    for (final candidate in [
      'test/assets',
      'packages/playwright/test/assets',
    ]) {
      final dir = Directory(candidate);
      if (dir.existsSync()) return dir.absolute;
    }
    throw StateError('test/assets not found from ${Directory.current.path}');
  }

  /// Serves [path] with [handler] until [reset].
  void setRoute(String path, void Function(HttpRequest request) handler) {
    _routes[path] = handler;
  }

  /// Serves [content] as HTML at [path] until [reset].
  void setContent(String path, String content,
      {String contentType = 'text/html; charset=utf-8'}) {
    setRoute(path, (request) {
      request.response.headers.set('content-type', contentType);
      request.response.write(content);
      request.response.close();
    });
  }

  /// Drops the per-test routes.
  void reset() => _routes.clear();

  Future<void> stop() async {
    for (final s in _servers) {
      await s.close(force: true);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final route = _routes[path];
    if (route != null) {
      route(request);
      return;
    }
    final response = request.response;
    try {
      final relative =
          Uri.decodeComponent(path).replaceFirst(RegExp('^/+'), '');
      final file = File('${_assets.path}/$relative');
      if (relative.contains('..') || !file.existsSync()) {
        response.statusCode = HttpStatus.notFound;
        response.write('Not found: $path');
        return;
      }
      response.headers.set('content-type', _contentType(file.path));
      response.headers.set('cache-control', 'no-cache, no-store');
      response.add(await file.readAsBytes());
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      await response.close().catchError((_) {});
    }
  }

  static String _contentType(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'html' || 'htm' => 'text/html; charset=utf-8',
      'js' || 'mjs' => 'application/javascript; charset=utf-8',
      'css' => 'text/css; charset=utf-8',
      'json' => 'application/json; charset=utf-8',
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'svg' => 'image/svg+xml',
      'txt' => 'text/plain; charset=utf-8',
      _ => 'application/octet-stream',
    };
  }
}
