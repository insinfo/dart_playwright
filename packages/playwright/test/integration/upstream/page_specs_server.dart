// Servidor e fixtures dos specs `page-*` e `elementhandle-*` portados do
// upstream (tests/page/*.spec.ts).
//
// O servidor imita o `TestServer` de tests/config/testserver/index.ts: serve
// os arquivos de packages/playwright/test/assets, aceita rotas por caminho
// (`setRoute`, `setRedirect`, `setContent`), avisa quando um caminho e pedido
// (`waitForRequest`) e expoe `PREFIX` (localhost) e `CROSS_PROCESS_PREFIX`
// (127.0.0.1) na mesma porta, como o original. `startHttps` e o
// `TestServer.createHTTPS`, com o mesmo certificado autoassinado do upstream
// (testserver/cert.pem e key.pem), e `parseMultipart` faz o papel do
// `formidable` que os specs de upload usam.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

/// Uma requisicao recebida, com o corpo ja lido.
class SpecRequest {
  final HttpRequest raw;
  final Uint8List body;
  SpecRequest(this.raw, this.body);

  String get method => raw.method;
  HttpHeaders get headers => raw.headers;
  Uri get uri => raw.uri;
}

/// Um arquivo de um corpo multipart/form-data, com os nomes do
/// `formidable.File` que os specs leem.
class MultipartFile {
  final String originalFilename;
  final String? mimetype;
  final Uint8List bytes;
  MultipartFile(this.originalFilename, this.mimetype, this.bytes);

  int get size => bytes.length;
}

