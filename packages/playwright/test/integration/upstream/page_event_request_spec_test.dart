// Porte de tests/page/page-event-request.spec.ts.
//
// O `page.on('request' | 'requestfailed' | ...)` do upstream vem dos streams
// `onRequest`/`onRequestFailed`/...; o `page.waitForEvent('request')` e o
// `waitForRequest()`. `request.failure()` devolve o `errorText` direto.
//
// Os assets serviceworkers/fetchdummy e serviceworkers/stub do upstream nao
// estao em test/assets; este arquivo os serve com `setRoute`, com o mesmo
// conteudo.
import 'dart:async';
import 'dart:io';

import 'package:playwright/playwright.dart';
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

/// tests/assets/serviceworkers/stub/{sw.html,sw.js}.
void _serveStub(PageSpecsServer server) {
  _serve(server, '/serviceworkers/stub/sw.html', 'text/html', '''
<script>
  window.registrationPromise = navigator.serviceWorker.register('sw.js');
  window.activationPromise = new Promise(resolve => navigator.serviceWorker.oncontrollerchange = resolve);
</script>
''');
  _serve(server, '/serviceworkers/stub/sw.js', 'application/javascript', r'''
const kSwHtml = `
<script>
  window.registrationPromise = navigator.serviceWorker.register('sw.js');
  window.activationPromise = navigator.serviceWorker.controller ? Promise.resolve() : new Promise(resolve => navigator.serviceWorker.oncontrollerchange = resolve);
  window.fromSW = true;
</script>
`;

self.addEventListener('fetch', event => {
  if (event.request.url.endsWith('sw.html')) {
    const blob = new Blob([kSwHtml], { type: 'text/html' });
    const response = new Response(blob, { status: 200 , statusText: 'OK' });
    event.respondWith(response);
    return;
  }
  if (event.request.url.includes('error')) {
    event.respondWith(Promise.reject(new Error('uh oh')));
    return;
  }
  const slash = event.request.url.lastIndexOf('/');
  const name = event.request.url.substring(slash + 1);
  const blob = new Blob(['responseFromServiceWorker:' + name], { type: name.endsWith('.css') ? 'text/css' : 'application/javascript' });
  const response = new Response(blob, {status: 200 , statusText: 'OK' });
  event.respondWith(response);
});

self.addEventListener('activate', event => {
  event.waitUntil(clients.claim());
});
''');
}

/// O handler `/cors` dos testes de preflight OPTIONS.
void _corsRoute(PageSpecsServer server, List<String> serverRequests) {
  server.setRoute('/cors', (req, res) async {
    serverRequests.add('${req.method} ${req.uri}');
    if (req.method == 'OPTIONS') {
      res.statusCode = 204;
      res.headers.set('Access-Control-Allow-Origin', '*');
      res.headers
          .set('Access-Control-Allow-Methods', 'GET, POST, PUT, OPTIONS');
      res.headers.set('Access-Control-Allow-Headers', '*');
      await res.close();
      return;
    }
    res.statusCode = 200;
    res.headers.set('Content-type', 'text/plain');
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.write('Hello there!');
    await res.close();
  });
}

const _corsFetch = '''async url => {
  const response = await fetch(url, {
    method: 'POST',
    body: '',
    headers: {
      'Content-Type': 'application/json',
      'X-Custom-Header': 'test-value'
    }
  });
  return await response.text();
}''';

