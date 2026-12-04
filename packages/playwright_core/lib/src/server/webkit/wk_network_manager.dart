import 'dart:convert';
import 'dart:io' show Platform;
import 'package:playwright_protocol/playwright_protocol.dart';
import '../core_request.dart';
import '../core_response.dart';
import '../core_web_socket.dart'
    show headersObjectToArray, stripFragmentFromUrl;

/// wkInterceptableRequest.ts#wkSetCookieSeparator: how WebKit joins repeated
/// `Set-Cookie` headers in a response.
final String _wkSetCookieSeparator =
    Platform.isMacOS ? ',' : 'playwright-set-cookie-separator';

/// A network request reported by the WebKit Network domain.
class WkRequest with CoreRequestState implements CoreRequest {
  final Map<String, dynamic> params;
  WkRequest(this.params);

  Map<String, dynamic> get _request =>
      params['request'] as Map<String, dynamic>? ?? const {};

  /// network.ts#Request: the fragment never reaches the server.
  @override
  String get url => stripFragmentFromUrl(_request['url'] as String? ?? '');

  @override
  String get method => _request['method'] as String? ?? '';

  @override
  Map<String, String> get headers {
    final h = _request['headers'];
    if (h is! Map) return const <String, String>{};
    return h.map((key, value) => MapEntry('$key', '$value'));
  }

  @override
  String? get postData {
    final bytes = postDataBuffer;
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return _request['postData'] as String?;
    }
  }

  @override
  List<int>? get postDataBuffer {
    final body = _request['postData'] as String?;
    if (body == null) return null;
    // WebKit reports request bodies base64-encoded.
    try {
      return base64Decode(body);
    } catch (_) {
      return utf8.encode(body);
    }
  }

  @override
  String get resourceType {
    final type = params['type'] as String?;
    // WebKit's Page.ResourceType spells a few of them differently.
    switch (type) {
      case 'Document':
        return 'document';
      case 'Stylesheet':
        return 'stylesheet';
      case 'Image':
        return 'image';
      case 'Font':
        return 'font';
      case 'Script':
        return 'script';
      case 'XHR':
        return 'xhr';
      case 'Fetch':
        return 'fetch';
      case 'Ping':
        return 'ping';
      case 'Beacon':
        return 'beacon';
      case 'WebSocket':
        return 'websocket';
      case 'EventSource':
        return 'eventsource';
      case 'Media':
        return 'media';
      default:
        return normalizeResourceType(type);
    }
  }

  @override
  bool get isNavigationRequest =>
      resourceType == 'document' && params['frameId'] != null;

  /// wkPage.ts#_onRequestWillBeSent: a document request's loader is the
  /// document it creates.
  @override
  String? get documentId =>
      params['type'] == 'Document' ? params['loaderId'] as String? : null;

  @override
  dynamic get frame => params['frameId'];
}

/// A network response reported by the WebKit Network domain.
class WkResponse with CoreResponseState implements CoreResponse {
  final dynamic session;
  final Map<String, dynamic> params;
  final WkRequest _request;

  /// wkInterceptableRequest.ts#createResponse.
  WkResponse(this.session, this.params, this._request) {
    // No raw response headers in WebKit: the provisional ones are used.
    setRawHeaders(null);
    // Transfer size is not available in WebKit.
    setTransferSize(null);
    // The headers that went on the wire come with the response, without the
    // Host WebKit adds itself. Without them, the provisional set is used.
    final requestHeaders = _response['requestHeaders'];
    if (requestHeaders is Map && requestHeaders.isNotEmpty) {
      final raw = requestHeaders.map((key, value) => MapEntry('$key', value));
      if (raw['host'] == null) {
        // `new URL(url).host`: brackets around IPv6, the port unless default.
        final uri = Uri.tryParse(_request.url);
        if (uri != null && uri.host.isNotEmpty) {
          final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
          raw['Host'] = uri.hasPort ? '$host:${uri.port}' : host;
        }
      }
      _request.setRawHeaders(headersObjectToArray(raw));
    } else {
      _request.setRawHeaders(null);
    }
  }

  @override
  Future<List<int>> body() async {
    final result = await session.sendToTarget('Network.getResponseBody', {
      'requestId': params['requestId'],
    });
    final data = result['body'] as String? ?? '';
    return result['base64Encoded'] == true
        ? base64Decode(data)
        : utf8.encode(data);
  }

