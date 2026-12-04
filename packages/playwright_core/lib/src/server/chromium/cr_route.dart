import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../core_route.dart';
import '../core_request.dart';

/// Implementation of network interception for Chromium.
class CrRoute implements CoreRoute {
  final dynamic session;
  final String fetchRequestId;
  final CoreRequest _request;

  /// What `continue_` sent, which a restarted request is continued with
  /// again and whose headers a redirect carries on
  /// (crNetworkManager.ts#RouteImpl._alreadyContinuedParams).
  Map<String, dynamic>? alreadyContinuedParams;
  Map<String, String>? alreadyContinuedHeaders;

  /// Whether [fulfill] answered the request, so its body is never fetched
  /// again from the network (crNetworkManager.ts#RouteImpl._fulfilled).
  bool fulfilled = false;

  /// Called when the handler declines the route with [fallback], so the page
  /// can hand it to the next matching handler.
  @override
  void Function()? onFallback;

  /// [request] is the network manager's, so the route and the page's network
  /// events share one request, as upstream.
  CrRoute(this.session, this.fetchRequestId, this._request);

  @override
  CoreRequest get request => _request;

  @override
  Future<void> fallback() async {
    final next = onFallback;
    onFallback = null;
    if (next != null) next();
  }

  @override
  Future<void> continue_({
    String? url,
    String? method,
    Map<String, String>? headers,
    List<int>? postData,
  }) async {
    // CDP takes an array of {name, value}. `cookie` is stripped because
    // Chromium would let it override the cookie store (upstream does the
    // same, crNetworkManager.ts#removeCookieHeader).
    final params = <String, dynamic>{
      'requestId': fetchRequestId,
      if (url != null) 'url': url,
      if (method != null) 'method': method,
      if (headers != null)
        'headers': headers.entries
            .where((e) => e.key.toLowerCase() != 'cookie')
            .map((e) => {'name': e.key, 'value': e.value})
            .toList(),
      if (postData != null) 'postData': base64Encode(postData),
    };
    alreadyContinuedParams = params;
    alreadyContinuedHeaders = headers;
    await _catchDisallowedErrors(
        () => session.send('Fetch.continueRequest', params));
  }

  @override
  Future<void> fulfill(
      {int status = 200,
      Map<String, String>? headers,
      List<int>? bodyBytes}) async {
    final params = <String, dynamic>{
      'requestId': fetchRequestId,
      'responseCode': status,
      'responsePhrase': httpStatusText(status),
    };
    if (headers != null) {
      // crNetworkManager.ts#splitSetCookieHeader: several cookies travel as
      // one newline-joined value, and CDP wants one header per cookie.
      params['responseHeaders'] = [
        for (final e in headers.entries)
          if (e.key.toLowerCase() == 'set-cookie')
            for (final value in e.value.split('\n'))
              {'name': e.key, 'value': value}
          else
            {'name': e.key, 'value': e.value},
      ];
    }
    if (bodyBytes != null) {
      params['body'] = base64Encode(bodyBytes);
    }
    fulfilled = true;
    await _catchDisallowedErrors(
        () => session.send('Fetch.fulfillRequest', params));
  }

  @override
  Future<void> abort([String errorCode = 'failed']) async {
    // An unknown code is the caller's fault: it fails before the command,
    // outside what the protocol may be forgiven for (upstream asserts first).
    final errorReason =
        RouteErrorCodes.resolve(RouteErrorCodes.chromium, errorCode);
    await _catchDisallowedErrors(() => session.send('Fetch.failRequest', {
          'requestId': fetchRequestId,
          'errorReason': errorReason,
        }));
  }
}

/// crNetworkManager.ts#catchDisallowedErrors: the protocol fails a route
/// command when the request was already cancelled or the page closed (its
/// session detached: "Session with given id not found"). Upstream tolerates
/// those and propagates only the errors that are the caller's fault.
///
/// Route handlers often do not await `fulfill`/`continue`/`abort`, so an
/// error here that escapes lands as an unhandled error in whatever zone the
/// handler ran in - a test that already moved on and closed the page fails
/// with no stack.
Future<void> _catchDisallowedErrors(Future<dynamic> Function() command) async {
  try {
    await command();
  } catch (error) {
    if (error is ProtocolException &&
        (error.message.contains('Invalid http status code or phrase') ||
            error.message.contains('Unsafe header'))) {
      rethrow;
    }
  }
}
