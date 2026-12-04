// Porte de tests/page/page-request-fulfill.spec.ts.
//
// Os handlers que o upstream nao espera (`void route.fulfill(...)`) viram
// `unawaited(...)`; o `(route, request)` do upstream e `route.request()`. As
// imagens de referencia sao as do upstream, copiadas sem mudanca de
// tests/page/page-request-fulfill.spec.ts-snapshots, comparadas com o
// `toMatchSnapshot` de package:playwright_test.
//
// Diferencas de API e do servidor:
// - `APIRequestContext.fetch` do porte so aceita a URL, nao um `Request`;
//   `_fetchRequest` faz o que o upstream faz com ele;
// - `server.enableGzip` nao existe no servidor do porte; `_enableGzip` serve
//   o arquivo comprimido com `Content-Encoding: gzip`, como o upstream;
// - `rewriteAndroidLoopbackURL` nao se aplica (sem Android).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart'
    show expectLocator, expectSnapshot;
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `APIRequestContext.fetch(request)` do upstream.
Future<APIResponse> _fetchRequest(APIRequestContext api, Request request) =>
    api.fetch(request.url(),
        method: request.method(),
        headers: request.headers(),
        data: request.postDataBuffer());

/// O `server.enableGzip(path)` do TestServer do upstream.
void _enableGzip(PageSpecsServer server, String path) {
  server.setRoute(path, (req, res) async {
    final bytes = await File('${server.assets.path}$path').readAsBytes();
    res.headers.set('content-type', 'text/html; charset=utf-8');
    res.headers.set('content-encoding', 'gzip');
    res.add(gzip.encode(bytes));
    await res.close();
  });
}

/// Os headers de um pedido recebido, como o `request.headers` do Node.
Map<String, List<String>> _headersOf(SpecRequest request) {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name] = values);
  return headers;
}

/// O `findResponse` do upstream: segue os redirects do HAR.
Map<String, dynamic> _findResponse(Map<String, dynamic> har, String url) {
  Map<String, dynamic>? entry;
  final originalUrl = url;
  String? next = url;
  while (next != null && next.trim().isNotEmpty) {
    final current = next;
    entry = (har['log']['entries'] as List)
        .cast<Map<String, dynamic>>()
        .where((e) => e['request']['url'] == current)
        .firstOrNull;
    next = entry?['response']['redirectURL'] as String?;
  }
  expect(entry, isNotNull, reason: originalUrl);
  return entry!['response'] as Map<String, dynamic>;
}

