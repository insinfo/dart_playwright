import 'dart:async';
import 'dart:convert';
import 'package:playwright_protocol/playwright_protocol.dart';
import '../core_browser.dart' show CoreHttpCredentials;
import '../core_request.dart';
import '../core_response.dart';
import '../core_route.dart' show applyHeadersOverrides, httpStatusText;
import 'cr_route.dart';

/// Answers a `Fetch.authRequired`, port of `crNetworkManager._onAuthRequired`.
///
/// Credentials are offered once per request: a second challenge for the same
/// request means they were wrong, and it is cancelled rather than looped.
/// Credentials scoped to another origin are not offered at all.
void continueWithAuth(dynamic session, Map<String, dynamic> params,
    CoreHttpCredentials? credentials, Set<String> attempted) {
  final requestId = params['requestId'] as String;
  final url = (params['request'] as Map?)?['url'] as String? ?? '';
  final matching = credentials != null &&
          (credentials.origin == null ||
              credentials.origin!.toLowerCase() ==
                  Uri.tryParse(url)?.origin.toLowerCase())
      ? credentials
      : null;
  var response = 'Default';
  if (attempted.contains(requestId)) {
    response = 'CancelAuth';
  } else if (matching != null) {
    response = 'ProvideCredentials';
    attempted.add(requestId);
  }
  (session.send('Fetch.continueWithAuth', {
    'requestId': requestId,
    'authChallengeResponse': {
      'response': response,
      if (response == 'ProvideCredentials') 'username': matching!.username,
      if (response == 'ProvideCredentials') 'password': matching!.password,
    },
  }) as Future<dynamic>)
      .catchError((Object _) => <String, dynamic>{});
}

class CrRequest with CoreRequestState implements CoreRequest {
  /// The `Network.requestWillBeSent` event.
  final Map<String, dynamic> params;

  /// The `Fetch.requestPaused` event, when the request was intercepted.
  /// crNetworkManager.ts#InterceptableRequest reads the request from it then,
  /// since it is what the route continues.
  final Map<String, dynamic>? paused;

  /// The headers a continued request's redirect goes out with: Chromium
  /// forgets the overrides at a redirect, so they are applied again here.
  final Map<String, String>? headersOverride;

  /// The route of this request, while it is the one a handler may act on.
  CrRoute? route;

  final dynamic _frameId;

  CrRequest(this.params, {this.paused, this.headersOverride, dynamic frameId})
      : _frameId = frameId ?? params['frameId'];

  Map<String, dynamic> get _request =>
      (paused?['request'] ?? params['request']) as Map<String, dynamic>? ??
      const {};

  @override
  String get url => _request['url'] as String? ?? '';

  @override
  String get method => _request['method'] as String? ?? '';

  @override
  Map<String, String> get headers {
    final override = headersOverride;
    if (override != null) return override;
    final h = _request['headers'];
    if (h is! Map) return const <String, String>{};
    return h.map((key, value) => MapEntry('$key', '$value'));
  }

  /// crNetworkManager.ts: the body is the concatenation of the
  /// `postDataEntries` bytes, which, unlike `postData`, survive binary
  /// content and file uploads.
  late final List<int>? _postDataBuffer = () {
    final entries = _request['postDataEntries'];
    if (entries is List) {
      final bytes = <int>[];
      var any = false;
      for (final entry in entries) {
        final chunk = entry is Map ? entry['bytes'] : null;
        if (chunk is String) {
          any = true;
          bytes.addAll(base64Decode(chunk));
        }
      }
      if (any) return bytes;
    }
    final data = _request['postData'] as String?;
    return data == null ? null : utf8.encode(data);
  }();

  @override
  String? get postData {
    final bytes = _postDataBuffer;
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  @override
  List<int>? get postDataBuffer => _postDataBuffer;

  @override
  String get resourceType => normalizeResourceType(params['type'] as String?);

  @override
  bool get isNavigationRequest =>
      resourceType == 'document' && params['frameId'] != null;

  /// crNetworkManager.ts: a navigation request is the one whose id is its
  /// loader's; the loader is the document it creates.
  @override
  String? get documentId {
    final loaderId = params['loaderId'] as String?;
    return params['type'] == 'Document' && params['requestId'] == loaderId
        ? loaderId
        : null;
  }

  @override
  dynamic get frame => _frameId;
}

class CrResponse with CoreResponseState implements CoreResponse {
  final dynamic session;
  final Map<String, dynamic> params;
  final CrRequest _request;
  CrResponse(this.session, this.params, this._request);

  Map<String, dynamic> get _response =>
      params['response'] as Map<String, dynamic>? ?? const {};

  @override
  CoreRequest get request => _request;