/// O `IncomingForm.parse` do `formidable`: os campos de texto e os arquivos
/// de um corpo multipart/form-data, pelo nome do campo.
({Map<String, String> fields, Map<String, MultipartFile> files}) parseMultipart(
    SpecRequest request) {
  final contentType = request.headers.contentType;
  final boundary = contentType?.parameters['boundary'];
  if (contentType?.mimeType != 'multipart/form-data' || boundary == null) {
    throw FormatException('nao e multipart/form-data: $contentType');
  }
  final body = request.body;
  final delimiter = ascii.encode('--$boundary');
  // Os delimitadores depois do primeiro vem precedidos de CRLF, que pertence
  // a eles e nao ao conteudo da parte anterior.
  final innerDelimiter = ascii.encode('\r\n--$boundary');
  final fields = <String, String>{};
  final files = <String, MultipartFile>{};

  int indexOf(List<int> needle, int from) {
    final first = needle[0];
    outer:
    for (var i = from; i <= body.length - needle.length; i++) {
      if (body[i] != first) continue;
      for (var j = 1; j < needle.length; j++) {
        if (body[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  const crlfcrlf = [13, 10, 13, 10];
  var start = indexOf(delimiter, 0);
  while (start >= 0) {
    var partStart = start + delimiter.length;
    // `--boundary--` fecha o corpo.
    if (partStart + 1 < body.length &&
        body[partStart] == 45 &&
        body[partStart + 1] == 45) {
      break;
    }
    partStart += 2; // CRLF depois do delimitador
    final next = indexOf(innerDelimiter, partStart);
    if (next < 0) break;
    final headerEnd = indexOf(crlfcrlf, partStart);
    if (headerEnd < 0 || headerEnd > next) break;
    final headers = <String, String>{};
    for (final line
        in utf8.decode(body.sublist(partStart, headerEnd)).split('\r\n')) {
      final colon = line.indexOf(':');
      if (colon <= 0) continue;
      headers[line.substring(0, colon).trim().toLowerCase()] =
          line.substring(colon + 1).trim();
    }
    final content = Uint8List.sublistView(body, headerEnd + 4, next);
    final disposition = headers['content-disposition'] ?? '';
    String? param(String name) =>
        RegExp('(?:^|;)\\s*$name="([^"]*)"').firstMatch(disposition)?.group(1);
    final name = param('name');
    final filename = param('filename');
    if (name != null) {
      if (filename != null) {
        files[name] = MultipartFile(filename, headers['content-type'], content);
      } else {
        fields[name] = utf8.decode(content);
      }
    }
    start = next + 2;
  }
  return (fields: fields, files: files);
}

typedef SpecRoute = FutureOr<void> Function(
    SpecRequest request, HttpResponse response);

class PageSpecsServer {
  final List<HttpServer> _servers;
  final int port;
  final Directory assets;
  final _routes = <String, SpecRoute>{};
  final _subscribers = <String, Completer<SpecRequest>>{};

  /// `http` ou `https`.
  final String protocol;

  PageSpecsServer._(this._servers, this.port, this.assets,
      {this.protocol = 'http'});

  // ignore: non_constant_identifier_names
  String get PREFIX => '$protocol://localhost:$port';
  // ignore: non_constant_identifier_names
  String get CROSS_PROCESS_PREFIX => '$protocol://127.0.0.1:$port';
  // ignore: non_constant_identifier_names
  String get EMPTY_PAGE => '$PREFIX/empty.html';

  static Future<PageSpecsServer> start() => _start(null);

  /// O `TestServer.createHTTPS` do upstream: o mesmo servidor sobre TLS, com
  /// o certificado autoassinado de tests/config/testserver (CN
  /// playwright-test, SAN localhost/127.0.0.1/::1). O navegador o recusa a
  /// menos que o contexto ignore erros de HTTPS.
  static Future<PageSpecsServer> startHttps() {
    final dir = '${assetsDirectory().parent.path}/integration/upstream/'
        'testserver';
    final context = SecurityContext()
      ..useCertificateChain('$dir/cert.pem')
      ..usePrivateKey('$dir/key.pem');
    return _start(context);
  }

  static Future<PageSpecsServer> _start(SecurityContext? tls) async {
    Future<HttpServer> bind(InternetAddress address, int port, bool v6Only) =>
        tls == null
            ? HttpServer.bind(address, port, v6Only: v6Only)
            : HttpServer.bindSecure(address, port, tls, v6Only: v6Only);
    final v4 = await bind(InternetAddress.loopbackIPv4, 0, false);
    final servers = <HttpServer>[v4];
    // `localhost` pode resolver para ::1; escuta nos dois na mesma porta.
    try {
      servers.add(await bind(InternetAddress.loopbackIPv6, v4.port, true));
    } catch (_) {}
    final server = PageSpecsServer._(servers, v4.port, assetsDirectory(),
        protocol: tls == null ? 'http' : 'https');
    for (final s in servers) {
      // O HttpServer do Dart manda `X-Frame-Options: SAMEORIGIN` por padrao,
      // o que bloqueia o iframe de outra origem (CROSS_PROCESS_PREFIX); o
      // servidor Node do upstream nao manda.
      s.defaultResponseHeaders.remove('x-frame-options', 'SAMEORIGIN');
      // Um navegador que recusa o certificado derruba o handshake; o erro
      // e do cliente, nao do servidor (o `_onSocket` do upstream tambem o
      // ignora).
      //
      // O `HttpServer` do Dart chama `setOption(tcpNoDelay)` em cada socket
      // aceito, fora de qualquer handler: no macOS, uma conexao que o
      // navegador ja fechou (um `goto` abortado no fim do teste) faz o
      // `setsockopt` falhar com EINVAL, e o `OSError` escapa para a zona que
      // chamou `listen` (o `setUpAll`). Uma conexao fechada nao e falha de
      // teste.
      runZonedGuarded(
          () => s.listen(server._onRequestGuarded, onError: (Object _) {}),
          _ignoreSocketErrors);
    }
    return server;
  }

  /// packages/playwright/test/assets, achado a partir da pasta atual.
  static Directory assetsDirectory() {
    var dir = Directory.current;
    while (true) {
      final candidate = Directory('${dir.path}/test/assets');
      if (File('${dir.path}/pubspec.yaml').existsSync() &&
          candidate.existsSync() &&
          dir.path.endsWith('playwright')) {
        return candidate;
      }
      final nested = Directory('${dir.path}/packages/playwright/test/assets');
      if (nested.existsSync()) return nested;
      final parent = dir.parent;
      if (parent.path == dir.path) {
        throw StateError('test/assets nao encontrado a partir de '
            '${Directory.current.path}');
      }
      dir = parent;
    }
  }

  /// Caminho absoluto de um asset, como o `asset()` do upstream.
  String asset(String name) => '${assets.path}/$name';

  void setRoute(String path, SpecRoute handler) => _routes[path] = handler;

  void setRedirect(String from, String to) => setRoute(from, (req, res) {
        res.statusCode = 302;
        res.headers.set(HttpHeaders.locationHeader, to);
        return res.close();
      });

  void setContent(String path, String content, String mimeType) =>
      setRoute(path, (req, res) {
        res.headers.set(HttpHeaders.contentTypeHeader, mimeType);
        res.write(
            mimeType == 'text/html' ? '<!DOCTYPE html>$content' : content);
        return res.close();
      });

  Future<SpecRequest> waitForRequest(String path) =>
      (_subscribers[path] ??= Completer<SpecRequest>()).future;

  void reset() {
    _routes.clear();
    for (final c in _subscribers.values) {
      if (!c.isCompleted) {
        c.future.ignore();
        c.completeError(StateError('request was not received'));
      }
    }
    _subscribers.clear();
  }

  Future<void> stop() async {
    reset();
    for (final s in _servers) {
      await s.close(force: true);
    }
  }

  static void _ignoreSocketErrors(Object error, StackTrace stack) {
    if (error is SocketException ||
        error is OSError ||
        error is HttpException) {
      return;
    }
    Zone.current.handleUncaughtError(error, stack);
  }

  /// A handler that leaves a write in flight (an unawaited `close()`, an
  /// SSE `flush()`) gets its socket error once the browser has hung up, after
  /// the test that set it up ended; the test runner would pin it on
  /// whatever runs then. A closed connection is not a test failure.
  void _onRequestGuarded(HttpRequest request) {
    // The error handler runs in the zone that called runZonedGuarded.
    runZonedGuarded(() => _onRequest(request), _ignoreSocketErrors);
  }

  Future<void> _onRequest(HttpRequest request) async {
    try {
      final body = BytesBuilder(copy: false);
      await for (final chunk in request) {
        body.add(chunk);
      }
      final spec = SpecRequest(request, body.takeBytes());
      final pathWithSearch = request.uri.hasQuery
          ? '${request.uri.path}?${request.uri.query}'
          : request.uri.path;
      final subscriber = _subscribers.remove(pathWithSearch);
      if (subscriber != null && !subscriber.isCompleted) {
        subscriber.complete(spec);
      }
      final handler = _routes[pathWithSearch];
      if (handler != null) {
        await handler(spec, request.response);
        return;
      }
      await serveFile(request);
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> serveFile(HttpRequest request, [String? filePath]) async {
    final response = request.response;
    var pathName = Uri.decodeComponent(request.uri.path);
    if (pathName == '/') pathName = '/index.html';
    final file = File(filePath ?? '${assets.path}$pathName');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache, no-store');
    if (!file.existsSync()) {
      response.statusCode = 404;
      response.headers.contentType = ContentType.text;
      // O 404 do servidor Node do upstream nao manda `nosniff`; com ele o
      // Chromium recusa um stylesheet text/plain (net::ERR_ABORTED).
      response.headers.removeAll('x-content-type-options');
      response.write('File not found: ${file.path}');
      await response.close();
      return;
    }
    final ext = file.path.substring(file.path.lastIndexOf('.') + 1);
    response.headers.set(HttpHeaders.contentTypeHeader, _mime(ext));
    if (request.method != 'HEAD') response.add(await file.readAsBytes());
    await response.close();
  }

  static String _mime(String ext) => switch (ext) {
        'html' => 'text/html; charset=utf-8',
        'js' || 'mjs' => 'application/javascript; charset=utf-8',
        'css' => 'text/css; charset=utf-8',
        'json' => 'application/json; charset=utf-8',
        'txt' => 'text/plain; charset=utf-8',
        'png' => 'image/png',
        'svg' => 'image/svg+xml',
        'jpg' || 'jpeg' => 'image/jpeg',
        'gif' => 'image/gif',
        'pdf' => 'application/pdf',
        _ => 'application/octet-stream',
      };
}

/// O que um teste portado recebe: o equivalente das fixtures do upstream.
class PageSpecs {
  final String browserName;
  PageSpecs(this.browserName);

  late Playwright playwright;
  late PageSpecsServer server;
  late PageSpecsServer httpsServer;
  late Browser browser;
  late BrowserContext context;
  late Page page;

  bool get isChromium => browserName == 'chromium';
  bool get isFirefox => browserName == 'firefox';
  bool get isWebKit => browserName == 'webkit';
  bool get isMac => Platform.isMacOS;
  bool get isLinux => Platform.isLinux;
  bool get isWindows => Platform.isWindows;

  /// Opcoes do contexto padrao; um grupo pode trocar antes do `setUp`.
  Future<BrowserContext> Function(Browser browser)? contextFactory;

  /// Abre um contexto novo, fechado ao fim do teste.
  Future<BrowserContext> newContext({
    ({int width, int height})? viewport = defaultViewport,
    bool? hasTouch,
    bool? isMobile,
    double? deviceScaleFactor,
  }) async {
    final ctx = await browser.newContext(
      viewport: viewport,
      hasTouch: hasTouch ?? false,
      isMobile: isMobile ?? false,
      deviceScaleFactor: deviceScaleFactor,
    );
    addTearDown(() => ctx.close().catchError((Object _) {}));
    return ctx;
  }

  /// Abre uma pagina num contexto novo.
  Future<Page> newPage({
    ({int width, int height})? viewport = defaultViewport,
    bool? hasTouch,
    bool? isMobile,
    double? deviceScaleFactor,
  }) async {
    final ctx = await newContext(
      viewport: viewport,
      hasTouch: hasTouch,
      isMobile: isMobile,
      deviceScaleFactor: deviceScaleFactor,
    );
    return ctx.newPage();
  }
}

/// Repete [body] para chromium, firefox e webkit, com servidor, navegador,
/// contexto e pagina novos por teste, como as fixtures `page`/`server` do
/// upstream.
void pageSpecs(String name, void Function(PageSpecs t) body) {
  group(name, () {
    for (final browserName in ['chromium', 'firefox', 'webkit']) {
      group('[$browserName]', () {
        final t = PageSpecs(browserName);
        var launched = false;

        setUpAll(() async {
          t.server = await PageSpecsServer.start();
          t.httpsServer = await PageSpecsServer.startHttps();
          t.playwright = await Playwright.create();
          t.browser = await switch (browserName) {
            'chromium' => t.playwright.chromium.launch(headless: true),
            'firefox' => t.playwright.firefox.launch(headless: true),
            _ => t.playwright.webkit.launch(headless: true),
          };
          launched = true;
        });

        setUp(() async {
          t.context = await (t.contextFactory?.call(t.browser) ??
              t.browser.newContext());
          t.page = await t.context.newPage();
        });

        tearDown(() async {
          t.server.reset();
          t.httpsServer.reset();
          await t.context.close().catchError((Object _) {});
        });

        tearDownAll(() async {
          if (launched) await t.browser.close();
          await t.server.stop();
          await t.httpsServer.stop();
        });

        body(t);
      });
    }
  });
}

/// A imagem de referencia de um spec, pelo `snapshotPathTemplate` de
/// tests/library/playwright.config.ts:
/// `{testFileDir}/{testFileName}-snapshots/{arg}-{browserName}{ext}`. As
/// imagens sao as do upstream, copiadas sem mudanca; nao dependem de
/// plataforma, so do motor.
String upstreamSnapshotPath(String specFile, String name, String browserName) {
  final dot = name.lastIndexOf('.');
  final stem = name.substring(0, dot);
  final ext = name.substring(dot);
  return '${PageSpecsServer.assetsDirectory().parent.path}/integration/'
      'upstream/$specFile-snapshots/$stem-$browserName$ext';
}

/// O `rafraf` de tests/config/utils.ts: espera [count] pares de quadros.
Future<void> rafraf(Page page, [int count = 1]) async {
  for (var i = 0; i < count; i++) {
    await page.evaluate('() => new Promise(f => requestAnimationFrame(() => '
        'requestAnimationFrame(f)))');
  }
}

/// O `attachFrame` de tests/config/utils.ts.
Future<Frame> attachFrame(Page page, String frameId, String url) async {
  final handle = await page.evaluateHandle('''async () => {
    const frame = document.createElement('iframe');
    frame.src = ${jsonEncode(url)};
    frame.id = ${jsonEncode(frameId)};
    document.body.appendChild(frame);
    await new Promise(x => frame.onload = x);
    return frame;
  }''');
  final frame = await (handle as ElementHandle).contentFrame();
  return frame!;
}

/// O `detachFrame` de tests/config/utils.ts.
Future<void> detachFrame(Page page, String frameId) => page
    .evaluate('() => document.getElementById(${jsonEncode(frameId)}).remove()');

/// `JSHandle.jsonValue()`, que o porte nao tem: o handle devolvido por valor.
Future<dynamic> jsonValue(JSHandle handle) => handle.evaluate('(o) => o');

/// O erro que [future] lanca; falha o teste se ele completar.
Future<Object> errorOf(Future<Object?> future) async {
  try {
    await future;
  } catch (error) {
    return error;
  }
  fail('era esperado um erro');
}

/// O `expect.poll`/`toHaveX` do upstream: repete [actual] ate bater com
/// [matcher] ou estourar [timeout].
Future<void> expectPoll(Future<Object?> Function() actual, Object? matcher,
    {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final value = await actual();
    if (wrapMatcher(matcher).matches(value, {})) return;
    if (DateTime.now().isAfter(deadline)) {
      expect(value, matcher);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
