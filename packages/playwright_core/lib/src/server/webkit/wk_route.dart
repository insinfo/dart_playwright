import 'dart:convert';

import 'package:playwright_protocol/playwright_protocol.dart';

import '../core_route.dart';
import '../core_request.dart';
import 'wk_connection.dart';

/// Implementation of network interception for WebKit.
///
/// Requests paused by `Network.addInterception` arrive as
/// `Network.requestIntercepted` events and are answered with the
/// `Network.intercept*` family of commands on the page target.
class WkRoute implements CoreRoute {
  final WkPageProxySession session;
  final String requestId;
  final CoreRequest _request;

  /// Called when the handler declines the route with [fallback].
  @override
  void Function()? onFallback;

  /// [request] is the network manager's, so the route and the page's network
  /// events share one request, as upstream.
  WkRoute(this.session, this.requestId, this._request);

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
    // Without overrides, the cheap resume; with them, WebKit needs the whole
    // request restated. Note the headers are a plain object here, unlike
    // Chromium and Firefox, which take an array.
    if (url == null && method == null && headers == null && postData == null) {
      await _sendMayFail('Network.interceptContinue', {
        'requestId': requestId,
        'stage': 'request',
      });
      return;
    }
    await _sendMayFail('Network.interceptWithRequest', {
      'requestId': requestId,
      if (url != null) 'url': url,
      if (method != null) 'method': method,
      if (headers != null) 'headers': headers,
      if (postData != null) 'postData': base64Encode(postData),
    });
  }

  @override
  Future<void> fulfill(
      {int status = 200,
      Map<String, String>? headers,
      List<int>? bodyBytes}) async {
    // wkInterceptableRequest.ts: WebKit cannot fulfill with a redirect.
    if (300 <= status && status < 400) {
      throw PlaywrightException('Cannot fulfill with redirect status: $status');
    }
    // WebKit derives the response's content type from `mimeType`, so it
    // follows the header (the part before `;`); names go lower-cased, as
    // upstream sends them.
    final lowerCased = <String, String>{
      for (final entry in (headers ?? const <String, String>{}).entries)
        entry.key.toLowerCase(): entry.value,
    };
    final contentType = lowerCased['content-type'];
    await _sendMayFail('Network.interceptRequestWithResponse', {
      'requestId': requestId,
      'status': status,
      'statusText': httpStatusText(status),
      'mimeType': contentType?.split(';').first.trim() ?? 'text/plain',
      'headers': lowerCased,
      'base64Encoded': true,
      'content': base64Encode(bodyBytes ?? const <int>[]),
    });
  }

  @override
  Future<void> abort([String errorCode = 'failed']) async {
    await _sendMayFail('Network.interceptRequestWithError', {
      'requestId': requestId,
      'errorType': RouteErrorCodes.resolve(RouteErrorCodes.webkit, errorCode),
    });
  }

  /// wkInterceptableRequest.ts: route commands go out with `sendMayFail`.
  /// The request may already be gone (cancelled, or its page closed), and a
  /// handler that did not await this must not get an unhandled error.
  Future<void> _sendMayFail(String method, Map<String, dynamic> params) async {
    try {
      await session.sendToTarget(method, params);
    } catch (_) {}
  }
}
