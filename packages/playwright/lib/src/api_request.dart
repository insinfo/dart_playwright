import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, TargetClosedException, PlaywrightTimeoutException;

import 'browser_context.dart';
import 'browser_type.dart' show ProxySettings;
import 'network.dart';

/// Credentials for HTTP authentication of an [APIRequestContext].
///
/// `origin` restricts them to one `scheme://host:port`. `send` is
/// `unauthorized` (the default: wait for a `401` with a `WWW-Authenticate:
/// Basic` challenge, then retry with them) or `always` (send the
/// `Authorization` header up front).
typedef HttpCredentials = ({
  String username,
  String password,
  String? origin,
  String? send,
});

/// One file of a `multipart` body.
typedef FilePayload = ({String name, String mimeType, List<int> buffer});

/// Timings of an [APIResponse], in milliseconds.
///
/// `startTime` is milliseconds since the epoch; the rest are relative to it,
/// and `-1` marks what `dart:io` does not expose (DNS and TLS phases are not
/// observable through `HttpClient`).
typedef APIResponseTiming = ({
  double startTime,
  double domainLookupStart,
  double domainLookupEnd,
  double connectStart,
  double secureConnectionStart,
  double connectEnd,
  double requestStart,
  double responseStart,
  double responseEnd,
});

/// The response to an [APIRequestContext] call.
///
/// The body is read eagerly, so [body], [text] and [json] never touch the
/// network again; they are synchronous here, where upstream's return
/// promises. After [dispose] they throw `Response has been disposed`, as
/// upstream's do.
abstract class APIResponse {
  /// The final URL, after redirects.
  String url();

  /// HTTP status code.
  int status();

  /// HTTP status text.
  String statusText();

  /// Whether the status is in the 200-299 range.
  bool ok();

  /// Response headers, with lower-cased names. Repeated headers are joined
  /// with `, `, except `set-cookie`, which is joined with a newline.
  Map<String, String> headers();

  /// Response headers, one entry per value, preserving repeats.
  List<HeaderEntry> headersArray();

  /// The raw response body.
  List<int> body();

  /// The body decoded as UTF-8.
  String text();

  /// The body parsed as JSON.
  dynamic json();

  /// The address the response came from, or null when unknown.
  Future<RemoteAddr?> serverAddr();

  /// The TLS details of an `https` response, or null for plain HTTP.
  Future<SecurityDetails?> securityDetails();

  /// When the request was sent and when its response arrived.
  APIResponseTiming timing();

  /// Releases the body; reading it afterwards throws.
  Future<void> dispose();
}

class APIResponseImpl implements APIResponse {
  final String _url;
  final int _status;
  final String _statusText;
  final List<HeaderEntry> _headers;
  List<int>? _body;
  final RemoteAddr? _serverAddr;
  final SecurityDetails? _securityDetails;
  final APIResponseTiming? _timing;

  /// Upstream's fetch log (server/fetch.ts#_sendRequest): `→ GET <url>` and
  /// the request headers, then `← 404 Not Found` and the response headers,
  /// for every hop of the request. `expect(response).toBeOK()` prints it.
  final List<String> fetchLog;

  APIResponseImpl({
    required String url,
    required int status,
    required String statusText,
    required List<HeaderEntry> headers,
    required List<int> body,
    RemoteAddr? serverAddr,
    SecurityDetails? securityDetails,
    APIResponseTiming? timing,
    this.fetchLog = const [],
  })  : _url = url,
        _status = status,
        _statusText = statusText,
        _headers = headers,
        _body = body,
        _serverAddr = serverAddr,
        _securityDetails = securityDetails,
        _timing = timing;

  @override
  String url() => _url;

  @override
  int status() => _status;

  @override
  String statusText() => _statusText;

  @override
  bool ok() => _status >= 200 && _status < 300;

  @override
  Map<String, String> headers() {
    final grouped = <String, List<String>>{};
    for (final entry in _headers) {
      grouped.putIfAbsent(entry.name.toLowerCase(), () => []).add(entry.value);
    }
    return {
      for (final entry in grouped.entries)
        entry.key: entry.value.join(entry.key == 'set-cookie' ? '\n' : ', '),
    };
  }