  @override
  Future<String?> finished() => _request.finished();

  Map<String, dynamic> get _response =>
      params['response'] as Map<String, dynamic>? ?? const {};

  @override
  CoreRequest get request => _request;

  @override
  String get url =>
      stripFragmentFromUrl(_response['url'] as String? ?? _request.url);

  @override
  int get status => _response['status'] as int? ?? 200;

  @override
  String get statusText => _response['statusText'] as String? ?? '';

  @override
  bool get ok => status >= 200 && status < 300;

  @override
  Map<String, String> get headers {
    final h = _response['headers'];
    if (h is! Map) return const <String, String>{};
    return h.map((key, value) => MapEntry('$key', '$value'));
  }

  /// wkInterceptableRequest.ts#createResponse: WebKit joins a repeated
  /// header with a comma, which splits it again.
  @override
  List<CoreHeader> get headersArray =>
      headersObjectToArray(_response['headers'],
          separator: ',', setCookieSeparator: _wkSetCookieSeparator);
}

/// Tracks network requests and responses in WebKit.
///
/// Events arrive unwrapped on the pageProxy session; the Network domain
/// must be enabled on the page target for them to flow.
class WkNetworkManager extends EventEmitter {
  final dynamic session;
  final _requests = <String, WkRequest>{};

  /// The `responseReceived` payload per request id, kept because WebKit only
  /// reports the address and the certificate at `loadingFinished`, while the
  /// certificate subject came with the response.
  final _responsePayloads = <String, Map<String, dynamic>>{};

  WkNetworkManager(this.session) {
    session.on('Network.requestWillBeSent', _onRequestWillBeSent);
    session.on('Network.responseReceived', _onResponseReceived);
    session.on('Network.loadingFinished', _onLoadingFinished);
    session.on('Network.loadingFailed', _onLoadingFailed);
  }

  /// The live request WebKit reported under [requestId], which is the one a
  /// route for it has to carry.
  WkRequest? requestFor(String requestId) => _requests[requestId];

  void _onRequestWillBeSent(Map<String, dynamic> params) {
    // crNetworkManager.ts/wkPage.ts: data URLs fire no requests.
    final request = params['request'];
    if (request is Map && '${request['url']}'.startsWith('data:')) return;
    final requestId = params['requestId'] as String?;

    // wkProvisionalPage.ts#_onRequestWillBeSent: a navigation whose response
    // sent it to another process (Cross-Origin-Opener-Policy) goes on there
    // under a new id. It is the same request, already reported.
    if (params['provisional'] == true &&
        requestId != null &&
        params['redirectResponse'] == null &&
        request is Map) {
      final url = stripFragmentFromUrl('${request['url']}');
      for (final entry in _requests.entries.toList()) {
        final original = entry.value;
        if (original.isNavigationRequest &&
            original.url == url &&
            original.params['frameId'] == params['frameId']) {
          _requests.remove(entry.key);
          _requests[requestId] = original;
          return;
        }
      }
    }

    // Like Chromium, WebKit reuses the request id across a redirect and
    // announces the previous hop's response inline.
    WkRequest? previous;
    if (params['redirectResponse'] != null && requestId != null) {
      previous = _requests.remove(requestId);
      if (previous != null) {
        final redirect = WkResponse(session,
            {...params, 'response': params['redirectResponse']}, previous);
        // wkPage.ts#_handleRequestRedirect.
        redirect.setResponseHeadersSize(null);
        redirect.setEncodedBodySize(null);
        previous.response = redirect;
        emit('response', previous.response);
        previous.markFinished();
        emit('requestFinished', previous);
      }
    }

    final req = WkRequest(params);
    if (previous != null) req.linkRedirect(previous);
    if (requestId != null) _requests[requestId] = req;
    emit('request', req);
  }

  void _onResponseReceived(Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    final req = requestId != null ? _requests[requestId] : null;
    if (req == null) return;
    if (requestId != null) _responsePayloads[requestId] = params;
    final res = WkResponse(session, params, req);
    // wkInterceptableRequest.ts#createResponse.
    res.fromServiceWorker =
        (params['response'] as Map<String, dynamic>?)?['source'] ==
            'service-worker';
    req.timing = _timingFrom(
        (params['response'] as Map<String, dynamic>?)?['timing'], params);
    req.response = res;
    emit('response', res);
    // wkPage.ts#_onResponseReceived: WebKit just shows an empty page for a
    // navigation answered with 204; upstream fails it.
    if (res.status == 204 && req.isNavigationRequest) {
      _onLoadingFailed(
          {'requestId': requestId, 'errorText': 'Aborted: 204 No Content'});
    }
  }