void main() {
  pageSpecs('page-request-fulfill.spec.ts', (t) {
    Page page() => t.page;
    void toMatchSnapshot(List<int> screenshot, String name) =>
        expectSnapshot(screenshot).toMatchSnapshot(upstreamSnapshotPath(
            'page-request-fulfill.spec.ts', name, t.browserName));

    test('should work', () async {
      await page().route('**/*', (route) {
        unawaited(route.fulfill(
          status: 201,
          headers: {'foo': 'bar'},
          contentType: 'text/html',
          body: 'Yo, page!',
        ));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 201);
      expect(response.headers()['foo'], 'bar');
      expect(await page().evaluate('() => document.body.textContent'),
          'Yo, page!');
    });

    test('should work with buffer as body', () async {
      await page().route('**/*', (route) {
        unawaited(route.fulfill(
          status: 200,
          contentType: 'text/plain',
          bodyBytes: utf8.encode('Yo, page!'),
        ));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 200);
      expect(await page().evaluate('() => document.body.textContent'),
          'Yo, page!');
    });

    test('should work with status code 422', () async {
      await page().route('**/*', (route) {
        unawaited(route.fulfill(status: 422, body: 'Yo, page!'));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 422);
      expect(response.statusText(), 'Unprocessable Entity');
      expect(await page().evaluate('() => document.body.textContent'),
          'Yo, page!');
    });

    test('should fulfill with unuassigned status codes', () async {
      final fulfillPromise = Completer<Object?>();
      await page().route('**/data.json', (route) {
        fulfillPromise.complete(route
            .fulfill(status: 430, body: 'Yo, page!')
            .then<Object?>((_) => null, onError: (Object e) => e));
      });
      await page().goto(t.server.EMPTY_PAGE);
      final response = await page().evaluate('''async url => {
        const { status, statusText } = await fetch(url);
        return { status, statusText };
      }''', arg: '${t.server.PREFIX}/data.json');
      final error = await fulfillPromise.future;
      expect(error, isNull);
      expect(response['status'], 430);
      expect(response['statusText'], 'Unknown');
    });

    test('should not throw if request was cancelled by the page', () async {
      final interceptPromise = Completer<Route>();
      await page().route('**/data.json', interceptPromise.complete);
      await page().goto(t.server.EMPTY_PAGE);
      unawaited(page().evaluate('''url => {
        globalThis.controller = new AbortController();
        return fetch(url, { signal: globalThis.controller.signal });
      }''',
          arg: '${t.server.PREFIX}/data.json').catchError((Object _) => null));
      final route = await interceptPromise.future;
      final failurePromise = page().onRequestFailed.first;
      await page().evaluate('() => globalThis.controller.abort()');
      final cancelledRequest = await failurePromise;
      expect(cancelledRequest.failure(), isNotNull);
      expect(cancelledRequest.failure(),
          matches(RegExp('cancelled|aborted', caseSensitive: false)));
      await route.fulfill(status: 200); // Nao deve lancar.
    });

    test('should allow mocking binary responses', () async {
      await page().route('**/*', (route) {
        final imageBuffer = File(t.server.asset('pptr.png')).readAsBytesSync();
        unawaited(
            route.fulfill(contentType: 'image/png', bodyBytes: imageBuffer));
      });
      await page().evaluate('''PREFIX => {
        const img = document.createElement('img');
        img.src = PREFIX + '/does-not-exist.png';
        document.body.appendChild(img);
        return new Promise(fulfill => img.onload = fulfill);
      }''', arg: t.server.PREFIX);
      final img = await page().querySelector('img');
      toMatchSnapshot(await img!.screenshot(), 'mock-binary-response.png');
    });

    test('should allow mocking svg with charset', () async {
      await page().route('**/*', (route) {
        unawaited(route.fulfill(
          contentType: 'image/svg+xml ; charset=utf-8',
          body:
              '<svg width="50" height="50" version="1.1" xmlns="http://www.w3.org/2000/svg"><rect x="10" y="10" width="30" height="30" stroke="black" fill="transparent" stroke-width="5"/></svg>',
        ));
      });
      await page().evaluate('''PREFIX => {
        const img = document.createElement('img');
        img.src = PREFIX + '/does-not-exist.svg';
        document.body.appendChild(img);
        return new Promise((f, r) => { img.onload = f; img.onerror = r; });
      }''', arg: t.server.PREFIX);
      final img = await page().querySelector('img');
      toMatchSnapshot(await img!.screenshot(), 'mock-svg.png');
    });

    test('should work with file path', () async {
      await page().route(
          '**/*',
          (route) => unawaited(route.fulfill(
              contentType: 'shouldBeIgnored',
              path: t.server.asset('pptr.png'))));
      await page().evaluate('''PREFIX => {
        const img = document.createElement('img');
        img.src = PREFIX + '/does-not-exist.png';
        document.body.appendChild(img);
        return new Promise(fulfill => img.onload = fulfill);
      }''', arg: t.server.PREFIX);
      final img = await page().querySelector('img');
      toMatchSnapshot(await img!.screenshot(), 'mock-binary-response.png');
    });

    test('should stringify intercepted request response headers', () async {
      await page().route('**/*', (route) {
        unawaited(route.fulfill(
          status: 200,
          headers: {'foo': 'true'},
          body: 'Yo, page!',
        ));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 200);
      final headers = response.headers();
      expect(headers['foo'], 'true');
      expect(await page().evaluate('() => document.body.textContent'),
          'Yo, page!');
    });

    test('should not modify the headers sent to the server', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final interceptedRequests = <SpecRequest>[];

      // So para ligar a interceptacao, que desliga o cache no chromium.
      await page().route('${t.server.PREFIX}/unused', (_) {});

      t.server.setRoute('/something', (request, response) async {
        interceptedRequests.add(request);
        response.statusCode = 200;
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('done');
        await response.close();
      });

      final text = await page().evaluate('''async url => {
        const data = await fetch(url);
        return data.text();
      }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
      expect(text, 'done');

      await page().route('${t.server.CROSS_PROCESS_PREFIX}/something', (route) {
        unawaited(route.continue_(headers: {...route.request().headers()}));
      });

      final textAfterRoute = await page().evaluate('''async url => {
        const data = await fetch(url);
        return data.text();
      }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
      expect(textAfterRoute, 'done');

      expect(interceptedRequests.length, 2);
      expect(_headersOf(interceptedRequests[1]),
          _headersOf(interceptedRequests[0]));
    });

    test('should include the origin header', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      Request? interceptedRequest;
      await page().route('${t.server.CROSS_PROCESS_PREFIX}/something', (route) {
        interceptedRequest = route.request();
        unawaited(route.fulfill(
          headers: {'Access-Control-Allow-Origin': '*'},
          contentType: 'text/plain',
          body: 'done',
        ));
      });

      final text = await page().evaluate('''async url => {
        const data = await fetch(url);
        return data.text();
      }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
      expect(text, 'done');
      expect(interceptedRequest!.headers()['origin'], t.server.PREFIX);
    });

    test('should fulfill with global fetch result', () async {
      final request = await t.playwright.request.newContext();
      addTearDown(request.dispose);
      await page().route('**/*', (route) async {
        final response = await request.get('${t.server.PREFIX}/simple.json');
        unawaited(route.fulfill(response: response));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 200);
      expect(await response.json(), {'foo': 'bar'});
    });

    test('should fulfill with fetch result', () async {
      await page().route('**/*', (route) async {
        final response =
            await page().request.get('${t.server.PREFIX}/simple.json');
        unawaited(route.fulfill(response: response));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 200);
      expect(await response.json(), {'foo': 'bar'});
    });

    test('should fulfill with fetch result and overrides', () async {
      await page().route('**/*', (route) async {
        final response =
            await page().request.get('${t.server.PREFIX}/simple.json');
        unawaited(route.fulfill(
          response: response,
          status: 201,
          headers: {
            // A caixa importa para o comportamento testado.
            'Content-Type': 'application/json',
            'foo': 'bar',
          },
        ));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 201);
      expect((await response.allHeaders())['foo'], 'bar');
      expect(await response.json(), {'foo': 'bar'});
    });

    test('should fetch original request and fulfill', () async {
      await page().route('**/*', (route) async {
        final response = await _fetchRequest(page().request, route.request());
        unawaited(route.fulfill(response: response));
      });
      final response = await page().goto('${t.server.PREFIX}/title.html');
      expect(response!.status(), 200);
      expect(await page().title(), 'Woof-Woof');
    });

    test('should fulfill with multiple set-cookie', () async {
      const cookies = ['a=b', 'c=d'];
      await page().route('**/multiple-set-cookie.html', (route) {
        unawaited(route.fulfill(
          status: 200,
          headers: {
            'X-Header-1': 'v1',
            'Set-Cookie': cookies.join('\n'),
            'X-Header-2': 'v2',
          },
          body: '',
        ));
      });
      final response =
          await page().goto('${t.server.PREFIX}/multiple-set-cookie.html');
      expect(
          ((await page().evaluate('() => document.cookie')) as String)
              .split(';')
              .map((s) => s.trim())
              .toList()
            ..sort(),
          cookies);
      expect(await response!.headerValue('X-Header-1'), 'v1');
      expect(await response.headerValue('X-Header-2'), 'v2');
    });

    test('should fulfill with fetch response that has multiple set-cookie',
        () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.add('Set-Cookie', 'a=b');
        res.headers.add('Set-Cookie', 'c=d');
        res.headers.set('Content-Type', 'text/html');
        await res.close();
      });
      final request = await t.playwright.request.newContext();
      addTearDown(request.dispose);
      await page().route('**/empty.html', (route) async {
        final response = await _fetchRequest(request, route.request());
        unawaited(route.fulfill(response: response));
      });
      await page().goto(t.server.EMPTY_PAGE);
      final cookie = await page().evaluate('() => document.cookie') as String;
      expect(cookie.split(';').map((s) => s.trim()).toList()..sort(),
          ['a=b', 'c=d']);
    });

    test('headerValue should return set-cookie from intercepted response',
        () async {
      await page().route('**/empty.html', (route) {
        unawaited(route.fulfill(
          status: 200,
          headers: {'Set-Cookie': 'a=b'},
          body: '',
        ));
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(await response!.headerValue('Set-Cookie'), 'a=b');
    },
        skip: t.isChromium
            ? 'it.fail no upstream: Set-Cookie some da resposta interceptada'
            : t.isWebKit
                ? 'skip no upstream: o WebCore recusa Set-Cookie com \\n '
                    'na resposta interceptada'
                : false);

    test('should fulfill with har response', () async {
      final harPath = t.server.asset('har-fulfill.har');
      final har = jsonDecode(await File(harPath).readAsString())
          as Map<String, dynamic>;
      await page().route('**/*', (route) async {
        final response = _findResponse(har, route.request().url());
        final headers = <String, String>{
          for (final h in (response['headers'] as List).cast<Map>())
            h['name'] as String: h['value'] as String,
        };
        final content = response['content'] as Map<String, dynamic>;
        final text = (content['text'] as String?) ?? '';
        await route.fulfill(
          status: response['status'] as int,
          headers: headers,
          bodyBytes: content['encoding'] == 'base64'
              ? base64Decode(text)
              : utf8.encode(text),
        );
      });
      await page().goto('http://no.playwright/');
      // O HAR tem um redirect para o script.
      expect(await page().evaluate('window.value'), 'foo');
      // O HAR tem um POST para o css, mas o metodo nao conta, entao o
      // arquivo e servido.
      await expectLocator(page().locator('body'))
          .toHaveCSS('background-color', 'rgb(0, 255, 255)');
    });

    test('should fulfill preload link requests', () async {
      var intercepted = false;
      await page().route('**/one-style.css', (route) {
        intercepted = true;
        unawaited(route.fulfill(
          status: 200,
          headers: {
            'content-type': 'text/css; charset=utf-8',
            'cache-control': 'no-cache, no-store',
            'custom': 'value',
          },
          body: 'body { background-color: green; }',
        ));
      });
      final (response, _) = await (
        page().waitForResponse(url: '**/one-style.css'),
        page().goto('${t.server.PREFIX}/preload.html'),
      ).wait;
      expect(await response.headerValue('custom'), 'value');
      await page().waitForFunction('() => window.preloadedStyles');
      expect(intercepted, isTrue);
      final color = await page().evaluate(
          '() => window.getComputedStyle(document.body).backgroundColor');
      expect(color, 'rgb(0, 128, 0)');
    });

    test('should fulfill json', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/data.json', (route) {
        unawaited(route.fulfill(
          status: 201,
          headers: {'foo': 'bar'},
          json: {'bar': 'baz'},
        ));
      });
      final (response, body) = await (
        page().waitForResponse(url: '**/*'),
        page().evaluate("() => fetch('./data.json').then(r => r.text())"),
      ).wait;
      expect(response.status(), 201);
      expect(response.headers()['content-type'], 'application/json');
      expect(body, jsonEncode({'bar': 'baz'}));
    });

    test('should fulfill with gzip and readback', () async {
      _enableGzip(t.server, '/one-style.html');
      final handlerErrors = <Object>[];
      await page().route('**/one-style.html', (route) async {
        final response = await route.fetch();
        try {
          expect(response.headers()['content-encoding'], 'gzip');
        } catch (e) {
          handlerErrors.add(e);
        }
        await route.fulfill(response: response);
      });

      final response = await page().goto('${t.server.PREFIX}/one-style.html');
      await expectLocator(page().locator('div')).toHaveText('hello, world!');
      await expectLocator(page().locator('body'))
          .toHaveCSS('background-color', 'rgb(255, 192, 203)');
      expect(await response!.text(), contains('<div>hello, world!</div>'));
      expect(handlerErrors, isEmpty);
    });

    test('should not go to the network for fulfilled requests body', () async {
      await page().route('**/one-style.css', (route) async {
        return route.fulfill(
          status: 404,
          contentType: 'text/plain',
          body: 'Not Found! (mocked)',
        );
      });

      var serverHit = false;
      t.server.setRoute('/one-style.css', (req, res) async {
        serverHit = true;
        res.headers.set('Content-Type', 'text/css');
        res.write('body { background-color: green; }');
        await res.close();
      });

      final responsePromise = page().waitForResponse(url: '**/one-style.css');
      await page().goto('${t.server.PREFIX}/one-style.html');
      final response = await responsePromise;
      final body = await response.body();
      expect(utf8.decode(body), 'Not Found! (mocked)');
      expect(serverHit, isFalse);
    });

    test('should return body for fulfilled responses', () async {
      for (final status in [100, 200, 404, 500]) {
        // `it.step('status $status')` do upstream.
        final bodyOverride = 'Custom body $status';
        await page().route('**/one-style.css', (route) async {
          return route.fulfill(
            status: status,
            contentType: 'text/plain',
            body: bodyOverride,
          );
        });

        final responsePromise = page().waitForResponse(url: '**/one-style.css');
        await page().goto('${t.server.PREFIX}/one-style.html');
        final response = await responsePromise;
        final body = await response.body();
        expect(utf8.decode(body), bodyOverride, reason: 'status $status');
        await page().unrouteAll();
      }
    });
  });
}
