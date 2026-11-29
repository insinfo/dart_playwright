// Servidor e fixtures dos specs `page-*` e `elementhandle-*` portados do
// upstream (tests/page/*.spec.ts).
//
// O servidor imita o `TestServer` de tests/config/testserver/index.ts: serve
// os arquivos de packages/playwright/test/assets, aceita rotas por caminho
// (`setRoute`, `setRedirect`, `setContent`), avisa quando um caminho e pedido
// (`waitForRequest`) e expoe `PREFIX` (localhost) e `CROSS_PROCESS_PREFIX`
// (127.0.0.1) na mesma porta, como o original.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

/// Uma requisicao recebida, com o corpo ja lido.
class SpecRequest {
  final HttpRequest raw;
  final List<int> body;
  SpecRequest(this.raw, this.body);

  String get method => raw.method;
  HttpHeaders get headers => raw.headers;
  Uri get uri => raw.uri;
}

typedef SpecRoute = FutureOr<void> Function(
    SpecRequest request, HttpResponse response);

class PageSpecsServer {
  final List<HttpServer> _servers;
  final int port;
  final Directory assets;
  final _routes = <String, SpecRoute>{};
  final _subscribers = <String, Completer<SpecRequest>>{};

  PageSpecsServer._(this._servers, this.port, this.assets);

  // ignore: non_constant_identifier_names
  String get PREFIX => 'http://localhost:$port';
  // ignore: non_constant_identifier_names
  String get CROSS_PROCESS_PREFIX => 'http://127.0.0.1:$port';
  // ignore: non_constant_identifier_names
  String get EMPTY_PAGE => '$PREFIX/empty.html';

  static Future<PageSpecsServer> start() async {
    final v4 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final servers = <HttpServer>[v4];
    // `localhost` pode resolver para ::1; escuta nos dois na mesma porta.
    try {
      servers.add(await HttpServer.bind(InternetAddress.loopbackIPv6, v4.port,
          v6Only: true));
    } catch (_) {}
    final server = PageSpecsServer._(servers, v4.port, assetsDirectory());
    for (final s in servers) {
      // O HttpServer do Dart manda `X-Frame-Options: SAMEORIGIN` por padrao,
      // o que bloqueia o iframe de outra origem (CROSS_PROCESS_PREFIX); o
      // servidor Node do upstream nao manda.
      s.defaultResponseHeaders.remove('x-frame-options', 'SAMEORIGIN');
      s.listen(server._onRequest);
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

  Future<void> _onRequest(HttpRequest request) async {
    try {
      final body = <int>[];
      await for (final chunk in request) {
        body.addAll(chunk);
      }
      final spec = SpecRequest(request, body);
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
    ({int width, int height})? viewport,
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
    ({int width, int height})? viewport,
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
          await t.context.close().catchError((Object _) {});
        });

        tearDownAll(() async {
          if (launched) await t.browser.close();
          await t.server.stop();
        });

        body(t);
      });
    }
  });
}

/// Motivo de skip para o WebKit quando o teste navega para outra origem: o
/// WebKit troca de processo (alvo provisorio, `Target.didCommitProvisionalTarget`)
/// e o porte ainda nao inicializa o alvo novo, entao a navegacao nao termina.
const kWebKitProcessSwap = 'fixme(porte): WebKit troca de processo em '
    'navegacao cross-origin e o porte nao trata o alvo provisorio';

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
