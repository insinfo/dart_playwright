import 'dart:convert';

import 'package:playwright_core/playwright_core.dart';
import 'package:playwright_core/src/server/core_browser.dart'
    show BrowserContextStorage;
import 'package:playwright_core/src/server/core_page.dart' show CoreWorker;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, ProtocolException;
import 'frame.dart';
import 'page.dart';
import 'worker.dart';

/// One header, as it appeared on the wire.
typedef HeaderEntry = ({String name, String value});

/// Network timings for a request, in milliseconds.
///
/// `startTime` is milliseconds since the epoch; the rest are relative to it,
/// and `-1` means the engine does not measure that phase. Firefox and WebKit
/// report less than Chromium here, and `-1` says so rather than inventing a
/// number.
typedef ResourceTiming = ({
  double startTime,
  double domainLookupStart,
  double domainLookupEnd,
  double connectStart,
  double secureConnectionStart,
  double connectEnd,
  double requestStart,
  double responseStart,
});

/// Byte counts for a request/response pair. What the engine does not
/// measure is computed from the headers, as upstream does.
typedef ResourceSizes = ({
  int requestBodySize,
  int requestHeadersSize,
  int responseBodySize,
  int responseHeadersSize,
  int transferSize,
});

/// The TLS certificate a secure response was served with. WebKit does not
/// report the issuer.
typedef SecurityDetails = ({
  String? protocol,
  String? subjectName,
  String? issuer,
  double? validFrom,
  double? validTo,
});

/// The address a response came from.
typedef RemoteAddr = ({String ipAddress, int port});

List<HeaderEntry> _toHeadersArray(Map<String, String> headers) =>
    headers.entries.map((e) => (name: e.key, value: e.value)).toList();

/// client/network.ts#RawHeaders.headers: lower-cased names, a repeated
/// header's values joined with `, ` (with a newline for `set-cookie`).
Map<String, String> _headersObject(List<HeaderEntry> headers) {
  final grouped = <String, List<String>>{};
  for (final header in headers) {
    (grouped[header.name.toLowerCase()] ??= []).add(header.value);
  }
  return {
    for (final MapEntry(:key, :value) in grouped.entries)
      key: value.join(key == 'set-cookie' ? '\n' : ', '),
  };
}

/// Represents a network request made by a page.
abstract class Request {
  /// URL of the request.
  String url();

  /// HTTP method of the request (GET, POST, etc).
  String method();

  /// Headers as the engine first reported them.
  ///
  /// Prefer [allHeaders]: these are the provisional headers, taken before the
  /// network stack added its own, and upstream deprecates them for that
  /// reason.
  Map<String, String> headers();

  /// All headers actually sent, with lower-cased names.
  ///
  /// Falls back to [headers] on engines that do not report the raw set
  /// (Firefox never does).
  Future<Map<String, String>> allHeaders();

  /// All headers actually sent, keeping the original casing and order.
  Future<List<HeaderEntry>> headersArray();

  /// The value of one header, matched case-insensitively, or null.
  Future<String?> headerValue(String name);

  /// Request body for POST-like requests, when the protocol reports it.
  String? postData();

  /// The raw request body bytes, when the protocol reports them.
  List<int>? postDataBuffer();

  /// The request body parsed as JSON, or null when there is no body.
  ///
  /// Throws if the body is not valid JSON.
  dynamic postDataJSON();

  /// The resource type: `document`, `stylesheet`, `image`, `media`, `font`,
  /// `script`, `texttrack`, `xhr`, `fetch`, `eventsource`, `websocket`,
  /// `manifest`, `beacon`, `ping`, `cspreport` or `other`.
  String resourceType();

  /// Whether this request is driving a frame navigation.
  bool isNavigationRequest();

  /// The error text when the request failed, or null when it did not.
  String? failure();

  /// The response, once one arrived, or null for a failed request.
  Future<Response?> response();

  /// The request that redirected to this one, or null.
  Request? redirectedFrom();

  /// The request this one redirected to, or null.
  Request? redirectedTo();

  /// Network timings for this request.
  ResourceTiming timing();

  /// Byte counts, meaningful once the request finished.
  Future<ResourceSizes> sizes();

  /// The response, when one already arrived, without waiting for it.
  Response? existingResponse();