void main() {
  pageSpecs('page-event-request.spec.ts', (t) {
    Page page() => t.page;

    /// `page.on('request', ...)` ate o fim do teste.
    List<T> collect<T>(Stream<T> stream, [void Function(T)? also]) {
      final items = <T>[];
      final sub = stream.listen((item) {
        items.add(item);
        also?.call(item);
      });
      addTearDown(sub.cancel);
      return items;
    }

    test('should fire for navigation requests', () async {
      final requests = collect(page().onRequest);
      await page().goto(t.server.EMPTY_PAGE);
      expect(requests.length, 1);
    });

    test('should fire for iframes', () async {
      final requests = collect(page().onRequest);
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      expect(requests.length, 2);
    });

    test('should fire for fetches', () async {
      final requests = collect(page().onRequest);
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => fetch('/empty.html')");
      expect(requests.length, 2);
    });

    test('should fire for fetches with keepalive: true', () async {
      // https://github.com/microsoft/playwright/issues/34497
      final requests = collect(page().onRequest);
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => fetch('/empty.html', { keepalive: true })");
      expect(requests.length, 2);
    });

    test('should report requests and responses handled by service worker',
        () async {
      _serveFetchDummy(t.server);
      await page().goto('${t.server.PREFIX}/serviceworkers/fetchdummy/sw.html');
      await page().evaluate("() => window['activationPromise']");
      final requestFuture = page().waitForRequest();
      final swResponse =
          await page().evaluate("() => window['fetchDummy']('foo')");
      final request = await requestFuture;
      expect(swResponse, 'responseFromServiceWorker:foo');
      expect(request.url(), '${t.server.PREFIX}/serviceworkers/fetchdummy/foo');
      expect(request.serviceWorker(), isNull);
      final response = (await request.response())!;
      expect(
          response.url(), '${t.server.PREFIX}/serviceworkers/fetchdummy/foo');
      expect(await response.text(), 'responseFromServiceWorker:foo');
      expect(response.fromServiceWorker(), isTrue);

      final failedFuture = page().onRequestFailed.first;
      await page()
          .evaluate("() => window['fetchDummy']('error')")
          .catchError((Object e) => e);
      final failedRequest = await failedFuture;
      expect(failedRequest.url(),
          '${t.server.PREFIX}/serviceworkers/fetchdummy/error');
      expect(failedRequest.failure(), isNotNull);
      expect(failedRequest.serviceWorker(), isNull);
      expect(await failedRequest.response(), isNull);
    },
        skip: t.isChromium
            ? false
            : 'BUG: Response.fromServiceWorker() e sempre false fora do '
                'Chromium (ff/wk_network_manager nao preenchem o campo)');

    test(
        'should report requests and responses handled by service worker with routing',
        () async {
      _serveFetchDummy(t.server);
      final interceptedUrls = <String>[];
      await page().route('**/*', (route) {
        interceptedUrls.add(route.request().url());
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/serviceworkers/fetchdummy/sw.html');
      await page().evaluate("() => window['activationPromise']");
      final requestFuture = page().waitForRequest();
      final swResponse =
          await page().evaluate("() => window['fetchDummy']('foo')");
      final request = await requestFuture;
      expect(swResponse, 'responseFromServiceWorker:foo');
      expect(request.url(), '${t.server.PREFIX}/serviceworkers/fetchdummy/foo');
      expect(request.serviceWorker(), isNull);
      final response = (await request.response())!;
      expect(
          response.url(), '${t.server.PREFIX}/serviceworkers/fetchdummy/foo');
      expect(await response.text(), 'responseFromServiceWorker:foo');

      final failedFuture = page().onRequestFailed.first;
      await page()
          .evaluate("() => window['fetchDummy']('error')")
          .catchError((Object e) => e);
      final failedRequest = await failedFuture;
      expect(failedRequest.url(),
          '${t.server.PREFIX}/serviceworkers/fetchdummy/error');
      expect(failedRequest.failure(), isNotNull);
      expect(failedRequest.serviceWorker(), isNull);
      expect(await failedRequest.response(), isNull);

      final expectedUrls = [
        '${t.server.PREFIX}/serviceworkers/fetchdummy/sw.html'
      ];
      if (t.isWebKit) {
        expectedUrls.add('${t.server.PREFIX}/serviceworkers/fetchdummy/sw.js');
      }
      expect(interceptedUrls, expectedUrls);
    });

    test(
        'should report navigation requests and responses handled by service worker',
        () async {
      _serveStub(t.server);
      await page().goto('${t.server.PREFIX}/serviceworkers/stub/sw.html');
      await page().evaluate("() => window['activationPromise']");

      final reloadResponse = (await page().reload())!;
      expect(await page().evaluate('window.fromSW'), isTrue);
      expect(reloadResponse.url(),
          '${t.server.PREFIX}/serviceworkers/stub/sw.html');
      await page().evaluate("() => window['activationPromise']");

      if (!t.isFirefox) {
        // When SW fetch throws, Firefox does not fail the navigation,
        // but rather falls back to the real network.
        final failedFuture = page().onRequestFailed.first;
        await page().evaluate('''() => {
          window.location.href = '/serviceworkers/stub/error.html';
        }''');
        final failedRequest = await failedFuture;
        expect(failedRequest.url(),
            '${t.server.PREFIX}/serviceworkers/stub/error.html');
        expect(failedRequest.failure(),
            contains(t.isChromium ? 'net::ERR_FAILED' : 'uh oh'));
        expect(failedRequest.serviceWorker(), isNull);
        expect(await failedRequest.response(), isNull);
      }
    });

    test(
        'should report navigation requests and responses handled by service worker with routing',
        () async {
      _serveStub(t.server);
      await page().route('**/*', (route) => route.continue_());
      await page().goto('${t.server.PREFIX}/serviceworkers/stub/sw.html');
      await page().evaluate("() => window['activationPromise']");

      final reloadResponse = (await page().reload())!;
      expect(await page().evaluate('window.fromSW'), isTrue);
      expect(reloadResponse.url(),
          '${t.server.PREFIX}/serviceworkers/stub/sw.html');
      await page().evaluate("() => window['activationPromise']");

      if (!t.isFirefox) {
        // When SW fetch throws, Firefox does not fail the navigation,
        // but rather falls back to the real network.
        final failedFuture = page().onRequestFailed.first;
        await page().evaluate('''() => {
          window.location.href = '/serviceworkers/stub/error.html';
          // eslint-disable-next-line
          undefined
        }''');
        final failedRequest = await failedFuture;
        expect(failedRequest.url(),
            '${t.server.PREFIX}/serviceworkers/stub/error.html');
        expect(failedRequest.failure(),
            contains(t.isChromium ? 'net::ERR_FAILED' : 'uh oh'));
        expect(failedRequest.serviceWorker(), isNull);
        expect(await failedRequest.response(), isNull);
      }
    });

    test('should return response body when Cross-Origin-Opener-Policy is set',
        () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        // Note: without 'onload', Firefox sometimes does not fire the load event
        // over the protocol. The reason is unclear.
        res.write('''
      <div>Hello there!</div>
      <script>window.onload = () => console.log('onload')</script>
    ''');
        await res.close();
      });
      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(page().url(), t.server.EMPTY_PAGE);
      await response.finished();
      expect(response.request().failure(), isNull);
      expect(await response.text(), contains('Hello there!'));
    });

    test('should fire requestfailed when intercepting race', () async {
      final done = Completer<void>();
      var counter = 0;
      final failures = <Request>{};
      final alive = <Request>{};
      final subs = [
        page().onRequest.listen((request) {
          expect(alive.contains(request), isFalse);
          expect(failures.contains(request), isFalse);
          alive.add(request);
        }),
        page().onRequestFailed.listen((request) {
          expect(failures.contains(request), isFalse);
          expect(alive.contains(request), isTrue);
          alive.remove(request);
          failures.add(request);
          if (++counter == 10 && !done.isCompleted) done.complete();
        }),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });

      // Stall requests to make sure we don't get requestfinished.
      await page().route('**', (route) {});

      final empty = t.server.EMPTY_PAGE;
      await page().setContent('''
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <iframe src="$empty"></iframe>
    <script>
      function abortAll() {
        const frames = document.querySelectorAll("iframe");
        for (const frame of frames)
          frame.src = "about:blank";
      }
      abortAll();
    </script>
  ''');

      await done.future;
    },
        skip: t.isChromium
            ? false
            : 'This test is specifically testing Chromium race');

    test('main resource xhr should have type xhr', () async {
      // https://github.com/microsoft/playwright/issues/22812
      await page().goto(t.server.EMPTY_PAGE);
      final requestFuture = page().waitForRequest();
      await page().evaluate('''() => {
        const x = new XMLHttpRequest();
        x.open('GET', location.href, false);
        x.send();
      }''');
      final request = await requestFuture;
      expect(request.isNavigationRequest(), isFalse);
      expect(request.resourceType(), 'xhr');
    });

    test('should finish 204 request', () async {
      // https://github.com/microsoft/playwright/issues/32752
      t.server.setRoute('/204', (req, res) async {
        res.statusCode = 204;
        res.headers.set('Content-type', 'text/plain');
        await res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final reqPromise = Future.any([
        page()
            .onRequestFailed
            .firstWhere((r) => r.url().endsWith('/204'))
            .then((_) => 'requestfailed'),
        page()
            .onRequestFinished
            .firstWhere((r) => r.url().endsWith('/204'))
            .then((_) => 'requestfinished'),
      ]);
      unawaited(page()
          .evaluate('async url => { await fetch(url); }',
              arg: '${t.server.PREFIX}/204')
          .catchError((Object _) => null));
      expect(await reqPromise, 'requestfinished');
    }, skip: t.isChromium ? 'fixme no upstream para o Chromium' : false);

    test('<picture> resource should have type image', () async {
      // https://github.com/microsoft/playwright/issues/33148
      final requestFuture = page().waitForRequest();
      await page().setContent('''
      <picture>
        <source>
          <img src="https://www.wikipedia.org/portal/wikipedia.org/assets/img/Wikipedia-logo-v2@2x.png">
        </source>
      </picture>
    ''');
      final request = await requestFuture;
      expect(request.resourceType(), 'image');
    });

    // Chromium: requestWillBeSentEvent.frameId is undefined for OPTIONS.
    // WebKit: no requestWillBeSent event in the protocol for OPTIONS (at least on Mac).
    // Firefox: OPTIONS request can be dispatched.
    test('should not expose preflight OPTIONS request', () async {
      // https://github.com/microsoft/playwright/issues/36311
      final serverRequests = <String>[];
      _corsRoute(t.server, serverRequests);
      final clientRequests = <String>[];
      collect<Request>(
          page().onRequest,
          (request) =>
              clientRequests.add('${request.method()} ${request.url()}'));
      final response = await page()
          .evaluate(_corsFetch, arg: '${t.server.CROSS_PROCESS_PREFIX}/cors')
          .catchError((Object _) => null);
      expect(response, 'Hello there!');
      expect(serverRequests, [
        'OPTIONS /cors',
        'POST /cors',
      ]);
      expect(clientRequests, [
        'POST ${t.server.CROSS_PROCESS_PREFIX}/cors',
      ]);
    });

    test(
        'should not expose preflight OPTIONS request with network interception',
        () async {
      // https://github.com/microsoft/playwright/issues/36311
      final serverRequests = <String>[];
      _corsRoute(t.server, serverRequests);
      await page().route('**/*', (route) => route.continue_());
      final clientRequests = <String>[];
      collect<Request>(
          page().onRequest,
          (request) =>
              clientRequests.add('${request.method()} ${request.url()}'));
      final response = await page()
          .evaluate(_corsFetch, arg: '${t.server.CROSS_PROCESS_PREFIX}/cors')
          .catchError((Object _) => null);
      expect(response, 'Hello there!');
      // O porte nao tem BiDi; `isBidi` e sempre falso.
      expect(serverRequests, [
        if (!t.isChromium) 'OPTIONS /cors',
        'POST /cors',
      ]);
      expect(clientRequests, [
        'POST ${t.server.CROSS_PROCESS_PREFIX}/cors',
      ]);
    });

    test('should return last requests', () async {
      await page().goto('${t.server.PREFIX}/title.html');
      for (var i = 0; i < 200; ++i) {
        t.server.setRoute('/fetch?$i', (req, res) async {
          res.write('url:${t.server.PREFIX}${req.uri}');
          await res.close();
        });
      }

      // #0 is the navigation request, so start with #1.
      for (var i = 0; i < 99; ++i) {
        await page()
            .evaluate('url => fetch(url)', arg: '${t.server.PREFIX}/fetch?$i');
      }
      final first99Requests = await page().requests();
      first99Requests.removeAt(0);
      for (var i = 99; i < 199; ++i) {
        await page()
            .evaluate('url => fetch(url)', arg: '${t.server.PREFIX}/fetch?$i');
      }
      final last100Requests = await page().requests();
      final allRequests = [...first99Requests, ...last100Requests];

      // All 199 requests are fully functional.
      final received = await Future.wait(allRequests.map((request) async {
        final response = (await request.response())!;
        return {'text': await response.text(), 'url': request.url()};
      }));
      final expected = <Map<String, String>>[];
      for (var i = 0; i < 199; ++i) {
        final url = '${t.server.PREFIX}/fetch?$i';
        expected.add({'url': url, 'text': 'url:$url'});
      }
      expect(received, expected);
    });
  });
}
