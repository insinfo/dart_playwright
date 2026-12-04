import 'core_request.dart';

/// Represents a route interception in the core engine.
abstract class CoreRoute {
  CoreRequest get request;

  /// Continue the request, optionally rewriting it on the way out.
  ///
  /// Header names keep the casing given here; a name that collides with one
  /// the request already carries replaces it.
  Future<void> continue_({
    String? url,
    String? method,
    Map<String, String>? headers,
    List<int>? postData,
  });

  /// Fulfill the request with the given response.
  Future<void> fulfill({
    int status = 200,
    Map<String, String>? headers,
    List<int>? bodyBytes,
  });

  /// Decline this route so the next matching handler gets it.
  ///
  /// Handlers run newest first, the way upstream orders them; when the last
  /// one falls back, the request continues untouched. Unlike every other
  /// method here, this touches no protocol at all — it only moves the request
  /// along the chain the page built.
  Future<void> fallback();

  /// Set by the page to the continuation of the handler chain.
  set onFallback(void Function()? callback);

  /// Abort the request.
  ///
  /// [errorCode] is one of the codes upstream documents (`aborted`,
  /// `accessdenied`, `addressunreachable`, `blockedbyclient`,
  /// `blockedbyresponse`, `connectionaborted`, `connectionclosed`,
  /// `connectionfailed`, `connectionrefused`, `connectionreset`,
  /// `internetdisconnected`, `namenotresolved`, `timedout`, `failed`); each
  /// driver maps it onto whatever its engine understands.
  Future<void> abort([String errorCode = 'failed']);
}

/// Maps an upstream error code onto the engine-specific spelling.
///
/// Ports the three tables in `crNetworkManager.ts:745`,
/// `wkInterceptableRequest.ts:28` and `ffNetworkManager.ts:272`. Firefox has
/// no table at all upstream — Juggler takes the API string verbatim.
class RouteErrorCodes {
  /// Chromium `Fetch.failRequest { errorReason }`.
  static const chromium = <String, String>{
    'aborted': 'Aborted',
    'accessdenied': 'AccessDenied',
    'addressunreachable': 'AddressUnreachable',
    'blockedbyclient': 'BlockedByClient',
    'blockedbyresponse': 'BlockedByResponse',
    'connectionaborted': 'ConnectionAborted',
    'connectionclosed': 'ConnectionClosed',
    'connectionfailed': 'ConnectionFailed',
    'connectionrefused': 'ConnectionRefused',
    'connectionreset': 'ConnectionReset',
    'internetdisconnected': 'InternetDisconnected',
    'namenotresolved': 'NameNotResolved',
    'timedout': 'TimedOut',
    'failed': 'Failed',
  };

  /// WebKit `Network.interceptRequestWithError { errorType }`. WebKit only
  /// distinguishes four outcomes, so most codes collapse onto `General`.
  static const webkit = <String, String>{
    'aborted': 'Cancellation',
    'accessdenied': 'AccessControl',
    'addressunreachable': 'General',
    'blockedbyclient': 'Cancellation',
    'blockedbyresponse': 'General',
    'connectionaborted': 'General',
    'connectionclosed': 'General',
    'connectionfailed': 'General',
    'connectionrefused': 'General',
    'connectionreset': 'General',
    'internetdisconnected': 'General',
    'namenotresolved': 'General',
    'timedout': 'Timeout',
    'failed': 'General',
  };

  /// Looks [errorCode] up in [table], throwing the way upstream asserts.
  static String resolve(Map<String, String> table, String errorCode) {
    final mapped = table[errorCode.toLowerCase()];
    if (mapped == null) {
      throw ArgumentError.value(errorCode, 'errorCode',
          'Unknown error code. Expected one of: ${table.keys.join(', ')}');
    }
    return mapped;
  }
}