  /// The frame that initiated this request.
  ///
  /// Throws for a request a service worker issued (see [serviceWorker]), and
  /// for a navigation request issued before its frame existed — a popup's
  /// first document, typically — with upstream's messages.
  Frame frame();

  /// The service worker that issued this request, or null for a request of a
  /// page. Chromium only, as upstream: the other engines do not report
  /// service worker traffic.
  Worker? serviceWorker();
}

class RequestImpl implements Request {
  final CoreRequest _coreRequest;

  /// One [RequestImpl] per engine request, so the request a route hands out
  /// is the very object the page's network events carry, as upstream's
  /// channel owners are.
  static final _instances = Expando<RequestImpl>('RequestImpl');

  factory RequestImpl(CoreRequest coreRequest) =>
      _instances[coreRequest] ??= RequestImpl._(coreRequest);

  RequestImpl._(this._coreRequest);

  /// The engine-level request this wraps.
  CoreRequest get coreRequest => _coreRequest;

  /// What a `route.fallback(...)` rewrote, which is what the next handler
  /// has to see; see [CoreRequestState.applyFallbackOverrides].
  CoreRequestState? get _state {
    final request = _coreRequest;
    return request is CoreRequestState ? request as CoreRequestState : null;
  }

  @override
  String url() => _state?.overrideUrl ?? _coreRequest.url;

  @override
  String method() => _state?.overrideMethod ?? _coreRequest.method;

  @override
  Map<String, String> headers() {
    final override = _state?.overrideHeaders;
    return _headersObject(override != null
        ? _toHeadersArray(override)
        : _coreRequest.headersArray);
  }

  /// client/network.ts#Request._actualHeaders: what a `fallback` set, else
  /// the headers that went on the wire, once the engine tells them.
  Future<List<HeaderEntry>> _actualHeaders() async {
    final override = _state?.overrideHeaders;
    if (override != null) return _toHeadersArray(override);
    return _coreRequest.waitForRawHeaders();
  }

  @override
  Future<Map<String, String>> allHeaders() async =>
      _headersObject(await _actualHeaders());

  @override
  Future<List<HeaderEntry>> headersArray() async =>
      List.of(await _actualHeaders());

  @override
  Future<String?> headerValue(String name) async =>
      (await allHeaders())[name.toLowerCase()];

  @override
  String? postData() {
    final override = _state?.overridePostData;
    if (override != null) return utf8.decode(override, allowMalformed: true);
    return _coreRequest.postData;
  }

  @override
  List<int>? postDataBuffer() =>
      _state?.overridePostData ?? _coreRequest.postDataBuffer;

  @override
  dynamic postDataJSON() {
    final data = postData();
    if (data == null || data.isEmpty) return null;
    // client/network.ts: a form body is read as its fields.
    final contentType = headers()['content-type'];
    if (contentType != null &&
        contentType.contains('application/x-www-form-urlencoded')) {
      return Uri.splitQueryString(data);
    }
    try {
      return jsonDecode(data);
    } on FormatException {
      throw PlaywrightException('POST data is not a valid JSON object: $data');
    }
  }

  @override
  String resourceType() => _coreRequest.resourceType;

  @override
  bool isNavigationRequest() => _coreRequest.isNavigationRequest;

  @override
  String? failure() => _coreRequest.failure;

  /// network.ts#Request.response: waits for the response, which is null
  /// when the request failed before one came.
  @override
  Future<Response?> response() async {
    if (_coreRequest.response == null) await _coreRequest.finished();
    final response = _coreRequest.response;
    return response == null ? null : ResponseImpl(response);
  }

  @override
  Request? redirectedFrom() {
    final previous = _coreRequest.redirectedFrom;
    return previous == null ? null : RequestImpl(previous);
  }

  @override
  Request? redirectedTo() {
    final next = _coreRequest.redirectedTo;
    return next == null ? null : RequestImpl(next);
  }

  @override
  ResourceTiming timing() {
    final timing = _coreRequest.timing;
    return (
      startTime: timing.startTime,
      domainLookupStart: timing.domainLookupStart,
      domainLookupEnd: timing.domainLookupEnd,
      connectStart: timing.connectStart,
      secureConnectionStart: timing.secureConnectionStart,
      connectEnd: timing.connectEnd,
      requestStart: timing.requestStart,
      responseStart: timing.responseStart,
    );
  }