  @override
  List<HeaderEntry> headersArray() => List.unmodifiable(_headers);

  @override
  List<int> body() {
    final body = _body;
    if (body == null) throw PlaywrightException('Response has been disposed');
    return body;
  }

  @override
  String text() => utf8.decode(body());

  @override
  dynamic json() => jsonDecode(text());

  @override
  Future<RemoteAddr?> serverAddr() async => _serverAddr;

  @override
  Future<SecurityDetails?> securityDetails() async => _securityDetails;

  @override
  APIResponseTiming timing() =>
      _timing ??
      (
        startTime: -1,
        domainLookupStart: -1,
        domainLookupEnd: -1,
        connectStart: -1,
        secureConnectionStart: -1,
        connectEnd: -1,
        requestStart: -1,
        responseStart: -1,
        responseEnd: -1,
      );

  @override
  Future<void> dispose() async {
    _body = null;
  }

  @override
  String toString() => 'APIResponse($_status $_statusText $_url)';
}

/// Makes HTTP requests that behave like the browser's, without a page.
///
/// When it comes from [BrowserContext.request] it shares that context's
/// cookie jar in both directions: cookies stored in the context are sent, and
/// `Set-Cookie` on the response is written back, so a session established
/// here is visible to the pages and the other way round. A standalone one
/// (`playwright.request.newContext`) keeps a jar of its own.
///
/// Every verb takes the same options as [fetch]. Not implemented: client
/// certificates and the `tracing` of a standalone context.
abstract class APIRequestContext {
  /// Send a request with an arbitrary method.
  ///
  /// At most one body may be given: [data] (a String, a byte list, or any
  /// other value, which is JSON-encoded), [form] (URL-encoded) or
  /// [multipart] (`multipart/form-data`; each value a String, a number, a
  /// bool or a [FilePayload]). [params] is appended to the query string.
  ///
  /// [failOnStatusCode] throws on a status outside 2xx/3xx. [maxRedirects]
  /// caps the redirects followed (20 by default, 0 returns the redirect
  /// itself). [maxRetries] retries a request whose connection was reset.
  /// [ignoreHTTPSErrors] accepts invalid certificates for this call alone.
  Future<APIResponse> fetch(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? data,
    Map<String, Object>? form,
    Map<String, Object>? multipart,
    Map<String, Object>? params,
    Duration? timeout,
    bool? failOnStatusCode,
    bool? ignoreHTTPSErrors,
    int? maxRedirects,
    int? maxRetries,
  });

  Future<APIResponse> get(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  Future<APIResponse> head(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  Future<APIResponse> delete(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  Future<APIResponse> post(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  Future<APIResponse> put(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  Future<APIResponse> patch(String url,
      {Map<String, String>? headers,
      Object? data,
      Map<String, Object>? form,
      Map<String, Object>? multipart,
      Map<String, Object>? params,
      Duration? timeout,
      bool? failOnStatusCode,
      bool? ignoreHTTPSErrors,
      int? maxRedirects,
      int? maxRetries});

  /// The cookies (and, for a standalone context, the origins it was created
  /// with) as a storage state; for [BrowserContext.request] this is the
  /// context's own [BrowserContext.storageState]. Written to [path] as JSON
  /// when given.
  Future<Map<String, dynamic>> storageState({String? path, bool indexedDB});

  /// Closes the underlying HTTP client. Every call afterwards throws, with
  /// [reason] as the message when one is given.
  Future<void> dispose({String? reason});
}

/// A request body ready to be sent.
typedef _Payload = ({List<int>? bytes, String? contentType});

class APIRequestContextImpl implements APIRequestContext {
  final String? Function() _baseURL;
  final Map<String, String> Function() _extraHTTPHeaders;
  final bool _ignoreHTTPSErrors;
  final Duration _defaultTimeout;
  final bool _failOnStatusCode;
  final int? _maxRedirects;
  final String? _userAgent;
  final HttpCredentials? Function() _httpCredentials;
  final ProxySettings? _proxy;

  /// The browser context to exchange cookies with, when there is one.
  final BrowserContext? _cookieOwner;

  /// The jar of a standalone context, in the same shape the browser
  /// contexts use.
  final List<Map<String, dynamic>> _jar = [];

  /// The origins a standalone context was created with; upstream hands them
  /// back unchanged from `storageState`.
  final List<Map<String, dynamic>> _origins = [];

  final _clients = <bool, HttpClient>{};
  bool _disposed = false;
  String? _closeReason;

  APIRequestContextImpl({
    String? baseURL,
    Map<String, String>? extraHTTPHeaders,
    bool ignoreHTTPSErrors = false,
    Duration timeout = const Duration(seconds: 30),
    BrowserContext? cookieOwner,
    bool failOnStatusCode = false,
    int? maxRedirects,
    String? userAgent,
    HttpCredentials? httpCredentials,
    ProxySettings? proxy,
    Map<String, dynamic>? storageState,
    String? Function()? baseURLProvider,
    Map<String, String> Function()? extraHTTPHeadersProvider,
    HttpCredentials? Function()? httpCredentialsProvider,
  })  : _baseURL = baseURLProvider ?? (() => baseURL),
        _extraHTTPHeaders =
            extraHTTPHeadersProvider ?? (() => extraHTTPHeaders ?? const {}),
        _ignoreHTTPSErrors = ignoreHTTPSErrors,
        _defaultTimeout = timeout,
        _cookieOwner = cookieOwner,
        _failOnStatusCode = failOnStatusCode,
        _maxRedirects = maxRedirects,
        _userAgent = userAgent,
        _httpCredentials = httpCredentialsProvider ?? (() => httpCredentials),
        _proxy = proxy {
    if (storageState != null) {
      for (final cookie in (storageState['cookies'] as List? ?? const [])) {
        _jar.add(Map<String, dynamic>.from(cookie as Map));
      }
      for (final origin in (storageState['origins'] as List? ?? const [])) {
        _origins.add(Map<String, dynamic>.from(origin as Map));
      }
    }
  }

  HttpClient _client(bool ignoreHTTPSErrors) =>
      _clients.putIfAbsent(ignoreHTTPSErrors, () {
        final client = HttpClient();
        if (ignoreHTTPSErrors) {
          client.badCertificateCallback = (_, __, ___) => true;
        }
        final proxy = _proxy;
        if (proxy != null) {
          final server = proxy.server.contains('://')
              ? Uri.parse(proxy.server)
              : Uri.parse('http://${proxy.server}');
          final bypass = (proxy.bypass ?? '')
              .split(',')
              .map((host) => host.trim())
              .where((host) => host.isNotEmpty)
              .toList();
          client.findProxy = (uri) {
            final skip = bypass.any((host) =>
                uri.host == host ||
                (host.startsWith('.') && uri.host.endsWith(host)));
            return skip ? 'DIRECT' : 'PROXY ${server.host}:${server.port}';
          };
          if (proxy.username != null) {
            client.addProxyCredentials(
                server.host,
                server.port,
                '',
                HttpClientBasicCredentials(
                    proxy.username!, proxy.password ?? ''));
          }
        }
        // Redirects and cookies are handled here, not by the client, so that
        // every hop reads and writes the shared jar.
        return client;
      });

  Uri _resolve(String url, Map<String, Object>? params) {
    final base = _baseURL();
    var uri = base == null ? Uri.parse(url) : Uri.parse(base).resolve(url);
    if (params != null && params.isNotEmpty) {
      uri = uri.replace(queryParameters: {
        ...uri.queryParameters,
        for (final entry in params.entries) entry.key: '${entry.value}',
      });
    }
    return uri;
  }

  _Payload _payload(
      Object? data, Map<String, Object>? form, Map<String, Object>? multipart) {
    final given = [data, form, multipart].where((v) => v != null).length;
    if (given > 1) {
      throw ArgumentError(
          'Only one of \'data\', \'form\' or \'multipart\' can be specified');
    }
    if (form != null) {
      return (
        bytes: utf8.encode(form.entries
            .map((e) =>
                '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}')
            .join('&')),
        contentType: 'application/x-www-form-urlencoded',
      );
    }
    if (multipart != null) return _multipart(multipart);
    if (data == null) return (bytes: null, contentType: null);
    if (data is String) {
      return (bytes: utf8.encode(data), contentType: 'text/plain');
    }
    if (data is List<int>) {
      return (bytes: data, contentType: 'application/octet-stream');
    }
    return (
      bytes: utf8.encode(jsonEncode(data)),
      contentType: 'application/json',
    );
  }

  static final _random = Random();

  _Payload _multipart(Map<String, Object> fields) {
    final boundary = '----playwrightFormBoundary'
        '${List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join()}';
    final out = BytesBuilder();
    for (final entry in fields.entries) {
      out.add(utf8.encode('--$boundary\r\n'));
      final value = entry.value;
      if (value is ({String name, String mimeType, List<int> buffer})) {
        out.add(utf8.encode('Content-Disposition: form-data; '
            'name="${entry.key}"; filename="${value.name}"\r\n'
            'Content-Type: ${value.mimeType}\r\n\r\n'));
        out.add(value.buffer);
      } else {
        out.add(utf8.encode(
            'Content-Disposition: form-data; name="${entry.key}"\r\n\r\n'
            '$value'));
      }
      out.add(utf8.encode('\r\n'));
    }
    out.add(utf8.encode('--$boundary--\r\n'));
    return (
      bytes: out.takeBytes(),
      contentType: 'multipart/form-data; boundary=$boundary',
    );
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw TargetClosedException(_closeReason ?? 'Request context disposed.');
    }
  }

  @override
  Future<APIResponse> fetch(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? data,
    Map<String, Object>? form,
    Map<String, Object>? multipart,
    Map<String, Object>? params,
    Duration? timeout,
    bool? failOnStatusCode,
    bool? ignoreHTTPSErrors,
    int? maxRedirects,
    int? maxRetries,
  }) async {
    _checkNotDisposed();
    final payload = _payload(data, form, multipart);
    final retries = maxRetries ?? 0;
    if (retries < 0) {
      throw ArgumentError('\'maxRetries\' must be greater than or equal to 0');
    }
    final redirects = maxRedirects ?? _maxRedirects ?? 20;
    if (redirects < 0) {
      throw ArgumentError(
          '\'maxRedirects\' must be greater than or equal to 0');
    }
    final effectiveTimeout = timeout ?? _defaultTimeout;
    final uri = _resolve(url, params);

    var backoff = const Duration(milliseconds: 250);
    APIResponseImpl response;
    for (var attempt = 0;; attempt++) {
      try {
        final sending = _send(
          uri,
          method.toUpperCase(),
          headers ?? const {},
          payload,
          ignoreHTTPSErrors ?? _ignoreHTTPSErrors,
          redirects,
        );
        response = effectiveTimeout == Duration.zero
            ? await sending
            : await sending.timeout(effectiveTimeout,
                // server/fetch.ts: the progress's message, which the API
                // call (`route.fetch`, ...) names.
                onTimeout: () => throw PlaywrightTimeoutException(
                    'Timeout ${effectiveTimeout.inMilliseconds}ms exceeded.',
                    timeout: effectiveTimeout));
        break;
      } on SocketException catch (error) {
        if (retries == 0) rethrow;
        if (attempt == retries) {
          throw PlaywrightException(
              'Failed after ${attempt + 1} attempt(s): $error');
        }
        // Upstream retries a reset connection only.
        final message =
            '${error.osError?.message ?? error.message}'.toLowerCase();
        if (!message.contains('reset')) rethrow;
        await Future<void>.delayed(backoff);
        backoff *= 2;
      }
    }

    if ((failOnStatusCode ?? _failOnStatusCode) &&
        (response.status() < 200 || response.status() >= 400)) {
      var text = '';
      final body = response.body();
      if (body.length <= 1000) {
        final decoded = utf8.decode(body, allowMalformed: true);
        if (!decoded.contains('�')) text = '\nResponse text:\n$decoded';
      }
      throw PlaywrightException(
          '${response.status()} ${response.statusText()}$text');
    }
    return response;
  }

  static const _redirectStatuses = {301, 302, 303, 307, 308};

  Future<APIResponseImpl> _send(
    Uri firstUri,
    String firstMethod,
    Map<String, String> callHeaders,
    _Payload firstPayload,
    bool ignoreHTTPSErrors,
    int maxRedirects,
  ) async {
    var uri = firstUri;
    var method = firstMethod;
    var payload = firstPayload;
    var redirectsLeft = maxRedirects;
    var authenticated = false;
    final startTime = DateTime.now().millisecondsSinceEpoch.toDouble();
    final clock = Stopwatch()..start();
    final fetchLog = <String>[];

    while (true) {
      final credentials = _httpCredentials();
      final matchingCredentials = credentials != null &&
              (credentials.origin == null ||
                  credentials.origin!.toLowerCase() == uri.origin.toLowerCase())
          ? credentials
          : null;

      final request = await _client(ignoreHTTPSErrors).openUrl(method, uri);
      request.followRedirects = false;
      final userAgent = _userAgent;
      if (userAgent != null) {
        request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      }
      final merged = <String, String>{..._extraHTTPHeaders(), ...callHeaders};
      var hasContentType = false;
      var hasCookie = false;
      var hasAuthorization = false;
      for (final entry in merged.entries) {
        final lower = entry.key.toLowerCase();
        if (lower == 'content-type') hasContentType = true;
        if (lower == 'cookie') hasCookie = true;
        if (lower == 'authorization') hasAuthorization = true;
        request.headers.set(entry.key, entry.value, preserveHeaderCase: true);
      }
      final bytes = payload.bytes;
      if (bytes != null && !hasContentType && payload.contentType != null) {
        request.headers
            .set(HttpHeaders.contentTypeHeader, payload.contentType!);
      }
      if (!hasCookie) {
        final cookieHeader = await _cookieHeaderFor(uri);
        if (cookieHeader != null) {
          request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
        }
      }
      if (!hasAuthorization &&
          matchingCredentials != null &&
          (authenticated || matchingCredentials.send == 'always')) {
        request.headers.set(
            HttpHeaders.authorizationHeader,
            'Basic ${base64Encode(utf8.encode('${matchingCredentials.username}:'
                '${matchingCredentials.password}'))}');
      }
      fetchLog.add('→ $method $uri');
      request.headers.forEach((name, values) {
        for (final value in values) {
          fetchLog.add('  $name: $value');
        }
      });
      final requestStart = clock.elapsedMicroseconds / 1000;
      if (bytes != null) {
        // server/fetch.ts sets content-length from the body. `HttpClient`
        // gives a GET or HEAD a zero one by default, which a body exceeds.
        request.contentLength = bytes.length;
        request.add(bytes);
      }

      final response = await request.close();
      final responseStart = clock.elapsedMicroseconds / 1000;
      final headerEntries = <HeaderEntry>[];
      response.headers.forEach((name, values) {
        for (final value in values) {
          headerEntries.add((name: name, value: value));
        }
      });
      fetchLog.add('← ${response.statusCode} ${response.reasonPhrase}');
      for (final entry in headerEntries) {
        fetchLog.add('  ${entry.name}: ${entry.value}');
      }
      final body = <int>[];
      await for (final chunk in response) {
        body.addAll(chunk);
      }
      final responseEnd = clock.elapsedMicroseconds / 1000;
      await _storeCookies(uri, response.cookies);

      // A Basic challenge is answered once with the credentials, the way
      // upstream's `send: 'unauthorized'` does.
      if (response.statusCode == 401 &&
          !authenticated &&
          !hasAuthorization &&
          matchingCredentials != null &&
          matchingCredentials.send != 'always' &&
          (response.headers.value(HttpHeaders.wwwAuthenticateHeader) ?? '')
              .toLowerCase()
              .startsWith('basic')) {
        authenticated = true;
        continue;
      }

      final location = response.headers.value(HttpHeaders.locationHeader);
      if (_redirectStatuses.contains(response.statusCode) &&
          location != null &&
          maxRedirects > 0) {
        if (redirectsLeft == 0) {
          throw PlaywrightException('Max redirect count exceeded');
        }
        redirectsLeft--;
        final status = response.statusCode;
        if (status == 303 && method != 'GET' && method != 'HEAD' ||
            (status == 301 || status == 302) && method == 'POST') {
          method = 'GET';
          payload = (bytes: null, contentType: null);
        }
        uri = uri.resolve(location);
        continue;
      }

      final connection = response.connectionInfo;
      final certificate = response.certificate;
      return APIResponseImpl(
        url: uri.toString(),
        status: response.statusCode,
        statusText: response.reasonPhrase,
        headers: headerEntries,
        body: body,
        fetchLog: fetchLog,
        serverAddr: connection == null
            ? null
            : (
                ipAddress: connection.remoteAddress.address,
                port: connection.remotePort,
              ),
        securityDetails: certificate == null
            ? null
            : (
                protocol: null,
                subjectName: certificate.subject,
                issuer: certificate.issuer,
                validFrom:
                    certificate.startValidity.millisecondsSinceEpoch / 1000,
                validTo: certificate.endValidity.millisecondsSinceEpoch / 1000,
              ),
        timing: (
          startTime: startTime,
          domainLookupStart: -1,
          domainLookupEnd: -1,
          connectStart: -1,
          secureConnectionStart: -1,
          connectEnd: -1,
          requestStart: requestStart,
          responseStart: responseStart,
          responseEnd: responseEnd,
        ),
      );
    }
  }

  Future<List<Map<String, dynamic>>> _cookies() async {
    final owner = _cookieOwner;
    if (owner != null) return owner.cookies();
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    _jar.removeWhere((cookie) {
      final expires = (cookie['expires'] as num?) ?? -1;
      return expires != -1 && expires <= now;
    });
    return _jar;
  }

  /// The `Cookie` header for [uri], taken from the browser context so an API
  /// call sees the same session the pages do.
  Future<String?> _cookieHeaderFor(Uri uri) async {
    final matching = <String>[];
    for (final cookie in await _cookies()) {
      // Only a *leading* dot is the wildcard marker; replaceFirst('.', '')
      // would turn 127.0.0.1 into 1270.0.1.
      var domain = cookie['domain'] as String? ?? '';
      if (domain.startsWith('.')) domain = domain.substring(1);
      if (domain.isNotEmpty &&
          uri.host != domain &&
          !uri.host.endsWith('.$domain')) {
        continue;
      }
      final path = cookie['path'] as String? ?? '/';
      if (!uri.path.startsWith(path)) continue;
      if (cookie['secure'] == true && uri.scheme != 'https') continue;
      matching.add('${cookie['name']}=${cookie['value']}');
    }
    return matching.isEmpty ? null : matching.join('; ');
  }

  /// Writes `Set-Cookie` back into the browser context, or into the jar of a
  /// standalone context.
  Future<void> _storeCookies(Uri uri, List<Cookie> cookies) async {
    if (cookies.isEmpty) return;
    final parsed = [
      for (final cookie in cookies)
        {
          'name': cookie.name,
          'value': cookie.value,
          'domain': cookie.domain ?? uri.host,
          'path': cookie.path ?? '/',
          'expires': cookie.expires != null
              ? cookie.expires!.millisecondsSinceEpoch / 1000
              : cookie.maxAge != null
                  ? DateTime.now().millisecondsSinceEpoch / 1000 +
                      cookie.maxAge!
                  : -1,
          'httpOnly': cookie.httpOnly,
          'secure': cookie.secure,
          'sameSite': switch (cookie.sameSite) {
            SameSite.strict => 'Strict',
            SameSite.none => 'None',
            _ => 'Lax',
          },
        },
    ];
    final owner = _cookieOwner;
    if (owner != null) {
      await owner.addCookies(parsed);
      return;
    }
    for (final cookie in parsed) {
      _jar.removeWhere((existing) =>
          existing['name'] == cookie['name'] &&
          existing['domain'] == cookie['domain'] &&
          existing['path'] == cookie['path']);
      _jar.add(cookie);
    }
  }

  @override
  Future<Map<String, dynamic>> storageState(
      {String? path, bool indexedDB = false}) async {
    _checkNotDisposed();
    final owner = _cookieOwner;
    final Map<String, dynamic> state = owner != null
        ? await owner.storageState(indexedDB: indexedDB)
        : {
            'cookies': [
              for (final c in await _cookies()) {...c}
            ],
            'origins': [
              for (final o in _origins) {...o}
            ],
          };
    if (path != null) {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file
          .writeAsString(const JsonEncoder.withIndent('  ').convert(state));
    }
    return state;
  }

  @override
  Future<APIResponse> get(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'GET',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<APIResponse> head(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'HEAD',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<APIResponse> delete(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'DELETE',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<APIResponse> post(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'POST',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<APIResponse> put(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'PUT',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<APIResponse> patch(String url,
          {Map<String, String>? headers,
          Object? data,
          Map<String, Object>? form,
          Map<String, Object>? multipart,
          Map<String, Object>? params,
          Duration? timeout,
          bool? failOnStatusCode,
          bool? ignoreHTTPSErrors,
          int? maxRedirects,
          int? maxRetries}) =>
      fetch(url,
          method: 'PATCH',
          headers: headers,
          data: data,
          form: form,
          multipart: multipart,
          params: params,
          timeout: timeout,
          failOnStatusCode: failOnStatusCode,
          ignoreHTTPSErrors: ignoreHTTPSErrors,
          maxRedirects: maxRedirects,
          maxRetries: maxRetries);

  @override
  Future<void> dispose({String? reason}) async {
    _closeReason = reason;
    _disposed = true;
    for (final client in _clients.values) {
      client.close(force: true);
    }
    _clients.clear();
  }
}

/// Creates standalone [APIRequestContext]s, reached as `playwright.request`.
class APIRequest {
  const APIRequest();

  /// A request context that shares nothing with a browser.
  ///
  /// [baseURL] is resolved against every relative URL,
  /// [extraHTTPHeaders] go on every request, and [ignoreHTTPSErrors] accepts
  /// self-signed certificates. [storageState] seeds the cookie jar: a map in
  /// the shape [BrowserContext.storageState] returns, or the path of a JSON
  /// file holding one. [failOnStatusCode] and [maxRedirects] are the
  /// defaults of every call; [httpCredentials], [userAgent] and [proxy]
  /// apply to all of them. Client certificates are not supported.
  Future<APIRequestContext> newContext({
    String? baseURL,
    Map<String, String>? extraHTTPHeaders,
    bool ignoreHTTPSErrors = false,
    Duration timeout = const Duration(seconds: 30),
    bool failOnStatusCode = false,
    int? maxRedirects,
    String? userAgent,
    HttpCredentials? httpCredentials,
    ProxySettings? proxy,
    Object? storageState,
  }) async =>
      APIRequestContextImpl(
        baseURL: baseURL,
        extraHTTPHeaders: extraHTTPHeaders,
        ignoreHTTPSErrors: ignoreHTTPSErrors,
        timeout: timeout,
        failOnStatusCode: failOnStatusCode,
        maxRedirects: maxRedirects,
        userAgent: userAgent,
        httpCredentials: httpCredentials,
        proxy: proxy,
        storageState: await loadStorageState(storageState),
      );
}

/// A storage state given as a map or as the path of a JSON file.
Future<Map<String, dynamic>?> loadStorageState(Object? storageState) async {
  if (storageState == null) return null;
  if (storageState is Map) return Map<String, dynamic>.from(storageState);
  if (storageState is String) {
    return Map<String, dynamic>.from(
        jsonDecode(await File(storageState).readAsString()) as Map);
  }
  throw ArgumentError.value(storageState, 'storageState',
      'Expected a storage state map or the path of a JSON file');
}