  @override
  Future<List<int>> body() async {
    final result = await session.send('Network.getResponseBody', {
      'requestId': params['requestId'],
    });
    final data = result['body'] as String? ?? '';
    return result['base64Encoded'] == true
        ? base64Decode(data)
        : utf8.encode(data);
  }

  @override
  Future<String?> finished() => _request.finished();

  @override
  String get url => _response['url'] as String? ?? '';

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
}

/// Tracks network requests and responses in Chromium.
///
/// While the Fetch domain is on, a request is announced twice, by
/// `Network.requestWillBeSent` and by `Fetch.requestPaused`, in either order;
/// it is reported once both arrived, carrying the route its handlers act on.
/// That is crNetworkManager.ts, and it is what makes the request a route
/// sees the same one the page's network events report.
class CrNetworkManager extends EventEmitter {
  final dynamic session;

  /// A service worker's manager: its requests have no frame and are kept.
  final bool isServiceWorker;

  final _requests = <String, CrRequest>{};

  /// Whether the Fetch domain pauses requests (routes or credentials).
  bool protocolInterception = false;

  /// Whether route handlers want the paused requests; with credentials
  /// alone they are continued straight away.
  bool userInterception = false;

  final _workerFrames = Expando<String>('crWorkerFrame');

  final _willBeSent =
      <String, ({dynamic session, Map<String, dynamic> event})>{};
  final _paused = <String, ({dynamic session, Map<String, dynamic> event})>{};

  CrNetworkManager(this.session, {this.isServiceWorker = false}) {
    addSession(session);
  }

  /// Listens to [s] too: an out-of-process iframe reports its requests on its
  /// own session, as upstream's `crNetworkManager.addSession`. Request ids
  /// are unique across the browser, so one table serves every session.
  ///
  /// [workerFrameId] marks a dedicated worker's session: its requests carry
  /// no frame, and are the frame's that runs the worker.
  void addSession(dynamic s, {String? workerFrameId}) {
    if (workerFrameId != null) _workerFrames[s] = workerFrameId;
    s.on('Network.requestWillBeSent',
        (Map<String, dynamic> p) => _onRequestWillBeSent(s, p));
    s.on('Network.responseReceived',
        (Map<String, dynamic> p) => _onResponseReceived(s, p));
    s.on('Network.loadingFinished', _onLoadingFinished);
    s.on('Network.loadingFailed', (Map<String, dynamic> p) {
      _onLoadingFailed(s, p);
    });
  }

  void _onRequestWillBeSent(dynamic session, Map<String, dynamic> params) {
    final request = params['request'];
    final url = request is Map ? '${request['url']}' : '';
    final requestId = params['requestId'] as String?;
    if (protocolInterception && !url.startsWith('data:') && requestId != null) {
      final paused = _paused.remove(requestId);
      if (paused != null) {
        _onRequest(session, params, paused.session, paused.event);
      } else {
        _willBeSent[requestId] = (session: session, event: params);
      }
      return;
    }
    _onRequest(session, params, null, null);
  }

  /// crNetworkManager.ts#_onRequestPaused, for the `Fetch.requestPaused`
  /// events the page hears on its sessions.
  void onRequestPaused(dynamic session, Map<String, dynamic> event) {
    final request = event['request'] as Map? ?? const {};
    final networkId = event['networkId'] as String?;
    if (networkId == null) {
      // Unknown to the inspector: no requestWillBeSent will come. Upstream
      // continues it; here that is also a dedicated worker's request made
      // before its session's Network domain was on (this port does not
      // pause new targets, see CrPage), so it is reported from this event.
      if ('${request['url']}'.startsWith('data:')) {
        _sendMayFail(session, 'Fetch.continueRequest',
            {'requestId': event['requestId']});
        return;
      }
      _onRequest(session, _willBeSentFromPaused(event['requestId'], event),
          session, event);
      return;
    }
    if ('${request['url']}'.startsWith('data:')) return;
    final willBeSent = _willBeSent.remove(networkId);
    if (willBeSent != null) {
      _onRequest(willBeSent.session, willBeSent.event, session, event);
      return;
    }
    // The network stack restarted a request that was already continued:
    // continue it the same way again (but never a redirect, which shares
    // the id).
    final already = _requests[networkId]?.route?.alreadyContinuedParams;
    if (already != null && event['redirectedRequestId'] == null) {
      _sendMayFail(session, 'Fetch.continueRequest',
          {...already, 'requestId': event['requestId']});
      return;
    }
    _paused[networkId] = (session: session, event: event);
    // A dedicated worker runs before its session's Network domain is on
    // (this port does not pause new targets, see CrPage), so its first
    // requests may never get a requestWillBeSent. Rather than leave such a
    // request paused for good, report it from the paused event.
    Timer(const Duration(seconds: 1), () {
      final stale = _paused[networkId];
      if (stale == null || !identical(stale.event, event)) return;
      _paused.remove(networkId);
      _onRequest(
          session, _willBeSentFromPaused(networkId, event), session, event);
    });
  }

