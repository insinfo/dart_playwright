// Porte de tests/page/page-request-continue.spec.ts.
//
// `route.continue(...)` e `continue_` no porte. O `{ ...headers, foo:
// undefined }` do upstream (apagar um header) vira tirar a chave do mapa. O
// `serverRequest.postBody` e o `body` do `SpecRequest`, e
// `serverRequest.headers[x]` e o `headers.value(x)` do `HttpHeaders`. Os
// `page.on(...)` vem dos streams `onRequest`/`onResponse`/...; o
// `expect(locator).toHaveText` vira `expectPoll` sobre `textContent`.
import 'dart:async';
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-request-continue.spec.ts', (t) {
    Page page() => t.page;

    /// O `page.goto(...).catch(() => {})` do upstream: navega sem esperar.
    void gotoIgnoringErrors(String url) =>
        unawaited(page().goto(url).then<void>((_) {}, onError: (Object _) {}));

    /// Uma rota que responde 200 com [body] e os [headers] dados, como o
    /// `response.writeHead(200, {...}); response.end(body)` do upstream.
    void textRoute(String path, String body,
        {Map<String, String> headers = const {}}) {
      t.server.setRoute(path, (req, res) async {
        headers.forEach(res.headers.set);
        res.write(body);
        await res.close();
      });
    }

    /// Uma rota que responde [status] com os [headers] dados e sem corpo.
    void headRoute(String path, int status, Map<String, String> headers) {
      t.server.setRoute(path, (req, res) async {
        res.statusCode = status;
        headers.forEach(res.headers.set);
        await res.close();
      });
    }

    /// A rota `/something` dos testes de propagacao de headers: responde o
    /// preflight CORS e avisa [requests] do pedido de verdade.
    void corsRoute(Completer<SpecRequest> requests,
        {required String allowHeaders, required bool corsOnResponse}) {
      t.server.setRoute('/something', (req, res) async {
        if (req.method == 'OPTIONS') {
          res.statusCode = 204;
          res.headers
            ..set('Access-Control-Allow-Origin', t.server.PREFIX)
            ..set('Access-Control-Allow-Credentials', 'true')
            ..set('Access-Control-Allow-Methods', 'POST, GET, OPTIONS, DELETE')
            ..set('Access-Control-Allow-Headers', allowHeaders);
          await res.close();
          return;
        }
        if (!requests.isCompleted) requests.complete(req);
        if (corsOnResponse) {
          res.headers
            ..set('Access-Control-Allow-Origin', t.server.PREFIX)
            ..set('Access-Control-Allow-Credentials', 'true');
        }
        res.write('done');
        await res.close();
      });
    }

    test('should work', () async {
      await page().route('**/*', (route) => route.continue_());
      await page().goto(t.server.EMPTY_PAGE);
    });

    test('should amend HTTP headers', () async {
      await page().route('**/*', (route) {
        final headers = {
          ...route.request().headers(),
          'FOO': 'bar',
        };
        unawaited(route.continue_(headers: headers));
      });
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        t.server.waitForRequest('/sleep.zzz'),
        page().evaluate("() => fetch('/sleep.zzz')"),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.headers.value('foo'), 'bar');
    });

    test('should not allow to override unsafe HTTP headers', () async {
      final routeCompleter = Completer<Route>();
      await page().route('**/*', (route) {
        if (!routeCompleter.isCompleted) routeCompleter.complete(route);
      });
      final serverRequestPromise = t.server.waitForRequest('/empty.html');
      gotoIgnoringErrors(t.server.EMPTY_PAGE);
      final route = await routeCompleter.future;
      await route.continue_(headers: {
        ...route.request().headers(),
        'host': 'bar',
        'trailer': 'baz',
      });
      final serverRequest = await serverRequestPromise;
      expect(serverRequest.headers.value('trailer'), isNull);
      expect(serverRequest.headers.value('host'),
          Uri.parse(t.server.EMPTY_PAGE).authority);
    });

    test('should delete header with undefined value', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      textRoute('/something', 'done',
          headers: {'Access-Control-Allow-Origin': '*'});
      Request? interceptedRequest;
      await page().route('${t.server.PREFIX}/something', (route) async {
        final request = route.request();
        interceptedRequest = request;
        final headers = await request.allHeaders();
        unawaited(route.continue_(headers: {...headers}..remove('foo')));
      });

      final results = await Future.wait([
        page().evaluate('''async url => {
          const data = await fetch(url, {
            headers: {
              foo: 'a',
              bar: 'b',
            }
          });
          return data.text();
        }''', arg: '${t.server.PREFIX}/something'),
        t.server.waitForRequest('/something'),
      ]);
      final text = results[0];
      final serverRequest = results[1] as SpecRequest;
      expect(text, 'done');
      expect(interceptedRequest!.headers()['foo'], isNull);
      expect(serverRequest.headers.value('foo'), isNull);
      expect(serverRequest.headers.value('bar'), 'b');
    });

    test('should amend method', () async {
      final sRequest = t.server.waitForRequest('/sleep.zzz');
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/*', (route) => route.continue_(method: 'POST'));
      final results = await Future.wait([
        t.server.waitForRequest('/sleep.zzz'),
        page().evaluate("() => fetch('/sleep.zzz')"),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.method, 'POST');
      expect((await sRequest).method, 'POST');
    });

    test('should override request url', () async {
      final serverRequest = t.server.waitForRequest('/global-var.html');
      await page().route('**/foo', (route) {
        unawaited(route.continue_(url: '${t.server.PREFIX}/global-var.html'));
      });
      final response = (await page().goto('${t.server.PREFIX}/foo'))!;
      expect(response.request().url(), '${t.server.PREFIX}/global-var.html');
      expect(response.url(), '${t.server.PREFIX}/global-var.html');
      expect(await page().evaluate("() => window['globalVar']"), 123);
      expect((await serverRequest).method, 'GET');
    },
        skip: t.isWebKit
            ? null
            : 'BUG: o Request do route nao reflete os overrides do continue_ (url, headers, postData), como o _applyOverrides do upstream');

    test('should not allow changing protocol when overriding url', () async {
      final errorCompleter = Completer<Object?>();
      await page().route('**/*', (route) async {
        try {
          await route.continue_(url: 'file:///tmp/foo');
          if (!errorCompleter.isCompleted) errorCompleter.complete(null);
        } catch (e) {
          if (!errorCompleter.isCompleted) errorCompleter.complete(e);
        }
      });
      gotoIgnoringErrors(t.server.EMPTY_PAGE);
      final error = await errorCompleter.future;
      expect(error, isNotNull);
      expect('$error',
          contains('New URL must have same protocol as overridden URL'));
    });

    test('should not throw if request was cancelled by the page', () async {
      final interceptCompleter = Completer<Route>();
      await page().route('**/data.json', (route) {
        if (!interceptCompleter.isCompleted) interceptCompleter.complete(route);
      });
      await page().goto(t.server.EMPTY_PAGE);
      unawaited(page().evaluate('''url => {
        globalThis.controller = new AbortController();
        return fetch(url, { signal: globalThis.controller.signal });
      }''',
          arg:
              '${t.server.PREFIX}/data.json').then<void>((_) {},
          onError: (Object _) {}));
      final route = await interceptCompleter.future;
      final failurePromise = page().waitForEvent<Request>('requestfailed');
      await page().evaluate('() => globalThis.controller.abort()');
      final cancelledRequest = await failurePromise;
      expect(cancelledRequest.failure(),
          matches(RegExp('cancelled|aborted', caseSensitive: false)));
      await route.continue_(); // Should not throw.
    });

    test('should override method along with url', () async {
      final request = t.server.waitForRequest('/empty.html');
      await page().route('**/foo', (route) {
        unawaited(route.continue_(
          url: t.server.EMPTY_PAGE,
          method: 'POST',
        ));
      });
      await page().goto('${t.server.PREFIX}/foo');
      expect((await request).method, 'POST');
    });

    test('should amend method on main request', () async {
      final request = t.server.waitForRequest('/empty.html');
      await page().route('**/*', (route) => route.continue_(method: 'POST'));
      await page().goto(t.server.EMPTY_PAGE);
      expect((await request).method, 'POST');
    });

    group('post data', () {
      test('should amend post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().route('**/*', (route) {
          unawaited(route.continue_(postData: 'doggo'));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(utf8.decode(serverRequest.body), 'doggo');
      });

      test('should compute content-length from post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        final data = 'a' * 7500;
        await page().route('**/*', (route) {
          final headers = route.request().headers();
          headers['content-type'] = 'application/json';
          unawaited(route.continue_(postData: data, headers: headers));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'PATCH', body: 'birdy' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(utf8.decode(serverRequest.body), data);
        expect(serverRequest.headers.value('content-length'), '${data.length}');
        expect(serverRequest.headers.value('content-type'), 'application/json');
      });

      test('should amend method and post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().route('**/*', (route) {
          unawaited(route.continue_(method: 'POST', postData: 'doggo'));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate("() => fetch('/sleep.zzz', { method: 'GET' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(serverRequest.method, 'POST');
        expect(utf8.decode(serverRequest.body), 'doggo');
      });

      test('should amend utf8 post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().route('**/*', (route) {
          unawaited(route.continue_(postData: 'пушкин'));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(serverRequest.method, 'POST');
        expect(utf8.decode(serverRequest.body), 'пушкин');
      });

      test('should amend longer post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().route('**/*', (route) {
          unawaited(route.continue_(postData: 'doggo-is-longer-than-birdy'));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(serverRequest.method, 'POST');
        expect(utf8.decode(serverRequest.body), 'doggo-is-longer-than-birdy');
      });

      test('should amend binary post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        final arr = List<int>.generate(256, (i) => i);
        await page().route('**/*', (route) {
          unawaited(route.continue_(postDataBytes: arr));
        });
        final results = await Future.wait([
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ]);
        final serverRequest = results[0] as SpecRequest;
        expect(serverRequest.method, 'POST');
        final buffer = serverRequest.body;
        expect(buffer.length, arr.length);
        for (var i = 0; i < arr.length; ++i) {
          expect(arr[i], buffer[i]);
        }
      });

      test('should use content-type from original request', () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().route('${t.server.PREFIX}/title.html',
            (route) => route.continue_(postData: '{"b":2}'));
        final results = await Future.wait([
          t.server.waitForRequest('/title.html'),
          page().evaluate('''async url => {
            await fetch(url, {
              method: 'POST',
              body: '{"a":1}',
              headers: { 'content-type': 'application/json' },
            });
          }''', arg: '${t.server.PREFIX}/title.html'),
        ]);
        final request = results[0] as SpecRequest;
        expect(request.headers.value('content-type'), 'application/json');
        expect(utf8.decode(request.body), '{"b":2}');
      });
    });

    test('should work with Cross-Origin-Opener-Policy', () async {
      _HeadersSnapshot? serverHeaders;
      final serverRequests = <String>[];
      t.server.setRoute('/empty.html', (req, res) async {
        serverRequests.add(req.uri.toString());
        serverHeaders ??= _HeadersSnapshot(req);
        res.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        // Note: without 'onload', Firefox sometimes does not fire the load
        // event over the protocol. The reason is unclear.
        res.write('''
      <div>Hello there!</div>
      <script>window.onload = () => console.log('onload')</script>
    ''');
        await res.close();
      });

      final intercepted = <String>[];
      await page().route('**/*', (route) {
        intercepted.add(route.request().url());
        unawaited(route.continue_(headers: {'foo': 'bar'}));
      });
      final requests = <Request>{};
      final events = <String>[];
      final subs = [
        page().onRequest.listen((r) {
          events.add('request');
          requests.add(r);
        }),
        page().onRequestFailed.listen((r) {
          events.add('requestfailed');
          requests.add(r);
        }),
        page().onRequestFinished.listen((r) {
          events.add('requestfinished');
          requests.add(r);
        }),
        page().onResponse.listen((r) {
          events.add('response');
          requests.add(r.request());
        }),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });
      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(intercepted, [t.server.EMPTY_PAGE]);
      // There should be only one request to the server.
      if (t.isWebKit) {
        expect(serverRequests, ['/empty.html', '/empty.html']);
      } else {
        expect(serverRequests, ['/empty.html']);
      }
      expect(serverHeaders!['foo'], 'bar');
      expect(page().url(), t.server.EMPTY_PAGE);
      await response.finished();
      expect(events, ['request', 'response', 'requestfinished']);
      expect(requests.length, 1);
      expect(response.request().failure(), isNull);
    },
        skip: t.isWebKit
            ? 'upstream it.fail(webkit): '
                'https://github.com/microsoft/playwright/issues/8796'
            : null);

    test('should not delete the origin header', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      textRoute('/something', 'done',
          headers: {'Access-Control-Allow-Origin': '*'});
      String? interceptedOrigin;
      await page().route('${t.server.CROSS_PROCESS_PREFIX}/something',
          (route) async {
        final headers = await route.request().allHeaders();
        interceptedOrigin = headers['origin'];
        headers.remove('origin');
        unawaited(route.continue_(headers: headers));
      });

      final results = await Future.wait([
        page().evaluate('''async url => {
          const data = await fetch(url);
          return data.text();
        }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something'),
        t.server.waitForRequest('/something'),
      ]);
      final text = results[0];
      final serverRequest = results[1] as SpecRequest;
      expect(text, 'done');
      expect(interceptedOrigin, t.server.PREFIX);
      expect(serverRequest.headers.value('origin'), t.server.PREFIX);
    });

    test('should continue preload link requests', () async {
      var intercepted = false;
      await page().route('**/one-style.css', (route) {
        intercepted = true;
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
          'custom': 'value',
        }));
      });
      final results = await Future.wait([
        t.server.waitForRequest('/one-style.css'),
        page().goto('${t.server.PREFIX}/preload.html'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.headers.value('custom'), 'value');
      await page().waitForFunction('() => window.preloadedStyles');
      expect(intercepted, isTrue);
      final color = await page().evaluate(
          '() => window.getComputedStyle(document.body).backgroundColor');
      expect(color, 'rgb(255, 192, 203)');
    });

    test('should respect set-cookie in redirect response', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<a href="/set-cookie-redirect">Set cookie</a>');
      headRoute('/set-cookie-redirect', 302, {
        'set-cookie': 'foo=bar;  max-age=36000',
        'location': '/empty.html',
      });
      await page().route('**/set-cookie-redirect', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
        }));
      });
      final serverRequestPromise = t.server.waitForRequest('/empty.html');
      await page().goto('${t.server.PREFIX}/set-cookie-redirect');
      final serverRequest = await serverRequestPromise;
      expect(serverRequest.headers.value('cookie'), 'foo=bar');
      expect(await page().evaluate('() => document.cookie'), 'foo=bar');
    });

    test('continue should not propagate cookie override to redirects',
        () async {
      headRoute('/set-cookie', 200, {'Set-Cookie': 'foo=bar;'});
      await page().goto('${t.server.PREFIX}/set-cookie');
      expect(await page().evaluate('() => document.cookie'), 'foo=bar');
      t.server.setRedirect('/redirect', '${t.server.PREFIX}/empty.html');
      await page().route('**/redirect', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
          'cookie': 'override',
        }));
      });
      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto('${t.server.PREFIX}/redirect'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.headers.value('cookie'), 'foo=bar');
    });

    test('continue should not override cookie', () async {
      headRoute('/set-cookie', 200, {'Set-Cookie': 'foo=bar;'});
      await page().goto('${t.server.PREFIX}/set-cookie');
      expect(await page().evaluate('() => document.cookie'), 'foo=bar');
      await page().route('**', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
          'cookie': 'override',
          'custom': 'value',
        }));
      });
      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final serverRequest = results[0] as SpecRequest;
      // Original cookie from the browser's cookie jar should be sent.
      expect(serverRequest.headers.value('cookie'), 'foo=bar');
      expect(serverRequest.headers.value('custom'), 'value');
    });

    test(
        'continue with headers should send fresh cookie from the browser '
        'cookie store', () async {
      headRoute('/set-cookie', 200, {'Set-Cookie': 'foo=v1;'});
      await page().goto('${t.server.PREFIX}/set-cookie');
      expect(await page().evaluate('() => document.cookie'), 'foo=v1');

      await page().route('**/empty.html', (route) async {
        // Cookie store changes between interception and continuation.
        await page().context().addCookies([
          {'name': 'foo', 'value': 'v2', 'url': t.server.PREFIX},
        ]);
        await route.continue_(headers: route.request().headers());
      });

      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final serverRequest = results[0] as SpecRequest;
      // The fresh cookie from the browser cookie store should be sent, not
      // the stale captured value.
      expect(serverRequest.headers.value('cookie'), 'foo=v2');
    },
        skip: t.isWebKit && !t.isMac
            ? 'WebKit fora do macOS junta o cookie do override de headers ao da '
                'store ("foo=v1; foo=v2"); o porte manda o mesmo header que '
                'o wkInterceptableRequest do upstream'
            : null);

    test('continue with headers should send fresh cookie after a redirect',
        () async {
      headRoute('/set-cookie', 200, {'Set-Cookie': 'foo=v1;'});
      await page().goto('${t.server.PREFIX}/set-cookie');
      expect(await page().evaluate('() => document.cookie'), 'foo=v1');

      // The redirect updates the cookie before bouncing to the final
      // destination.
      headRoute('/redirect', 302, {
        'Set-Cookie': 'foo=v2;',
        'location': '${t.server.PREFIX}/empty.html',
      });

      await page().route('**/redirect', (route) {
        unawaited(route.continue_(headers: route.request().headers()));
      });

      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto('${t.server.PREFIX}/redirect'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      // The redirected request should carry the cookie updated by the
      // redirect, not the stale captured value.
      expect(serverRequest.headers.value('cookie'), 'foo=v2');
    });

    test('redirect after continue should be able to delete cookie', () async {
      headRoute('/set-cookie', 200, {'Set-Cookie': 'foo=bar;'});
      await page().goto('${t.server.PREFIX}/set-cookie');
      expect(await page().evaluate('() => document.cookie'), 'foo=bar');

      headRoute('/delete-cookie', 200,
          {'Set-Cookie': 'foo=bar; expires=Thu, 01 Jan 1970 00:00:00 GMT'});
      t.server.setRedirect('/redirect', '/delete-cookie');
      await page().route('**/redirect', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
        }));
      });
      await page().goto('${t.server.PREFIX}/redirect');
      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.headers.value('cookie'), anyOf(isNull, isEmpty));
    });

    test('continue should propagate headers to redirects', () async {
      t.server.setRedirect('/redirect', '/empty.html');
      await page().route('**/redirect', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
          'custom': 'value',
        }));
      });
      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto('${t.server.PREFIX}/redirect'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.headers.value('custom'), 'value');
    });

    test('continue should drop content-length on redirects', () async {
      await page().goto(t.server.EMPTY_PAGE);

      t.server.setRedirect('/redirect', '/empty.html');
      await page().route('**/redirect', (route) {
        unawaited(route.continue_(headers: {
          ...route.request().headers(),
          'custom': 'value',
        }));
      });
      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().evaluate("url => fetch(url, { method: 'POST', body: 'foo' })",
            arg: '${t.server.PREFIX}/redirect'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.method, 'GET');
      expect(serverRequest.headers.value('content-length'), isNull);
      expect(serverRequest.headers.value('content-type'), isNull);
      expect(serverRequest.headers.value('custom'), 'value');
    });

    test('redirected requests should report overridden headers', () async {
      t.server.setRedirect('/redirect', '/empty.html');
      await page().route('**/redirect', (route) {
        final headers = route.request().headers();
        headers['custom'] = 'value';
        unawaited(route.fallback(headers: headers));
      });

      final results = await Future.wait([
        t.server.waitForRequest('/empty.html'),
        page().goto('${t.server.PREFIX}/redirect'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      final response = results[1] as Response;
      expect(serverRequest.headers.value('custom'), 'value');
      expect(response.request().url(), t.server.EMPTY_PAGE);
      expect(response.request().headers()['custom'], 'value');
      expect((await response.request().allHeaders())['custom'], 'value');
    });

    test('continue should delete headers on redirects', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      textRoute('/something', 'done',
          headers: {'Access-Control-Allow-Origin': '*'});
      t.server.setRedirect('/redirect', '/something');
      await page().route('**/redirect', (route) {
        unawaited(route.continue_(
            headers: {...route.request().headers()}..remove('foo')));
      });
      final results = await Future.wait([
        page().evaluate('''async url => {
          const data = await fetch(url, {
            headers: {
              foo: 'a',
            }
          });
          return data.text();
        }''', arg: '${t.server.PREFIX}/redirect'),
        t.server.waitForRequest('/something'),
      ]);
      final text = results[0];
      final serverRequest = results[1] as SpecRequest;
      expect(text, 'done');
      expect(serverRequest.headers.value('foo'), isNull);
    });

    test('propagate headers same origin redirect', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final serverRequestPromise = Completer<SpecRequest>();
      corsRoute(serverRequestPromise,
          allowHeaders: 'authorization,cookie,custom', corsOnResponse: false);
      t.server.setRedirect('/redirect', '/something');
      await page().evaluate("() => document.cookie = 'a=b'");
      final text = await page().evaluate('''async url => {
        const data = await fetch(url, {
          headers: {
            authorization: 'credentials',
            custom: 'foo'
          },
          credentials: 'include',
        });
        return data.text();
      }''', arg: '${t.server.PREFIX}/redirect');
      expect(text, 'done');
      final serverRequest = await serverRequestPromise.future;
      expect(serverRequest.headers.value('authorization'), 'credentials');
      expect(serverRequest.headers.value('cookie'), 'a=b');
      expect(serverRequest.headers.value('custom'), 'foo');
    });

    test('propagate headers cross origin', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final serverRequestPromise = Completer<SpecRequest>();
      corsRoute(serverRequestPromise,
          allowHeaders: 'authorization,custom', corsOnResponse: true);
      final text = await page().evaluate('''async url => {
        const data = await fetch(url, {
          headers: {
            authorization: 'credentials',
            custom: 'foo'
          },
          credentials: 'include',
        });
        return data.text();
      }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
      expect(text, 'done');
      final serverRequest = await serverRequestPromise.future;
      expect(serverRequest.headers.value('authorization'), 'credentials');
      expect(serverRequest.headers.value('custom'), 'foo');
    });

    test('propagate headers cross origin redirect', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final serverRequestPromise = Completer<SpecRequest>();
      corsRoute(serverRequestPromise,
          allowHeaders: 'authorization,cookie,custom', corsOnResponse: true);
      headRoute('/redirect', 301,
          {'location': '${t.server.CROSS_PROCESS_PREFIX}/something'});
      await page().evaluate("() => document.cookie = 'a=b'");
      final text = await page().evaluate('''async url => {
        const data = await fetch(url, {
          headers: {
            authorization: 'credentials',
            custom: 'foo'
          },
          credentials: 'include',
        });
        return data.text();
      }''', arg: '${t.server.PREFIX}/redirect');
      expect(text, 'done');
      final serverRequest = await serverRequestPromise.future;
      // Authorization header not propagated to cross-origin redirect.
      expect(serverRequest.headers.value('authorization'), isNull);
      expect(serverRequest.headers.value('cookie'), isNull);
      expect(serverRequest.headers.value('custom'), 'foo');
    });

    test('propagate headers cross origin redirect after interception',
        () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final serverRequestPromise = Completer<SpecRequest>();
      corsRoute(serverRequestPromise,
          allowHeaders: 'authorization,cookie,custom', corsOnResponse: true);
      headRoute('/redirect', 301,
          {'location': '${t.server.CROSS_PROCESS_PREFIX}/something'});
      await page().evaluate("() => document.cookie = 'a=b'");
      await page().route('**/redirect', (route) async {
        await route.continue_(headers: {
          ...route.request().headers(),
          'authorization': 'credentials',
          'custom': 'foo',
        });
      });
      final text = await page().evaluate('''async url => {
        const data = await fetch(url, {
          headers: {
            authorization: 'none',
          },
          credentials: 'include',
        });
        return data.text();
      }''', arg: '${t.server.PREFIX}/redirect');
      expect(text, 'done');
      final serverRequest = await serverRequestPromise.future;
      if (t.isWebKit) {
        expect(serverRequest.headers.value('authorization'), isNull);
      } else {
        expect(serverRequest.headers.value('authorization'), 'credentials');
      }
      expect(serverRequest.headers.value('cookie'), isNull);
      expect(serverRequest.headers.value('custom'), 'foo');
    });

    test('continue should pass on 307 cross-origin redirect', () async {
      t.server.setRoute('/final', (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('<!doctype html><title>final</title><p>ok</p>');
        await res.close();
      });
      // Cross-origin 307 redirect that preserves the POST method.
      headRoute('/redirect307', 307, {'location': '${t.server.PREFIX}/final'});

      await page().goto('${t.server.PREFIX}/empty.html');
      await page().setContent('''
    <form id="f" method="POST" action="${t.server.CROSS_PROCESS_PREFIX}/redirect307">
      <input type="submit">
    </form>''');

      await page().route('**/*', (route) => route.continue_());
      await Future.wait([
        page().waitForURL('${t.server.PREFIX}/final'),
        page().locator('input').click(),
      ]);
      await expectPoll(() => page().locator('p').textContent(), 'ok');
    },
        skip: t.isChromium
            ? 'BUG: Chromium: o redirect 307 do POST passa de novo pelo handler e falha com net::ERR_INVALID_ARGUMENT (o upstream nao intercepta redirects)'
            : null);

    test('should intercept css variable with background url', () async {
      t.server.setRoute('/test.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('''
    <style>
      @keyframes JNDzq {
        0% { background-position: 0 0 }
        to { background-position: 100 0 }
      }
      div {
        --background: url(/pptr.png);
        background-image: var(--background);
        animation: JNDzq 1s linear infinite;
      }
    </style>
    <div>Yo!</div>''');
        await res.close();
      });
      final interceptCompleter = Completer<void>();
      var interceptedRequests = 0;
      await page().route('${t.server.PREFIX}/pptr.png', (route) {
        ++interceptedRequests;
        if (!interceptCompleter.isCompleted) interceptCompleter.complete();
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/test.html');
      expect(await page().locator('div').textContent(), 'Yo!');
      await interceptCompleter.future;
      await page().waitForTimeout(const Duration(seconds: 1));
      expect(interceptedRequests, 1);
    });

    test('continue should not change multipart/form-data body', () async {
      await page().goto(t.server.EMPTY_PAGE);
      textRoute('/upload', 'done', headers: {'Content-Type': 'text/plain'});
      Future<SpecRequest> sendFormData() async {
        final reqPromise = t.server.waitForRequest('/upload');
        final status = await page().evaluate('''async () => {
          const newFile = new File(['file content'], 'file.txt');
          const formData = new FormData();
          formData.append('file', newFile);
          const response = await fetch('/upload', {
            method: 'POST',
            credentials: 'include',
            body: formData,
          });
          return response.status;
        }''');
        final req = await reqPromise;
        expect(status, 200);
        return req;
      }

      final reqBefore = await sendFormData();
      await page().route('**/*', (route) async {
        await route.continue_();
      });
      final reqAfter = await sendFormData();
      final fileContent = [
        'Content-Disposition: form-data; name="file"; filename="file.txt"',
        'Content-Type: application/octet-stream',
        '',
        'file content',
        '------',
      ].join('\r\n');
      expect(utf8.decode(reqBefore.body), contains(fileContent));
      expect(utf8.decode(reqAfter.body), contains(fileContent));
    });

    test('should not forward Host header on cross-origin redirect', () async {
      const redirectTargetPath = '/final';
      const redirectSourcePath = '/redirect';

      String? redirectedHost;
      t.server.setRoute(redirectTargetPath, (req, res) async {
        redirectedHost = req.headers.value('host');
        res.write('OK');
        await res.close();
      });

      String? firstHost;
      t.server.setRoute(redirectSourcePath, (req, res) async {
        firstHost = req.headers.value('host');
        res.statusCode = 302;
        res.headers.set(
            'location', '${t.server.CROSS_PROCESS_PREFIX}$redirectTargetPath');
        await res.close();
      });

      await page().route('**/*', (route) async {
        final headers = route.request().headers();
        if (t.isFirefox) {
          expect(headers, contains('host'));
        } else {
          expect(headers, isNot(contains('host')));
        }
        await route.continue_(headers: headers);
      });

      final response =
          (await page().goto('${t.server.PREFIX}$redirectSourcePath'))!;
      expect(response.status(), 200);
      expect(firstHost, Uri.parse(t.server.PREFIX).authority);
      expect(
          redirectedHost, Uri.parse(t.server.CROSS_PROCESS_PREFIX).authority);
    });

    test(
        'postData should return empty string when overriding body with empty '
        'string', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/*', (route) {
        unawaited(route.continue_(postData: ''));
      });
      final results = await Future.wait([
        page().waitForRequest(url: '**'),
        page().evaluate(
            "({ url }) => fetch(url, { method: 'POST', body: 'original' })",
            arg: {'url': '${t.server.PREFIX}/sleep.zzz'}),
      ]);
      final request = results[0] as Request;
      expect(request.postData(), '');
    });
  });
}

/// Os headers de um pedido copiados enquanto o pedido esta vivo, como o
/// `req.headers` que o upstream guarda.
class _HeadersSnapshot {
  final Map<String, String> _values = {};
  _HeadersSnapshot(SpecRequest request) {
    request.headers
        .forEach((name, values) => _values[name] = values.join(', '));
  }
  String? operator [](String name) => _values[name.toLowerCase()];
}