  /// WebKit's ResourceTiming is already relative to the fetch start, but it
  /// says `-1000` for "not measured" (upstream calls this out in
  /// `wkInterceptableRequest.ts:161`), and the epoch start comes from the
  /// request event's wall time rather than the timing block.
  CoreResourceTiming _timingFrom(dynamic timing, Map<String, dynamic> params) {
    final wallTime = (params['walltime'] as num?)?.toDouble();
    final startTime = wallTime == null ? -1.0 : wallTime * 1000;
    if (timing is! Map) return CoreResourceTiming(startTime: startTime);
    double at(String name) {
      final value = (timing[name] as num?)?.toDouble();
      if (value == null || value <= 0) return -1;
      return value;
    }

    return CoreResourceTiming(
      startTime: startTime,
      domainLookupStart: at('domainLookupStart'),
      domainLookupEnd: at('domainLookupEnd'),
      connectStart: at('connectStart'),
      secureConnectionStart: at('secureConnectionStart'),
      connectEnd: at('connectEnd'),
      requestStart: at('requestStart'),
      responseStart: at('responseStart'),
    );
  }

  void _onLoadingFinished(Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    final req = requestId != null ? _requests.remove(requestId) : null;
    final responsePayload =
        requestId != null ? _responsePayloads.remove(requestId) : null;
    if (req == null) return;

    final metrics = params['metrics'];
    final finished = req.response;
    if (finished is WkResponse) {
      // wkPage.ts#_onLoadingFinished.
      finished.setEncodedBodySize(metrics is Map
          ? (metrics['responseBodyBytesReceived'] as num?)?.toInt()
          : null);
      finished.setResponseHeadersSize(metrics is Map
          ? (metrics['responseHeaderBytesReceived'] as num?)?.toInt()
          : null);
    } else {
      // No response came with the raw headers: use the provisional ones.
      req.setRawHeaders(null);
    }
    if (metrics is Map) {
      final response = req.response;
      if (response is WkResponse) {
        response.setHttpVersion(metrics['protocol'] as String?);
        final remote = metrics['remoteAddress'] as String?;
        final parsed = _parseRemoteAddress(remote);
        if (parsed != null) response.remoteAddr = parsed;
        final connection = metrics['securityConnection'];
        final certificate = ((responsePayload?['response']
            as Map<String, dynamic>?)?['security'] as Map?)?['certificate'];
        if (connection is Map || certificate is Map) {
          response.securityDetails = CoreSecurityDetails(
            protocol:
                connection is Map ? connection['protocol'] as String? : null,
            subjectName:
                certificate is Map ? certificate['subject'] as String? : null,
            // WebKit does not report the certificate issuer.
            validFrom: certificate is Map
                ? (certificate['validFrom'] as num?)?.toDouble()
                : null,
            validTo: certificate is Map
                ? (certificate['validUntil'] as num?)?.toDouble()
                : null,
          );
        }
      }
    }
    req.markFinished();
    emit('requestFinished', req);
  }

  /// `host:port`, with IPv6 hosts in brackets.
  CoreRemoteAddr? _parseRemoteAddress(String? address) {
    if (address == null || address.isEmpty) return null;
    final separator = address.lastIndexOf(':');
    if (separator == -1) return null;
    final port = int.tryParse(address.substring(separator + 1));
    if (port == null) return null;
    var host = address.substring(0, separator);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    return CoreRemoteAddr(ipAddress: host, port: port);
  }

  void _onLoadingFailed(Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    final req = requestId != null ? _requests.remove(requestId) : null;
    if (requestId != null) _responsePayloads.remove(requestId);
    if (req == null) return;
    final response = req.response;
    if (response is WkResponse) {
      response.setResponseHeadersSize(null);
      response.setEncodedBodySize(null);
    } else {
      // No response came with the raw headers: use the provisional ones.
      req.setRawHeaders(null);
    }
    req.markFinished(params['errorText'] as String? ?? 'Failed');
    emit('requestFailed', req);
  }
}