/// network.ts#STATUS_TEXTS: the reason phrase a fulfilled response gets.
const Map<int, String> _statusTexts = {
  100: 'Continue',
  101: 'Switching Protocols',
  102: 'Processing',
  103: 'Early Hints',
  200: 'OK',
  201: 'Created',
  202: 'Accepted',
  203: 'Non-Authoritative Information',
  204: 'No Content',
  205: 'Reset Content',
  206: 'Partial Content',
  207: 'Multi-Status',
  208: 'Already Reported',
  226: 'IM Used',
  300: 'Multiple Choices',
  301: 'Moved Permanently',
  302: 'Found',
  303: 'See Other',
  304: 'Not Modified',
  305: 'Use Proxy',
  306: 'Switch Proxy',
  307: 'Temporary Redirect',
  308: 'Permanent Redirect',
  400: 'Bad Request',
  401: 'Unauthorized',
  402: 'Payment Required',
  403: 'Forbidden',
  404: 'Not Found',
  405: 'Method Not Allowed',
  406: 'Not Acceptable',
  407: 'Proxy Authentication Required',
  408: 'Request Timeout',
  409: 'Conflict',
  410: 'Gone',
  411: 'Length Required',
  412: 'Precondition Failed',
  413: 'Payload Too Large',
  414: 'URI Too Long',
  415: 'Unsupported Media Type',
  416: 'Range Not Satisfiable',
  417: 'Expectation Failed',
  418: "I'm a teapot",
  421: 'Misdirected Request',
  422: 'Unprocessable Entity',
  423: 'Locked',
  424: 'Failed Dependency',
  425: 'Too Early',
  426: 'Upgrade Required',
  428: 'Precondition Required',
  429: 'Too Many Requests',
  431: 'Request Header Fields Too Large',
  451: 'Unavailable For Legal Reasons',
  500: 'Internal Server Error',
  501: 'Not Implemented',
  502: 'Bad Gateway',
  503: 'Service Unavailable',
  504: 'Gateway Timeout',
  505: 'HTTP Version Not Supported',
  506: 'Variant Also Negotiates',
  507: 'Insufficient Storage',
  508: 'Loop Detected',
  510: 'Not Extended',
  511: 'Network Authentication Required',
};

/// network.ts#statusText: the standard phrase of [status], or `Unknown`.
String httpStatusText(int status) => _statusTexts[status] ?? 'Unknown';

/// network.ts#FORBIDDEN_HEADER_NAMES: request headers a page script cannot
/// set, and which `route.continue` therefore cannot override either.
const Set<String> _forbiddenHeaderNames = {
  'accept-charset',
  'accept-encoding',
  'access-control-request-headers',
  'access-control-request-method',
  'connection',
  'content-length',
  'cookie',
  'date',
  'dnt',
  'expect',
  'host',
  'keep-alive',
  'origin',
  'referer',
  'set-cookie',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'via',
};

/// network.ts#isForbiddenHeader.
bool isForbiddenHeader(String name, [String? value]) {
  final lower = name.toLowerCase();
  if (_forbiddenHeaderNames.contains(lower)) return true;
  if (lower.startsWith('proxy-') || lower.startsWith('sec-')) return true;
  if (lower == 'x-http-method' ||
      lower == 'x-http-method-override' ||
      lower == 'x-method-override') {
    if (value != null &&
        const {'CONNECT', 'TRACE', 'TRACK'}.contains(value.toUpperCase())) {
      return true;
    }
  }
  return false;
}

/// network.ts#mergeHeaders: later lists win, names compared without case,
/// and the last spelling of a name is the one kept.
Map<String, String> mergeHeaders(Iterable<Map<String, String>?> lists) {
  final values = <String, String>{};
  final spelling = <String, String>{};
  for (final list in lists) {
    if (list == null) continue;
    list.forEach((name, value) {
      final lower = name.toLowerCase();
      spelling[lower] = name;
      values[lower] = value;
    });
  }
  return {
    for (final entry in values.entries) spelling[entry.key]!: entry.value,
  };
}

/// network.ts#applyHeadersOverrides: the overrides a page could have set,
/// plus the forbidden headers of [original], which always go out unchanged.
Map<String, String> applyHeadersOverrides(
    Map<String, String> original, Map<String, String> overrides) {
  final forbidden = {
    for (final entry in original.entries)
      if (isForbiddenHeader(entry.key, entry.value)) entry.key: entry.value,
  };
  final allowed = {
    for (final entry in overrides.entries)
      if (!isForbiddenHeader(entry.key, entry.value)) entry.key: entry.value,
  };
  return mergeHeaders([allowed, forbidden]);
}
