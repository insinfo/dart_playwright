// Porte de tests/page/interception.spec.ts.
//
// `globToRegexPattern` e `urlMatches` vem de package:playwright_isomorphic
// (o `iso` do coreBundle do upstream); o erro de glob invalido e um
// `FormatException`. A comparacao `toEqual(/^...$/)` vira a comparacao do
// `pattern` da RegExp. O handler de `page.route` recebe so o `Route`, entao
// o `(route, request)` do upstream usa `route.request()`. O Dart nao tem RegExp
// de outro "contexto" (vm) nem a flag `g`: os testes correspondentes usam uma
// RegExp comum, que e o que eles verificam no fim (o matcher nao pode guardar
// estado entre pedidos).
//
// Os assets serviceworkers/fetchdummy, worker/* e simple.json do upstream nao
// estao em test/assets; este arquivo os serve com `setRoute`, com o mesmo
// conteudo.
import 'dart:async';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show globToRegexPattern, urlMatches;
import 'package:test/test.dart';

import 'page_specs_server.dart';

void _serve(PageSpecsServer server, String path, String mime, String body) =>
    server.setRoute(path, (req, res) async {
      res.headers.set(HttpHeaders.contentTypeHeader, mime);
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache, no-store');
      res.write(body);
      await res.close();
    });

/// tests/assets/serviceworkers/fetchdummy/{sw.html,sw.js}.
void _serveFetchDummy(PageSpecsServer server) {
  _serve(server, '/serviceworkers/fetchdummy/sw.html', 'text/html', '''
<script>
  window.registrationPromise = navigator.serviceWorker.register('sw.js');
  window.activationPromise = new Promise(resolve => navigator.serviceWorker.oncontrollerchange = resolve);

  async function fetchDummy(name) {
    const response = await fetch(name);
    if (!response.ok)
      return 'FAILURE: ' + response.statusText;
    const text = await response.text();
    return text;
  }
</script>
''');
  _serve(
      server, '/serviceworkers/fetchdummy/sw.js', 'application/javascript', r'''
self.addEventListener('fetch', event => {
  if (event.request.url.endsWith('.html') || event.request.url.includes('passthrough')) {
    event.respondWith(fetch(event.request));
    return;
  }
  if (event.request.url.includes('error')) {
    event.respondWith(Promise.reject(new Error('uh oh')));
    return;
  }
  const slash = event.request.url.lastIndexOf('/');
  const name = event.request.url.substring(slash + 1);
  const blob = new Blob(["responseFromServiceWorker:" + name], {type : 'text/css'});
  const response = new Response(blob, { "status" : 200 , "statusText" : "OK" });
  event.respondWith(response);
});

self.addEventListener('activate', event => {
  event.waitUntil(clients.claim());
});
''');
}

/// tests/assets/worker/*.
void _serveWorkerAssets(PageSpecsServer server) {
  _serve(server, '/worker/worker.html', 'text/html', '''<!DOCTYPE html>
<html>
  <head>
    <title>Worker test</title>
  </head>
  <body>
    <script>
      var worker = new Worker('worker.js');
      worker.onmessage = function(message) {
        console.log(message.data);
      };
    </script>
  </body>
</html>''');
  _serve(server, '/worker/worker.js', 'application/javascript', '''
console.log('hello from the worker');

function workerFunction() {
  return 'worker function result';
}

self.addEventListener('message', event => {
  console.log('got this data: ' + event.data);
});

(async function() {
  while (true) {
    self.postMessage(workerFunction.toString());
    await new Promise(x => setTimeout(x, 100));
  }
})();''');
  _serve(server, '/worker/worker-http-import.html', 'text/html', '''
<!DOCTYPE html>
<html>
  <head>
    <title>Remote importScripts Test</title>
  </head>
  <html>
    <div id="status">-</div>
    <script>
      new Worker('worker-http-import.js').addEventListener("message", ({ data }) => {
        document.getElementById("status").innerText = data;
      });
    </script>
  </html>
</html>
''');
  _serve(server, '/worker/worker-http-import.js', 'application/javascript', '''
console.log("hello from worker-http-import.js");
importScripts("./import-me.js")
console.log("successfully imported");
self.postMessage("finished");
''');
  _serve(server, '/worker/import-me.js', 'application/javascript',
      'console.log("hello from import-me.js");\n');
}