  /// client/network.ts#Request.sizes: the response's, which wait for the
  /// engine to report them.
  @override
  Future<ResourceSizes> sizes() async {
    if (_coreRequest.response == null) await _coreRequest.finished();
    final response = _coreRequest.response;
    if (response == null) {
      throw PlaywrightException('Unable to fetch sizes for failed request');
    }
    final sizes = await response.sizes();
    return (
      requestBodySize: sizes.requestBodySize,
      requestHeadersSize: sizes.requestHeadersSize,
      responseBodySize: sizes.responseBodySize,
      responseHeadersSize: sizes.responseHeadersSize,
      transferSize: sizes.transferSize,
    );
  }

  @override
  Response? existingResponse() {
    final response = _coreRequest.response;
    return response == null ? null : ResponseImpl(response);
  }

  @override
  Frame frame() {
    final state = _state;
    if (state?.serviceWorker != null || _coreRequest.frame == null) {
      throw PlaywrightException(
          'Service Worker requests do not have an associated frame.');
    }
    final frame = state?.resolveFrame();
    // network.ts#Request.frame: the frame of a page not yet reported (a
    // popup's main request) is not available to the API either.
    if (frame == null || !BrowserContextStorage.isRegisteredPage(frame.page)) {
      throw PlaywrightException([
        'Frame for this navigation request is not available, because the request',
        'was issued before the frame is created. You can check whether the request',
        'is a navigation request by calling isNavigationRequest() method.',
      ].join('\n'));
    }
    return FrameImpl(frame, PageImpl.forCore(frame.page));
  }

  @override
  Worker? serviceWorker() {
    final worker = _state?.serviceWorker;
    return worker is CoreWorker ? WorkerImpl.forCore(worker) : null;
  }

  @override
  bool operator ==(Object other) =>
      other is RequestImpl && identical(other._coreRequest, _coreRequest);

  @override
  int get hashCode => identityHashCode(_coreRequest);

  @override
  String toString() => 'Request(${method()} ${url()})';
}

/// Represents a network response received by a page.
abstract class Response {
  /// The corresponding request.
  Request request();

  /// URL of the response.
  String url();

  /// HTTP status code (e.g. 200).
  int status();

  /// Status text (e.g. "OK").
  String statusText();

  /// Whether the response was successful (status 200-299).
  bool ok();

  /// Headers as the engine first reported them.
  ///
  /// Prefer [allHeaders]; see [Request.headers] for why.
  Map<String, String> headers();

  /// All response headers, with lower-cased names.
  Future<Map<String, String>> allHeaders();

  /// All response headers, keeping the original casing and order.
  Future<List<HeaderEntry>> headersArray();

  /// The value of one header, matched case-insensitively, or null.
  ///
  /// Multiple values for the same name are joined with `, `, except
  /// `set-cookie`, which is joined with a newline, as upstream does.
  Future<String?> headerValue(String name);

  /// Every value for one header name.
  Future<List<String>> headerValues(String name);

  /// The address the response came from, or null when the engine does not
  /// report it.
  Future<RemoteAddr?> serverAddr();

  /// The TLS details of a secure response, or null for plain HTTP and on
  /// engines that do not report them.
  Future<SecurityDetails?> securityDetails();

  /// Whether a service worker produced this response.
  bool fromServiceWorker();

  /// Completes when the request behind this response finished, yielding the
  /// failure text on failure and null on success.
  Future<String?> finished();

  /// The frame that initiated the request; see [Request.frame].
  Frame frame();

  /// The HTTP version the response came over: `HTTP/1.1`, `HTTP/2.0`, or
  /// what the engine reported verbatim (`h3`, for instance). Defaults to
  /// `HTTP/1.1` when the engine says nothing, as upstream does.
  Future<String> httpVersion();

  /// The raw response body bytes.
  Future<List<int>> body();

  /// The response body decoded as UTF-8 text.
  Future<String> text();

  /// The response body parsed as JSON.
  Future<dynamic> json();
}

class ResponseImpl implements Response {
  final CoreResponse _coreResponse;
  late final Request _request;

