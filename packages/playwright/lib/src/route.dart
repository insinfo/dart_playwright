import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:playwright_core/playwright_core.dart';
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;
import 'api_request.dart';
import 'browser_context.dart';
import 'network.dart';

/// Represents a route interception.
abstract class Route {
  /// The request being intercepted.
  Request request();

  /// Continue the request, optionally rewriting it on the way out.
  ///
  /// [headers] replaces the request headers wholesale; a name given here
  /// wins over the one the request carried, and the casing is preserved.
  /// Changing the URL to a different protocol is rejected by the engines.
  Future<void> continue_({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
  });

  /// Decline this route, so the next matching handler receives it.
  ///
  /// Handlers run newest first; when the last one falls back, the request
  /// continues — with the rewrites every handler on the way asked for. The
  /// overrides ([url], [method], [headers], [postData] / [postDataBytes])
  /// are what the next handler sees in [request], and what goes on the wire
  /// when nobody else handles it. This touches no protocol by itself.
  Future<void> fallback({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
  });

  /// Performs the request on the network — through the context's
  /// [APIRequestContext], so cookies are shared — and returns the response
  /// without fulfilling the route, so a handler can patch it and pass it to
  /// [fulfill] with `response:`.
  ///
  /// The overrides replace the request's own; [maxRedirects], [maxRetries]
  /// and [timeout] are [APIRequestContext.fetch]'s.
  Future<APIResponse> fetch({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
    int? maxRedirects,
    int? maxRetries,
    Duration? timeout,
  });

  /// Fulfill the request with the given response.
  ///
  /// [json] serializes the value and defaults the content type to
  /// application/json; [contentType] sets the Content-Type header. [path]
  /// serves a file, with a content type guessed from its extension.
  /// [response] (from [fetch]) supplies the status, headers and body the
  /// other arguments do not.
  Future<void> fulfill(
      {int? status,
      Map<String, String>? headers,
      String? body,
      List<int>? bodyBytes,
      String? contentType,
      Object? json,
      String? path,
      APIResponse? response});

  /// Abort the request.
  ///
  /// [errorCode] is one of `aborted`, `accessdenied`, `addressunreachable`,
  /// `blockedbyclient`, `blockedbyresponse`, `connectionaborted`,
  /// `connectionclosed`, `connectionfailed`, `connectionrefused`,
  /// `connectionreset`, `internetdisconnected`, `namenotresolved`,
  /// `timedout` or `failed`. Each engine maps it onto what it understands;
  /// WebKit only distinguishes four outcomes, so most codes collapse there.
  Future<void> abort([String errorCode = 'failed']);
}

class RouteImpl implements Route {
  final CoreRoute _coreRoute;
  late final Request _request;

  RouteImpl(this._coreRoute) {
    _request = RequestImpl(_coreRoute.request);
  }

  /// The engine of the page the request belongs to (`chromium`, `firefox`
  /// or `webkit`), or null when the route has no page.
  String? get engineName {
    final request = _coreRoute.request;
    return request is CoreRequestState
        ? (request as CoreRequestState).page?.browserContext?.engineName
        : null;
  }

  @override
  Request request() => _request;

  @override
  Future<void> continue_({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
  }) {
    assert(postData == null || postDataBytes == null,
        'pass postData or postDataBytes, not both');
    // What earlier handlers rewrote with `fallback` still applies, under
    // whatever this call rewrites itself — upstream's `_fallbackOverrides`.
    final request = _coreRoute.request;
    final state =
        request is CoreRequestState ? request as CoreRequestState : null;
    return _coreRoute.continue_(
      url: url ?? state?.overrideUrl,
      method: method ?? state?.overrideMethod,
      headers: headers ?? state?.overrideHeaders,
      postData: postDataBytes ??
          (postData == null ? null : utf8.encode(postData)) ??
          state?.overridePostData,
    );
  }