  /// The `Network.requestWillBeSent` a paused request would have had.
  static Map<String, dynamic> _willBeSentFromPaused(
          Object? requestId, Map<String, dynamic> paused) =>
      {
        'requestId': requestId,
        'request': paused['request'],
        'frameId': paused['frameId'],
        'type': paused['resourceType'],
      };

  void _onRequest(dynamic session, Map<String, dynamic> params,
      dynamic pausedSession, Map<String, dynamic>? paused) {
    // crNetworkManager.ts: data URLs fire no requests.
    final request = params['request'];
    if (request is Map && '${request['url']}'.startsWith('data:')) return;
    final requestId = params['requestId'] as String?;

    // A redirect reuses the same requestId: the hop that produced it is
    // finished here and the new hop is linked to it, which is what builds the
    // redirectedFrom/redirectedTo chain.
    CrRequest? previous;
    if (params['redirectResponse'] != null && requestId != null) {
      previous = _requests.remove(requestId);
      if (previous != null) {
        final redirect = CrResponse(session,
            {...params, 'response': params['redirectResponse']}, previous);
        redirect.setHttpVersion((params['redirectResponse']
            as Map<String, dynamic>?)?['protocol'] as String?);
        previous.response = redirect;
        emit('response', previous.response);
        previous.markFinished();
        emit('requestFinished', previous);
      }
    }

    // The CORS preflight comes from the network stack. With routes on,
    // upstream accepts it outright rather than let it reach the server.
    final initiator = params['initiator'];
    final pausedRequest = paused?['request'] as Map? ?? const {};
    if (paused != null &&
        pausedRequest['method'] == 'OPTIONS' &&
        initiator is Map &&
        initiator['type'] == 'preflight' &&
        userInterception) {
      final requestHeaders = pausedRequest['headers'] as Map? ?? const {};
      _sendMayFail(pausedSession, 'Fetch.fulfillRequest', {
        'requestId': paused['requestId'],
        'responseCode': 204,
        'responsePhrase': httpStatusText(204),
        'responseHeaders': [
          {
            'name': 'Access-Control-Allow-Origin',
            'value': '${requestHeaders['Origin'] ?? '*'}',
          },
          {
            'name': 'Access-Control-Allow-Methods',
            'value':
                '${requestHeaders['Access-Control-Request-Method'] ?? 'GET, POST, OPTIONS, DELETE'}',
          },
          {'name': 'Access-Control-Allow-Credentials', 'value': 'true'},
          if (requestHeaders['Access-Control-Request-Headers'] != null)
            {
              'name': 'Access-Control-Allow-Headers',
              'value': '${requestHeaders['Access-Control-Request-Headers']}',
            },
        ],
        'body': '',
      });
      return;
    }

    // A page's request without a frame (the preflight, without routes) is
    // the network stack's own: upstream pretends it never happened.
    // A worker's requests lack a frame on its own session; the paused event,
    // heard on the page's, names it.
    final frameId =
        params['frameId'] ?? paused?['frameId'] ?? _workerFrames[session];
    if (frameId == null && !isServiceWorker) {
      if (paused != null) {
        _sendMayFail(pausedSession, 'Fetch.continueRequest',
            {'requestId': paused['requestId']});
      }
      return;
    }

    Map<String, String>? headersOverride;
    var routed = false;
    if (paused != null) {
      if (previous != null || !userInterception) {
        // Redirects are not intercepted. Chromium does not keep header
        // overrides across a redirect, so they are applied again.
        final continued = previous?.route?.alreadyContinuedHeaders;
        if (continued != null) {
          final original = (pausedRequest['headers'] as Map? ?? const {})
              .map((key, value) => MapEntry('$key', '$value'));
          headersOverride = applyHeadersOverrides(original, continued)
            ..removeWhere((name, _) => name.toLowerCase() == 'cookie');
        }
        _sendMayFail(pausedSession, 'Fetch.continueRequest', {
          'requestId': paused['requestId'],
          if (headersOverride != null)
            'headers': [
              for (final entry in headersOverride.entries)
                {'name': entry.key, 'value': entry.value},
            ],
        });
      } else {
        routed = true;
      }
    }

    final req = CrRequest(params,
        paused: routed ? paused : null,
        headersOverride: headersOverride,
        frameId: frameId);
    if (previous != null) req.linkRedirect(previous);
    if (requestId != null) _requests[requestId] = req;
    CrRoute? route;
    if (routed) {
      route = CrRoute(pausedSession, paused!['requestId'] as String, req);
      req.route = route;
      // No extra info comes for an intercepted request: the paused headers
      // are what goes out, so allHeaders() can answer inside the handler.
      req.rawHeaders = (pausedRequest['headers'] as Map? ?? const {})
          .map((key, value) => MapEntry('$key', '$value'));
    }
    emit('request', req);
    if (route != null) emit('route', route);
  }