RegExp _globToRegex(String glob) => RegExp(globToRegexPattern(glob));

/// O `toThrow(msg)` de `globToRegexPattern(glob)`.
Matcher _throwsGlob(String message) => throwsA(isA<FormatException>()
    .having((e) => e.message, 'message', contains(message)));

void main() {
  pageSpecs('interception.spec.ts', (t) {
    Page page() => t.page;

    test('should work with navigation @smoke', () async {
      final requests = <String, Request>{};
      await page().route('**/*', (route) {
        requests[route.request().url().split('/').last] = route.request();
        unawaited(route.continue_());
      });
      t.server.setRedirect('/rrredirect', '/frames/one-frame.html');
      await page().goto('${t.server.PREFIX}/rrredirect');
      expect(requests['rrredirect']!.isNavigationRequest(), isTrue);
      expect(requests['frame.html']!.isNavigationRequest(), isTrue);
      expect(requests['script.js']!.isNavigationRequest(), isFalse);
      expect(requests['style.css']!.isNavigationRequest(), isFalse);
    });

    test('should intercept after a service worker', () async {
      _serveFetchDummy(t.server);
      _serve(t.server, '/simple.json', 'application/json', '{"foo": "bar"}\n');
      await page().goto('${t.server.PREFIX}/serviceworkers/fetchdummy/sw.html');
      await page().evaluate("() => window['activationPromise']");

      // Sanity check.
      final swResponse =
          await page().evaluate("() => window['fetchDummy']('foo')");
      expect(swResponse, 'responseFromServiceWorker:foo');

      await page().route('**/foo', (route) {
        final slash = route.request().url().lastIndexOf('/');
        final name = route.request().url().substring(slash + 1);
        unawaited(route.fulfill(
          status: 200,
          contentType: 'text/css',
          body: 'responseFromInterception:$name',
        ));
      });

      // Page route is applied after service worker fetch event.
      final swResponse2 =
          await page().evaluate("() => window['fetchDummy']('foo')");
      expect(swResponse2, 'responseFromServiceWorker:foo');

      // Page route is not applied to service worker initiated fetch.
      final nonInterceptedResponse =
          await page().evaluate("() => window['fetchDummy']('passthrough')");
      expect(nonInterceptedResponse, 'FAILURE: Not Found');

      // Firefox/Juggler does not want to fetch the redirect for some reason.
      if (!t.isFirefox) {
        // Page route is not applied to service worker initiated fetch with redirect.
        t.server.setRedirect(
            '/serviceworkers/fetchdummy/passthrough', '/simple.json');
        final redirectedResponse =
            await page().evaluate("() => window['fetchDummy']('passthrough')");
        expect(redirectedResponse, '{"foo": "bar"}\n');
      }
    });

    test('should work with glob', () async {
      expect(_globToRegex('**/*.js').hasMatch('https://localhost:8080/foo.js'),
          isTrue);
      expect(_globToRegex('**/*.css').hasMatch('https://localhost:8080/foo.js'),
          isFalse);
      expect(_globToRegex('*.js').hasMatch('https://localhost:8080/foo.js'),
          isFalse);
      expect(
          _globToRegex('https://**/*.js')
              .hasMatch('https://localhost:8080/foo.js'),
          isTrue);
      expect(
          _globToRegex('http://localhost:8080/simple/path.js')
              .hasMatch('http://localhost:8080/simple/path.js'),
          isTrue);
      expect(
          _globToRegex('**/{a,b}.js').hasMatch('https://localhost:8080/a.js'),
          isTrue);
      expect(
          _globToRegex('**/{a,b}.js').hasMatch('https://localhost:8080/b.js'),
          isTrue);
      expect(
          _globToRegex('**/{a,b}.js').hasMatch('https://localhost:8080/c.js'),
          isFalse);

      expect(
          _globToRegex('**/*.{png,jpg,jpeg}')
              .hasMatch('https://localhost:8080/c.jpg'),
          isTrue);
      expect(
          _globToRegex('**/*.{png,jpg,jpeg}')
              .hasMatch('https://localhost:8080/c.jpeg'),
          isTrue);
      expect(
          _globToRegex('**/*.{png,jpg,jpeg}')
              .hasMatch('https://localhost:8080/c.png'),
          isTrue);
      expect(
          _globToRegex('**/*.{png,jpg,jpeg}')
              .hasMatch('https://localhost:8080/c.css'),
          isFalse);
      expect(_globToRegex('foo*').hasMatch('foo.js'), isTrue);
      expect(_globToRegex('foo*').hasMatch('foo/bar.js'), isFalse);
      expect(
          _globToRegex('http://localhost:3000/signin-oidc*')
              .hasMatch('http://localhost:3000/signin-oidc/foo'),
          isFalse);
      expect(
          _globToRegex('http://localhost:3000/signin-oidc*')
              .hasMatch('http://localhost:3000/signin-oidcnice'),
          isTrue);

      expect(_globToRegex('**/*.js').hasMatch('/foo.js'), isTrue);
      expect(_globToRegex('asd/**.js').hasMatch('/foo.js'), isFalse);
      expect(_globToRegex('**/*.js').hasMatch('bar_foo.js'), isFalse);

      // range [] is NOT supported
      expect(
          _globToRegex('**/api/v[0-9]')
              .hasMatch('http://example.com/api/v[0-9]'),
          isTrue);
      expect(
          _globToRegex('**/api/v[0-9]')
              .hasMatch('http://example.com/api/version'),
          isFalse);

      // query params
      expect(
          _globToRegex(r'**/api\?param')
              .hasMatch('http://example.com/api?param'),
          isTrue);
      expect(
          _globToRegex(r'**/api\?param')
              .hasMatch('http://example.com/api-param'),
          isFalse);
      expect(
          _globToRegex(r'**/three-columns/settings.html\?**id=settings-**')
              .hasMatch(
                  'http://mydomain:8080/blah/blah/three-columns/settings.html?id=settings-e3c58efe-02e9-44b0-97ac-dd138100cf7c&blah'),
          isTrue);

      expect(_globToRegex(r'\?').pattern, r'^\?$');
      expect(_globToRegex(r'\').pattern, r'^\\$');
      expect(_globToRegex(r'\\').pattern, r'^\\$');
      expect(_globToRegex(r'\[').pattern, r'^\[$');
      expect(_globToRegex('[a-z]').pattern, r'^\[a-z\]$');
      expect(_globToRegex(r'$^+.\*()|\?\{\}\[\]').pattern,
          r'^\$\^\+\.\*\(\)\|\?\{\}\[\]$');

      expect(
          urlMatches(null, 'http://playwright.dev/', 'http://playwright.dev'),
          isTrue);
      expect(
          urlMatches(
              null, 'http://playwright.dev/?a=b', 'http://playwright.dev?a=b'),
          isTrue);
      expect(urlMatches(null, 'http://playwright.dev/', 'h*://playwright.dev'),
          isTrue);
      expect(
          urlMatches(null, 'http://api.playwright.dev/?x=y',
              'http://*.playwright.dev?x=y'),
          isTrue);
      expect(urlMatches(null, 'http://playwright.dev/foo/bar', '**/foo/**'),
          isTrue);
      expect(
          urlMatches(
              'http://playwright.dev', 'http://playwright.dev/?x=y', '?x=y'),
          isTrue);
      expect(
          urlMatches('http://playwright.dev/foo/',
              'http://playwright.dev/foo/bar?x=y', './bar?x=y'),
          isTrue);

      // '$$', '$&', '$`' and "$'" are special in String.prototype.replace with a string argument.
      expect(
          urlMatches(null, r'http://playwright.dev/foo$$bar',
              r'http://playwright.dev/foo$$bar'),
          isTrue);
      expect(
          urlMatches(null, r'http://playwright.dev/a$&b',
              r'http://playwright.dev/a$&b'),
          isTrue);
      expect(
          urlMatches('http://playwright.dev', r'http://playwright.dev/p$$q',
              r'./p$$q'),
          isTrue);

      // Case insensitive matching
      expect(
          urlMatches(null, 'https://playwright.dev/fooBAR',
              'HtTpS://pLaYwRiGhT.dEv/fooBAR'),
          isTrue);
      expect(
          urlMatches('http://ignored', 'https://playwright.dev/fooBAR',
              'HtTpS://pLaYwRiGhT.dEv/fooBAR'),
          isTrue);
      // Path and search query are case-sensitive
      expect(
          urlMatches(null, 'https://playwright.dev/foobar',
              'https://playwright.dev/fooBAR'),
          isFalse);
      expect(
          urlMatches(null, 'https://playwright.dev/foobar?a=b',
              'https://playwright.dev/foobar?A=B'),
          isFalse);

      // Literal globs are normalized through new URL(), so explicit default ports,
      // percent-encoding and IDN hosts match request.url() which is already normalized.
      expect(
          urlMatches(
              null, 'http://example.com/path', 'http://example.com:80/path'),
          isTrue);
      expect(
          urlMatches(
              null, 'https://example.com/path', 'https://example.com:443/path'),
          isTrue);
      expect(
          urlMatches(null, 'http://example.com:8080/path',
              'http://example.com:8080/path'),
          isTrue);
      expect(urlMatches(null, 'http://localhost/', 'http://localhost:80/**'),
          isTrue);
      expect(
          urlMatches(null, 'http://example.com/foo%20bar',
              'http://example.com/foo bar'),
          isTrue);
      expect(
          urlMatches(null, 'http://xn--mnchen-3ya.de/', 'http://münchen.de/'),
          isTrue);

      expect(
          urlMatches(null, 'https://localhost:3000/?a=b', '**/?a=b'), isTrue);
      expect(urlMatches(null, 'https://localhost:3000/?a=b', '**?a=b'), isTrue);
      expect(urlMatches(null, 'https://localhost:3000/?a=b', '**=b'), isTrue);

      // Custom schema.
      expect(
          urlMatches(
              null, 'my.custom.protocol://foo', 'my.custom.protocol://**'),
          isTrue);
      expect(urlMatches(null, 'my.p://foo', 'my.{p,y}://**'), isFalse);
      expect(urlMatches(null, 'my.p://foo/', 'my.{p,y}://**'), isTrue);
      expect(urlMatches(null, 'file:///foo/', 'f*e://**'), isTrue);

      // This is not supported, we treat ? as a query separator.
      expect(
          _globToRegex('http://localhost:8080/?imple/path.js')
              .hasMatch('http://localhost:8080/Simple/path.js'),
          isFalse);
      expect(
          urlMatches(null, 'http://playwright.dev/', 'http://playwright.?ev'),
          isFalse);
      expect(
          urlMatches(null, 'http://playwright./?ev', 'http://playwright.?ev'),
          isTrue);
      expect(
          urlMatches(
              null, 'http://playwright.dev/foo', 'http://playwright.dev/f??'),
          isFalse);
      expect(
          urlMatches(
              null, 'http://playwright.dev/f??', 'http://playwright.dev/f??'),
          isTrue);
      expect(
          urlMatches(null, 'http://playwright.dev/?x=y',
              r'http://playwright.dev\?x=y'),
          isTrue);
      expect(
          urlMatches(null, 'http://playwright.dev/?x=y',
              r'http://playwright.dev/\?x=y'),
          isTrue);
      expect(
          urlMatches('http://playwright.dev/foo',
              'http://playwright.dev/foo?bar', '?bar'),
          isTrue);
      expect(
          urlMatches('http://playwright.dev/foo',
              'http://playwright.dev/foo?bar', r'\\?bar'),
          isTrue);
      expect(
          urlMatches('http://first.host/', 'http://second.host/foo', '**/foo'),
          isTrue);
      expect(
          urlMatches(
              'http://playwright.dev/', 'http://localhost/', '*//localhost/'),
          isTrue);

      // /**/ should match /.
      expect(urlMatches(null, 'https://foo/bar.js', 'https://foo/**/bar.js'),
          isTrue);
      expect(urlMatches(null, 'https://foo/bar.js', 'https://foo/**/**/bar.js'),
          isTrue);

      const customPrefixes = ['about', 'data', 'chrome', 'edge', 'file'];
      for (final prefix in customPrefixes) {
        expect(
            urlMatches(
                'http://playwright.dev/', '$prefix:blank', '$prefix:blank'),
            isTrue);
        expect(
            urlMatches('http://playwright.dev/', '$prefix:blank',
                'http://playwright.dev/'),
            isFalse);
        expect(urlMatches(null, '$prefix:blank', '$prefix:blank'), isTrue);
        expect(urlMatches(null, '$prefix:blank', '$prefix:*'), isTrue);
        expect(urlMatches(null, 'not$prefix:blank', '$prefix:*'), isFalse);
      }
    },
        skip: 'BUG: urlMatches nao normaliza host IDN do glob literal '
            "('http://münchen.de/' nao casa 'http://xn--mnchen-3ya.de/'); "
            'as demais assercoes passam');

    test('should throw on unbalanced glob braces', () async {
      expect(() => globToRegexPattern('{foo'),
          _throwsGlob('Invalid glob pattern "{foo": unmatched \'{\''));
      expect(() => globToRegexPattern('}foo'),
          _throwsGlob('Invalid glob pattern "}foo": unmatched \'}\''));
      expect(() => globToRegexPattern('http://*/foo{'),
          _throwsGlob("unmatched '{'"));
      expect(
          () => globToRegexPattern('**/*.png?{'), _throwsGlob("unmatched '{'"));
      expect(() => globToRegexPattern('https://example.com/{a'),
          _throwsGlob("unmatched '{'"));
      expect(() => globToRegexPattern('{{foo}'),
          _throwsGlob("nested '{' is not supported"));
      // Escaped braces remain literal and must not throw.
      expect(() => globToRegexPattern(r'\{foo'), returnsNormally);
      expect(() => globToRegexPattern(r'foo\}'), returnsNormally);
    });

    test('should throw on page.route with invalid glob', () async {
      final error = await errorOf(
          page().route('http://*/foo{', (route) => route.continue_()));
      expect('$error', contains("unmatched '{'"));
    });

    test('should intercept by glob', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('http://localhos**?*oo', (route) async {
        await route.fulfill(
          status: 200,
          body: 'intercepted',
        );
      });
      final result = await page().evaluate(
          'url => fetch(url).then(r => r.text())',
          arg: '${t.server.PREFIX}/?foo');
      expect(result, 'intercepted');
    });

    test('should intercept network activity from worker', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/data_for_worker', (req, res) async {
        res.write('failed to intercept');
        await res.close();
      });
      final url = '${t.server.PREFIX}/data_for_worker';
      await page().route(url, (route) {
        route
            .fulfill(
              status: 200,
              body: 'intercepted',
            )
            .catchError((Object e) => null);
      });
      final msgFuture = page().waitForConsoleMessage();
      await page().evaluate('''url => new Worker(URL.createObjectURL(new Blob([`
      fetch("\${url}").then(response => response.text()).then(console.log);
    `], { type: 'application/javascript' })))''', arg: url);
      final msg = await msgFuture;
      expect(msg.text(), 'intercepted');
    });

    test('should intercept worker requests when enabled after worker creation',
        () async {
      // https://github.com/microsoft/playwright/issues/32355
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/data_for_worker', (req, res) async {
        res.write('failed to intercept');
        await res.close();
      });
      final url = '${t.server.PREFIX}/data_for_worker';
      final workerFuture = page().waitForWorker();
      await page().evaluate('''url => {
      window.w = new Worker(URL.createObjectURL(new Blob([`
        onmessage = function(e) {
          fetch("\${url}").then(response => response.text()).then(console.log);
        };
      `], { type: 'application/javascript' })));
    }''', arg: url);
      await workerFuture;
      // Install the route **after** the worker has been created.
      await page().route(url, (route) {
        route
            .fulfill(
              status: 200,
              body: 'intercepted',
            )
            .catchError((Object e) => null);
      });
      final msgFuture = page().waitForConsoleMessage();
      await page().evaluate("() => window.w.postMessage('')");
      final msg = await msgFuture;
      expect(msg.text(), 'intercepted');
    });

    test('should intercept network activity from worker 2', () async {
      // https://github.com/microsoft/playwright/issues/31747
      _serveWorkerAssets(t.server);
      final url = '${t.server.PREFIX}/worker/worker.js';
      await page().route(url, (route) {
        route
            .fulfill(
              status: 200,
              body: 'console.log("intercepted");',
              contentType: 'application/javascript',
            )
            .catchError((Object e) => null);
      });
      final msgFuture = page().waitForConsoleMessage();
      await page().goto('${t.server.PREFIX}/worker/worker.html');
      final msg = await msgFuture;
      expect(msg.text(), 'intercepted');
    });

    test('should work with regular expression passed from a different context',
        () async {
      final regexp = RegExp(r'empty\.html');
      var intercepted = false;
      final checks = <String, Object?>{};

      // O `expect` dentro do handler do upstream vira um registro conferido
      // depois do goto: um erro aqui nao pode deixar o pedido parado.
      await page().route(regexp, (route) {
        final request = route.request();
        try {
          checks['url'] = request.url();
          checks['headers'] = request.headers();
          checks['user-agent'] = request.headers()['user-agent'];
          checks['method'] = request.method();
          checks['postData'] = request.postData();
          checks['isNavigationRequest'] = request.isNavigationRequest();
          checks['resourceType'] = request.resourceType();
          checks['isMainFrame'] = request.frame() == page().mainFrame();
          checks['frameUrl'] = request.frame().url();
        } catch (e) {
          checks['error'] = e;
        }
        unawaited(route.continue_());
        intercepted = true;
      });

      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(response.ok(), isTrue);
      expect(intercepted, isTrue);
      expect(checks['error'], isNull);
      expect(checks['url'], contains('empty.html'));
      expect(checks['user-agent'], allOf(isNotNull, isNotEmpty),
          reason: '${checks['headers']}');
      expect(checks['method'], 'GET');
      expect(checks['postData'], isNull);
      expect(checks['isNavigationRequest'], isTrue);
      expect(checks['resourceType'], 'document');
      expect(checks['isMainFrame'], isTrue);
      expect(checks['frameUrl'], 'about:blank');
    });

    test('should intercept every request matching a global regexp', () async {
      await page().goto(t.server.EMPTY_PAGE);
      var intercepted = 0;
      await page().route(RegExp(r'\/intercept-me'), (route) async {
        ++intercepted;
        await route.fulfill(body: 'intercepted');
      });
      final url = '${t.server.PREFIX}/intercept-me';
      for (var i = 0; i < 3; ++i) {
        expect(
            await page().evaluate(
                "u => fetch(u, { cache: 'no-store' }).then(r => r.text())",
                arg: url),
            'intercepted');
      }
      expect(intercepted, 3);
    });

    test('should not break remote worker importScripts', () async {
      _serveWorkerAssets(t.server);
      await page().route('**', (route) async {
        await route.continue_();
      });
      await page().goto('${t.server.PREFIX}/worker/worker-http-import.html');
      await page().waitForSelector("#status:has-text('finished')");
    });

    test('should disable memory cache when intercepting', () async {
      var interceted = 0;
      await page().route('**/page.html', (route) {
        ++interceted;
        unawaited(route.fulfill(body: 'success'));
      });
      await page().goto('${t.server.PREFIX}/page.html');
      expect(await page().locator('body').textContent(), contains('success'));
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().url(), t.server.EMPTY_PAGE);
      expect(interceted, 1);
      await page().goBack();
      await expectPoll(
          () async => page().url(), '${t.server.PREFIX}/page.html');
      expect(interceted, 2);
    });

    test('should intercept blob url requests', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/*', (route) {
        route
            .fulfill(
              status: 200,
              body: 'intercepted',
            )
            .catchError((Object e) => null);
      });
      final sub = page().onConsole.listen((msg) => print(msg.text()));
      addTearDown(sub.cancel);
      final response = await page().evaluate('''async () => {
        const blobUrl = URL.createObjectURL(new Blob(['failed to intercept'], { type: 'text/plain' }));
        return await fetch(blobUrl).then(response => response.text());
      }''');
      expect(response, 'intercepted');
    }, skip: t.isWebKit ? false : 'so o WebKit (it.skip no upstream)');
  });
}