  @override
  Future<void> fallback({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
  }) {
    final request = _coreRoute.request;
    if (request is CoreRequestState) {
      (request as CoreRequestState).applyFallbackOverrides(
        url: url,
        method: method,
        headers: headers,
        postData:
            postDataBytes ?? (postData == null ? null : utf8.encode(postData)),
      );
    }
    return _coreRoute.fallback();
  }

  @override
  Future<APIResponse> fetch({
    String? url,
    String? method,
    Map<String, String>? headers,
    String? postData,
    List<int>? postDataBytes,
    int? maxRedirects,
    int? maxRetries,
    Duration? timeout,
  }) async {
    final state = _coreRoute.request is CoreRequestState
        ? _coreRoute.request as CoreRequestState
        : null;
    final context = state?.page?.browserContext;
    if (context == null) {
      throw PlaywrightException(
          'route.fetch needs the page the request belongs to');
    }
    final request = BrowserContextImpl.forCore(context).request;
    final body = postDataBytes ??
        (postData == null ? null : utf8.encode(postData)) ??
        _request.postDataBuffer();
    return request.fetch(
      url ?? _request.url(),
      method: method ?? _request.method(),
      headers: headers ?? _request.headers(),
      data: body,
      maxRedirects: maxRedirects,
      maxRetries: maxRetries,
      timeout: timeout,
    );
  }

  /// The few types upstream's `getMimeTypeForPath` is asked about most.
  static const _mimeTypes = {
    '.html': 'text/html',
    '.htm': 'text/html',
    '.css': 'text/css',
    '.js': 'application/javascript',
    '.mjs': 'application/javascript',
    '.json': 'application/json',
    '.txt': 'text/plain',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.gif': 'image/gif',
    '.svg': 'image/svg+xml',
    '.webp': 'image/webp',
    '.ico': 'image/x-icon',
    '.pdf': 'application/pdf',
    '.xml': 'application/xml',
    '.wasm': 'application/wasm',
    '.woff': 'font/woff',
    '.woff2': 'font/woff2',
    '.mp4': 'video/mp4',
    '.webm': 'video/webm',
  };

  @override
  Future<void> fulfill(
      {int? status,
      Map<String, String>? headers,
      String? body,
      List<int>? bodyBytes,
      String? contentType,
      Object? json,
      String? path,
      APIResponse? response}) async {
    var finalStatus = status;
    var baseHeaders = headers;
    List<int>? finalBytes = bodyBytes;
    var finalBody = body;
    if (json != null) {
      if (finalBody != null || bodyBytes != null) {
        throw ArgumentError('Can specify either body or json parameters');
      }
      finalBody = jsonEncode(json);
    }
    if (response != null) {
      finalStatus ??= response.status();
      baseHeaders ??= response.headers();
      if (finalBody == null && finalBytes == null && path == null) {
        finalBytes = response.body();
      }
    }
    if (path != null) {
      finalBytes = await File(path).readAsBytes();
    } else if (finalBody != null && finalBytes == null) {
      finalBytes = utf8.encode(finalBody);
    }

    // Upstream lower-cases every name and fills in content-type and
    // content-length when they are missing.
    final finalHeaders = <String, String>{
      for (final entry in (baseHeaders ?? const <String, String>{}).entries)
        entry.key.toLowerCase(): entry.value,
    };
    if (contentType != null) {
      finalHeaders['content-type'] = contentType;
    } else if (json != null) {
      finalHeaders['content-type'] = 'application/json';
    } else if (path != null) {
      finalHeaders['content-type'] =
          _mimeTypes[p.extension(path).toLowerCase()] ??
              'application/octet-stream';
    }
    if (finalBytes != null &&
        finalBytes.isNotEmpty &&
        !finalHeaders.containsKey('content-length')) {
      finalHeaders['content-length'] = '${finalBytes.length}';
    }
    return _coreRoute.fulfill(
        status: finalStatus ?? 200,
        headers: finalHeaders.isEmpty && headers == null && response == null
            ? null
            : finalHeaders,
        bodyBytes: finalBytes);
  }

  @override
  Future<void> abort([String errorCode = 'failed']) =>
      _coreRoute.abort(errorCode);
}