  static void _sendMayFail(
      dynamic session, String method, Map<String, dynamic> params) {
    (session.send(method, params) as Future<dynamic>)
        .catchError((Object _) => <String, dynamic>{});
  }

  void _onResponseReceived(dynamic session, Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    var req = requestId != null ? _requests[requestId] : null;
    // A frame request a service worker answered is never paused: report it
    // now (crNetworkManager.ts#_onResponseReceived).
    final response0 = params['response'] as Map? ?? const {};
    if (req == null &&
        requestId != null &&
        response0['fromServiceWorker'] == true) {
      final willBeSent = _willBeSent.remove(requestId);
      if (willBeSent != null) {
        _onRequest(willBeSent.session, willBeSent.event, null, null);
        req = _requests[requestId];
      }
    }
    if (req == null) return;
    final res = CrResponse(session, params, req);
    final response = params['response'] as Map<String, dynamic>? ?? const {};

    final ip = response['remoteIPAddress'];
    final port = response['remotePort'];
    if (ip is String && port is num) {
      res.remoteAddr = CoreRemoteAddr(ipAddress: ip, port: port.toInt());
    }
    final security = response['securityDetails'];
    if (security is Map) {
      res.securityDetails = CoreSecurityDetails(
        protocol: security['protocol'] as String?,
        subjectName: security['subjectName'] as String?,
        issuer: security['issuer'] as String?,
        validFrom: (security['validFrom'] as num?)?.toDouble(),
        validTo: (security['validTo'] as num?)?.toDouble(),
      );
    }
    res.fromServiceWorker = response['fromServiceWorker'] == true;
    res.setHttpVersion(response['protocol'] as String?);

    req.timing = _timingFrom(response, req);
    req.response = res;
    emit('response', res);
  }

  /// Ports `crNetworkManager.ts:385`. CDP reports phases in milliseconds
  /// relative to `requestTime`, which is a monotonic clock; the epoch start
  /// comes from the wall time on the requestWillBeSent event.
  CoreResourceTiming _timingFrom(
      Map<String, dynamic> response, CrRequest request) {
    final wallTime = (request.params['wallTime'] as num?)?.toDouble();
    final timestamp = (request.params['timestamp'] as num?)?.toDouble();
    final timing = response['timing'];
    if (timing is! Map || wallTime == null || timestamp == null) {
      return CoreResourceTiming(
          startTime: wallTime == null ? -1 : wallTime * 1000);
    }
    double at(String name) => (timing[name] as num?)?.toDouble() ?? -1;
    final requestTime = (timing['requestTime'] as num?)?.toDouble() ?? 0;
    return CoreResourceTiming(
      startTime: (requestTime - timestamp + wallTime) * 1000,
      domainLookupStart: at('dnsStart'),
      domainLookupEnd: at('dnsEnd'),
      connectStart: at('connectStart'),
      secureConnectionStart: at('sslStart'),
      connectEnd: at('connectEnd'),
      requestStart: at('sendStart'),
      responseStart: at('receiveHeadersEnd'),
    );
  }

  void _onLoadingFinished(Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    final req = requestId != null ? _requests.remove(requestId) : null;
    if (req == null) return;
    final transferSize = (params['encodedDataLength'] as num?)?.toInt() ?? -1;
    req.sizes = CoreResourceSizes(
      requestBodySize: req.postDataBuffer?.length ?? 0,
      responseBodySize: transferSize,
      transferSize: transferSize,
    );
    req.markFinished();
    emit('requestFinished', req);
  }

  void _onLoadingFailed(dynamic session, Map<String, dynamic> params) {
    final requestId = params['requestId'] as String?;
    // Failed before it could be paused: report it, then its failure.
    if (requestId != null && !_requests.containsKey(requestId)) {
      final willBeSent = _willBeSent.remove(requestId);
      if (willBeSent != null) {
        _onRequest(willBeSent.session, willBeSent.event, null, null);
      }
    }
    final req = requestId != null ? _requests.remove(requestId) : null;
    if (req == null) return;
    req.markFinished(params['errorText'] as String? ??
        params['blockedReason'] as String? ??
        'net::ERR_FAILED');
    emit('requestFailed', req);
  }
}
