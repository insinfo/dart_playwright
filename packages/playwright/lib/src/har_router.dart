import 'package:playwright_core/src/server/har_backend.dart';

import 'route.dart';

/// Replays a recorded HAR as a route handler. Port of upstream's
/// `harRouter.ts`, shared by `BrowserContext.routeFromHAR` and (once it is
/// wired) `Page.routeFromHAR`: both install [handle] with their own `route`.
///
/// A request the HAR has an entry for is fulfilled from it; one it has not
/// is aborted, or — with `notFound: 'fallback'` — handed to the next handler
/// and, when none is left, to the network.
class HarRouter {
  final HarBackend _backend;
  final String _notFound;

  /// The URL filter the handler is installed with: a glob [String] or a
  /// [RegExp], `**/*` when none was given.
  final Object urlMatch;

  HarRouter._(this._backend, this._notFound, this.urlMatch);

  /// Opens [har] (a `.har` or a `.zip` holding one).
  ///
  /// [notFound] is `abort` (the default) or `fallback`; [url] limits the
  /// requests the HAR answers.
  static Future<HarRouter> open(String har,
      {String notFound = 'abort', Object? url}) async {
    if (notFound != 'abort' && notFound != 'fallback') {
      throw ArgumentError.value(
          notFound, 'notFound', 'Expected "abort" or "fallback"');
    }
    final backend = await HarBackend.open(har);
    return HarRouter._(backend, notFound, url ?? '**/*');
  }

  /// Installs [handle] through [route] — `context.route` or `page.route`.
  Future<void> install(
          Future<void> Function(Object url, void Function(Route) handler)
              route) =>
      route(urlMatch, (r) => handle(r));

  /// Answers [route] from the HAR.
  Future<void> handle(Route route) async {
    final request = route.request();
    final headers = [
      for (final h in await request.headersArray())
        (name: h.name, value: h.value)
    ];
    var response = await _backend.lookup(
      url: request.url(),
      method: request.method(),
      headers: headers,
      postData: request.postDataBuffer(),
      isNavigationRequest: request.isNavigationRequest(),
    );

    if (response.action == 'redirect') {
      final engine = route is RouteImpl ? route.engineName : null;
      if (engine == 'chromium') {
        // Upstream restarts the navigation at the final URL. Answering with
        // a redirect to it gets the same document URL without abandoning the
        // navigation the caller is waiting on; Chromium then asks for the
        // final URL, which the HAR answers like any other request.
        await route
            .fulfill(status: 302, headers: {'location': response.redirectURL!});
        return;
      }
      // Firefox lets the request that follows a fulfilled redirect skip
      // interception, and WebKit does not follow one at all, so there the
      // final document is served under the URL that was asked for: the
      // content is the recorded one, the document URL is not.
      response = await _backend.lookup(
        url: response.redirectURL!,
        method: 'GET',
        headers: headers,
        isNavigationRequest: false,
      );
    }

    if (response.action == 'fulfill') {
      // A status of -1 is a request that was cancelled or stalled when the
      // HAR was recorded; upstream stalls it here too.
      if (response.status == -1) return;
      // route.fulfill takes one value per name, so repeated set-cookie
      // headers are joined with newlines, as upstream does.
      final headers = <String, String>{};
      for (final header in response.headers!) {
        if (header.name.toLowerCase() != 'set-cookie') {
          headers[header.name] = header.value;
        } else {
          final existing = headers['set-cookie'];
          headers['set-cookie'] =
              existing == null ? header.value : '$existing\n${header.value}';
        }
      }
      await route.fulfill(
          status: response.status!, headers: headers, bodyBytes: response.body);
      return;
    }

    // `error` is reported upstream through the debug log and then treated
    // like a missing entry; there is no such log here.
    if (_notFound == 'abort') {
      await route.abort();
      return;
    }
    await route.fallback();
  }
}
