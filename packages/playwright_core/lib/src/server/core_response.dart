import 'dart:async';

import 'core_request.dart';

/// Represents a network response in the core engine.
abstract class CoreResponse {
  CoreRequest get request;
  String get url;
  int get status;
  String get statusText;
  bool get ok;

  /// Response headers as the engine first reported them.
  Map<String, String> get headers;

  /// The provisional headers as upstream's `HeadersArray`, split the way the
  /// engine's protocol requires, a repeated header being several entries.
  List<CoreHeader> get headersArray;

  /// The headers actually received, once known: what the engine reported
  /// came over the wire (Chromium's extra info), or [headersArray] when it
  /// reports nothing better (Firefox and WebKit). Null while that is still to
  /// be told.
  List<CoreHeader>? get rawHeaders;

  /// [rawHeaders], waiting for the engine to tell them: upstream's
  /// `internalRawResponseHeaders`.
  Future<List<CoreHeader>> waitForRawHeaders();

  /// Byte counts, once the engine reported them: network.ts#internalSizes.
  Future<CoreResourceSizes> sizes();

  /// The address the response came from, when the engine reports it.
  CoreRemoteAddr? get remoteAddr;

  /// The TLS details of a secure response, when the engine reports them.
  CoreSecurityDetails? get securityDetails;

  /// Whether a service worker produced this response.
  bool get fromServiceWorker;

  /// Completes when the request behind this response finished (successfully
  /// or not), yielding the failure text on failure and null on success.
  Future<String?> finished();

  /// The raw response body bytes, fetched from the browser cache.
  Future<List<int>> body();

  /// The protocol the engine reported (`http/1.1`, `h2`, ...), or null when
  /// it reported none. Completes no later than the request finishing:
  /// WebKit only says it in the final metrics.
  Future<String?> httpVersion();
}

/// The parts of a response filled in after the headers arrived.
mixin CoreResponseState {
  CoreRemoteAddr? remoteAddr;
  CoreSecurityDetails? securityDetails;
  bool fromServiceWorker = false;

  final Completer<String?> _httpVersion = Completer<String?>();

  /// Records the protocol the engine reported. The first call wins.
  void setHttpVersion(String? version) {
    if (!_httpVersion.isCompleted) _httpVersion.complete(version);
  }

  Future<String?> httpVersion() => _httpVersion.future;

  final Completer<List<CoreHeader>> _rawHeaders = Completer<List<CoreHeader>>();
  List<CoreHeader>? _rawHeadersValue;
  final Completer<int?> _transferSize = Completer<int?>();
  final Completer<int?> _encodedBodySize = Completer<int?>();
  final Completer<int?> _responseHeadersSize = Completer<int?>();

  List<CoreHeader>? get rawHeaders => _rawHeadersValue;

  Future<List<CoreHeader>> waitForRawHeaders() => _rawHeaders.future;

  /// network.ts#Response.setRawResponseHeaders: the headers that came over
  /// the wire, or, given null, the provisional ones. The first call wins.
  void setRawHeaders(List<CoreHeader>? headers) {
    if (_rawHeaders.isCompleted) return;
    final value = headers ?? (this as CoreResponse).headersArray;
    _rawHeadersValue = value;
    _rawHeaders.complete(value);
  }

  /// The bytes received, headers included, or null when the engine does not
  /// say. The first call wins, as for every size here.
  void setTransferSize(int? size) {
    if (!_transferSize.isCompleted) _transferSize.complete(size);
  }

  /// The bytes of the body as received (compressed, chunked), or null.
  void setEncodedBodySize(int? size) {
    if (!_encodedBodySize.isCompleted) _encodedBodySize.complete(size);
  }

  /// The bytes of the status line and the headers, or null.
  void setResponseHeadersSize(int? size) {
    if (!_responseHeadersSize.isCompleted) _responseHeadersSize.complete(size);
  }

  /// network.ts#Response.responseHeadersSize: the engine's figure, else one
  /// computed from the raw headers.
  Future<int> responseHeadersSize() async {
    final available = await _responseHeadersSize.future;
    if (available != null) return available;
    return computeResponseHeadersSize(
        await waitForRawHeaders(), (this as CoreResponse).statusText);
  }

  /// network.ts#Response.internalSizes.
  Future<CoreResourceSizes> sizes() async {
    final request = (this as CoreResponse).request;
    final requestHeadersSize = request is CoreRequestState
        ? await (request as CoreRequestState).requestHeadersSize()
        : computeRequestHeadersSize(
            request.headersArray, request.url, request.method);
    final responseHeadersSize = await this.responseHeadersSize();
    var encodedBodySize = await _encodedBodySize.future;
    if (encodedBodySize == null) {
      // Computed from the content-length instead.
      final headers = await waitForRawHeaders();
      String? contentLength;
      for (final header in headers) {
        if (header.name.toLowerCase() == 'content-length') {
          contentLength = header.value;
          break;
        }
      }
      encodedBodySize = int.tryParse(contentLength?.trim() ?? '') ?? 0;
    }
    final transferSize =
        await _transferSize.future ?? responseHeadersSize + encodedBodySize;
    return CoreResourceSizes(
      requestBodySize: request.bodySize,
      requestHeadersSize: requestHeadersSize,
      responseBodySize: encodedBodySize,
      responseHeadersSize: responseHeadersSize,
      transferSize: transferSize,
    );
  }
}
