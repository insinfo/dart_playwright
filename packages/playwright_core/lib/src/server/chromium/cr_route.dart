import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../core_route.dart';
import '../core_request.dart';

/// Implementation of network interception for Chromium.
class CrRoute implements CoreRoute {
  final dynamic session;
  final String fetchRequestId;
  final String url;
  final String method;
  final Map<String, String> headers;
  late final CoreRequest _request;

  /// Called when the handler declines the route with [fallback], so the page
  /// can hand it to the next matching handler.
  @override
  void Function()? onFallback;

  CrRoute(this.session, this.fetchRequestId, this.url,
      {this.method = 'GET',
      this.headers = const <String, String>{},
      String? postData,
      String resourceType = 'other',
      bool isNavigationRequest = false,
      dynamic frame}) {
    _request = BasicCoreRequest(
        url: url,
        method: method,
        headers: headers,
        postData: postData,
        postDataBuffer: postData == null ? null : utf8.encode(postData),
        resourceType: resourceType,
        isNavigationRequest: isNavigationRequest,
        frame: frame);
  }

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
    await _catchDisallowedErrors(() => session.send('Fetch.continueRequest', {
          'requestId': fetchRequestId,
          if (url != null) 'url': url,
          if (method != null) 'method': method,
          // CDP takes an array of {name, value}. `cookie` is stripped because
          // Chromium rejects it here (upstream does the same, crNetworkManager
          // .ts:727).
          if (headers != null)
            'headers': headers.entries
                .where((e) => e.key.toLowerCase() != 'cookie')
                .map((e) => {'name': e.key, 'value': e.value})
                .toList(),
          if (postData != null) 'postData': base64Encode(postData),
        }));
  }

  @override
  Future<void> fulfill(
      {int status = 200,
      Map<String, String>? headers,
      List<int>? bodyBytes}) async {
    final params = <String, dynamic>{
      'requestId': fetchRequestId,
      'responseCode': status,
    };
    if (headers != null) {
      params['responseHeaders'] = headers.entries
          .map((e) => {'name': e.key, 'value': e.value})
          .toList();
    }
    if (bodyBytes != null) {
      params['body'] = base64Encode(bodyBytes);
    }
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