  /// One [ResponseImpl] per engine response; see [RequestImpl._instances].
  static final _instances = Expando<ResponseImpl>('ResponseImpl');

  factory ResponseImpl(CoreResponse coreResponse) =>
      _instances[coreResponse] ??= ResponseImpl._(coreResponse);

  ResponseImpl._(this._coreResponse) {
    _request = RequestImpl(_coreResponse.request);
  }

  @override
  Request request() => _request;

  /// server/network.ts#Response: the URL is the request's, rewrites by
  /// `route.continue`/`fallback` included, not what the engine reports.
  @override
  String url() => _request.url();

  @override
  int status() => _coreResponse.status;

  @override
  String statusText() => _coreResponse.statusText;

  /// client/network.ts: a status of 0 (a `file:` URL, an opaque response)
  /// counts as ok.
  @override
  bool ok() {
    final code = _coreResponse.status;
    return code == 0 || (code >= 200 && code <= 299);
  }

  @override
  Map<String, String> headers() => _headersObject(_coreResponse.headersArray);

  @override
  Future<Map<String, String>> allHeaders() async =>
      _headersObject(await _coreResponse.waitForRawHeaders());

  @override
  Future<List<HeaderEntry>> headersArray() async =>
      List.of(await _coreResponse.waitForRawHeaders());

  @override
  Future<String?> headerValue(String name) async {
    final values = await headerValues(name);
    if (values.isEmpty) return null;
    return values.join(name.toLowerCase() == 'set-cookie' ? '\n' : ', ');
  }

  @override
  Future<List<String>> headerValues(String name) async {
    final wanted = name.toLowerCase();
    return [
      for (final entry in await headersArray())
        if (entry.name.toLowerCase() == wanted) entry.value,
    ];
  }

  @override
  Future<RemoteAddr?> serverAddr() async {
    final addr = _coreResponse.remoteAddr;
    return addr == null ? null : (ipAddress: addr.ipAddress, port: addr.port);
  }

  @override
  Future<SecurityDetails?> securityDetails() async {
    final details = _coreResponse.securityDetails;
    if (details == null) return null;
    return (
      protocol: details.protocol,
      subjectName: details.subjectName,
      issuer: details.issuer,
      validFrom: details.validFrom,
      validTo: details.validTo,
    );
  }

  @override
  bool fromServiceWorker() => _coreResponse.fromServiceWorker;

  @override
  Future<String?> finished() => _coreResponse.finished();

  @override
  Frame frame() => _request.frame();

  @override
  Future<String> httpVersion() async {
    final version = await _coreResponse.httpVersion();
    if (version == null || version == 'http/1.1') return 'HTTP/1.1';
    if (version == 'h2') return 'HTTP/2.0';
    return version;
  }

  @override
  Future<List<int>> body() =>
      _bodies[_coreResponse] ??= _readBody(_coreResponse);

  /// network.ts#Response.internalBody: the body is read once the request
  /// finished, never for a redirect, and from what `route.fulfill` gave when
  /// the route supplied it.
  static Future<List<int>> _readBody(CoreResponse response) async {
    await response.finished();
    if (response.status >= 300 && response.status <= 399) {
      throw PlaywrightException(
          'Response body is unavailable for redirect responses');
    }
    final request = response.request;
    final override = request is CoreRequestState
        ? (request as CoreRequestState).responseBodyOverride
        : null;
    if (override != null) return override;
    try {
      return await response.body();
    } on ProtocolException catch (error) {
      throw ProtocolException(
          '${error.message}\nResponse body is not available for a response '
          'that was navigated away from. Read response.body() before '
          'triggering any navigation.',
          code: error.code);
    }
  }

  static final Expando<Future<List<int>>> _bodies =
      Expando<Future<List<int>>>('playwright.responseBody');

  @override
  Future<String> text() async => utf8.decode(await body());

  @override
  Future<dynamic> json() async => jsonDecode(await text());

  @override
  bool operator ==(Object other) =>
      other is ResponseImpl && identical(other._coreResponse, _coreResponse);

  @override
  int get hashCode => identityHashCode(_coreResponse);

  @override
  String toString() => 'Response(${status()} ${url()})';
}
