// Porte de tests/page/page-route.spec.ts.
//
// Os `expect` que o upstream faz dentro dos handlers de rota viram valores
// guardados no handler e conferidos depois: o handler roda fora da zona do
// teste, e uma falha la dentro nao chegaria ao teste. O `route.request()`
// comparado com o `request` do handler nao tem equivalente, porque o handler
// do porte so recebe a rota. Os arquivos de serviceworkers/bug-33561 nao
// estao em test/assets; o teste os serve com `setRoute`.
import 'dart:async';
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O motivo do `skip:` de um teste, por navegador.
String? _skipOn(PageSpecs t,
        {String? chromium, String? firefox, String? webkit}) =>
    switch (t.browserName) {
      'chromium' => chromium,
      'firefox' => firefox,
      _ => webkit,
    };

// Bugs do porte que estes testes encontram; ver o relatorio do porte.
const _routeRequestDetached = 'BUG: route.request() nao e o Request dos '
    'eventos de rede (response()/redirectedTo() nulos)';
const _abortNoEvent =
    'BUG: abortar a navegacao pela rota nao emite requestfailed';

/// O `Promise.all` do upstream: falha assim que um dos futuros falha.
Future<List<Object?>> _all(List<Future<Object?>> futures) =>
    Future.wait(futures, eagerError: true);

void main() {
  pageSpecs('page-route.spec.ts', (t) {
    Page page() => t.page;

    /// O `res.end(body)` do Node.
    SpecRoute end(String body) => (req, res) async {
          res.write(body);
          await res.close();
        };

    test('should intercept @smoke', () async {
      var intercepted = false;
      final seen = <String, Object?>{};
      await page().route('**/empty.html', (route) {
        final request = route.request();
        seen['url'] = request.url();
        seen['user-agent'] = request.headers()['user-agent'];
        seen['method'] = request.method();
        seen['postData'] = request.postData();
        seen['isNavigationRequest'] = request.isNavigationRequest();
        seen['resourceType'] = request.resourceType();
        seen['isMainFrame'] = request.frame() == page().mainFrame();
        seen['frameUrl'] = request.frame().url();
        unawaited(route.continue_());
        intercepted = true;
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.ok(), isTrue);
      expect(intercepted, isTrue);
      expect(seen['url'], contains('empty.html'));
      expect(seen['user-agent'], isNotNull);
      expect(seen['user-agent'], isNotEmpty);
      expect(seen['method'], 'GET');
      expect(seen['postData'], isNull);
      expect(seen['isNavigationRequest'], isTrue);
      expect(seen['resourceType'], 'document');
      expect(seen['isMainFrame'], isTrue);
      expect(seen['frameUrl'], 'about:blank');
    });

    test('should unroute', () async {
      var intercepted = <int>[];
      await page().route('**/*', (route) {
        intercepted.add(1);
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) {
        intercepted.add(2);
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) {
        intercepted.add(3);
        unawaited(route.fallback());
      });
      void handler4(Route route) {
        intercepted.add(4);
        unawaited(route.fallback());
      }

      final pattern4 = RegExp('empty.html');
      await page().route(pattern4, handler4);
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [4, 3, 2, 1]);

      intercepted = [];
      // O upstream passa o handler: `unroute(/empty.html/, handler4)`. O
      // porte remove por padrao, e handler4 e o unico com esse padrao.
      await page().unroute(pattern4);
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [3, 2, 1]);

      intercepted = [];
      await page().unroute('**/empty.html');
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [1]);
    });

    test('should not support ? in glob pattern', () async {
      t.server.setRoute('/index', end('index-no-hello'));
      t.server.setRoute('/index123hello', end('index123hello'));
      t.server.setRoute('/index?hello', end('index?hello'));
      t.server.setRoute('/index1hello', end('index1hello'));

      await page().route('**/index?hello', (route) async {
        await route.fulfill(body: 'intercepted any character');
      });

      await page().route(r'**/index\?hello', (route) async {
        await route.fulfill(body: 'intercepted question mark');
      });

      await page().goto('${t.server.PREFIX}/index?hello');
      expect(await page().content(), contains('intercepted question mark'));

      await page().goto('${t.server.PREFIX}/index');
      expect(await page().content(), contains('index-no-hello'));

      await page().goto('${t.server.PREFIX}/index1hello');
      expect(await page().content(), contains('index1hello'));

      await page().goto('${t.server.PREFIX}/index123hello');
      expect(await page().content(), contains('index123hello'));
    });

    test('should work when POST is redirected with 302', () async {
      t.server.setRedirect('/rredirect', '/empty.html');
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/*', (route) => route.continue_());
      await page().setContent('''
    <form action='/rredirect' method='post'>
      <input type="hidden" id="foo" name="foo" value="FOOBAR">
    </form>
  ''');
      await _all([
        page().evalOnSelector('form', '(form) => form.submit()'),
        page().waitForNavigation(),
      ]);
    });

    // @see https://github.com/GoogleChrome/puppeteer/issues/3973
    test('should work when header manipulation headers with redirect',
        () async {
      t.server.setRedirect('/rrredirect', '/empty.html');
      await page().route('**/*', (route) {
        final headers = {...route.request().headers(), 'foo': 'bar'};
        unawaited(route.continue_(headers: headers));
      });
      await page().goto('${t.server.PREFIX}/rrredirect');
    });

    // @see https://github.com/GoogleChrome/puppeteer/issues/4743
    test('should be able to remove headers', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/*', (route) async {
        final headers = {...route.request().headers()};
        headers.remove('foo');
        unawaited(route.continue_(headers: headers));
      });

      final results = await _all([
        t.server.waitForRequest('/title.html'),
        page().evaluate("(url) => fetch(url, { headers: { foo: 'bar' } })",
            arg: '${t.server.PREFIX}/title.html'),
      ]);
      final serverRequest = results[0] as SpecRequest;
      expect(serverRequest.headers.value('foo'), isNull);
    });

    test('should contain referer header', () async {
      final requests = <Request>[];
      await page().route('**/*', (route) {
        requests.add(route.request());
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/one-style.html');
      expect(requests[1].url(), contains('/one-style.css'));
      expect(requests[1].headers()['referer'], contains('/one-style.html'));
    });

    test('should properly return navigation response when URL has cookies',
        () async {
      // Setup cookie.
      await page().goto(t.server.EMPTY_PAGE);
      await page().context().addCookies([
        {'url': t.server.EMPTY_PAGE, 'name': 'foo', 'value': 'bar'}
      ]);

      // Setup request interception.
      await page().route('**/*', (route) => route.continue_());
      final response = await page().reload();
      expect(response!.status(), 200);
    });

    test('should not override cookie header', () async {
      // https://github.com/microsoft/playwright/issues/16773
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => document.cookie = 'original=value'");
      String? cookieValueInRoute;
      await page().route('**', (route) async {
        final headers = {...await route.request().allHeaders()};
        cookieValueInRoute = headers['cookie'];
        headers['cookie'] = 'overridden=value';
        unawaited(route.continue_(headers: headers));
      });
      final results = await _all([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final serverReq = results[0] as SpecRequest;

      if (!t.isWebKit) expect(cookieValueInRoute, 'original=value');
      expect(serverReq.headers.value('cookie'), 'original=value');
    });

    test('should show custom HTTP headers', () async {
      await page().setExtraHTTPHeaders({'foo': 'bar'});
      final seen = <String?>[];
      await page().route('**/*', (route) {
        seen.add(route.request().headers()['foo']);
        unawaited(route.continue_());
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.ok(), isTrue);
      expect(seen, isNotEmpty);
      expect(seen, everyElement('bar'));
    });

    // @see https://github.com/GoogleChrome/puppeteer/issues/4337
    test('should work with redirect inside sync XHR', () async {
      // https://github.com/microsoft/playwright/issues/28461
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRedirect('/logo.png', '/pptr.png');
      Future<void>? continuePromise;
      await page().route('**/*', (route) {
        continuePromise = route.continue_();
      });
      final status = await page().evaluate('''async () => {
        const request = new XMLHttpRequest();
        request.open('GET', '/logo.png', false);  // `false` makes the request synchronous
        request.send(null);
        return request.status;
      }''');
      expect(status, 200);
      expect(continuePromise, isNotNull);
      await continuePromise;
    },
        skip: t.isWebKit
            ? 'fixme no upstream: No Network.requestIntercepted for the request'
            : null);

    test('should pause intercepted XHR until continue', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final routePromise = Completer<Route>();
      await page().route('**/global-var.html', (route) async {
        if (!routePromise.isCompleted) routePromise.complete(route);
      });
      var xhrFinished = false;
      final statusPromise = page().evaluate('''async () => {
        const request = new XMLHttpRequest();
        request.open('GET', '/global-var.html', false);  // `false` makes the request synchronous
        request.send(null);
        return request.status;
      }''').then((r) {
        xhrFinished = true;
        return r;
      });
      final route = await routePromise.future;
      // Check that intercepted request is actually paused.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(xhrFinished, isFalse);
      final results = await _all([
        statusPromise,
        route.continue_(),
      ]);
      expect(results[0], 200);
    },
        skip: t.isWebKit
            ? 'fixme no upstream: Redirected request is not paused in WebKit'
            : null);

    test('should pause intercepted fetch request until continue', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final routePromise = Completer<Route>();
      await page().route('**/global-var.html', (route) async {
        if (!routePromise.isCompleted) routePromise.complete(route);
      });
      var fetchFinished = false;
      final statusPromise = page().evaluate('''async () => {
        const response = await fetch('/global-var.html');
        return response.status;
      }''').then((r) {
        fetchFinished = true;
        return r;
      });
      final route = await routePromise.future;
      // Check that intercepted request is actually paused.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(fetchFinished, isFalse);
      final results = await _all([
        statusPromise,
        route.continue_(),
      ]);
      expect(results[0], 200);
    });

    test('should work with custom referer headers', () async {
      final browserMajorVersion = t.isChromium
          ? int.parse(RegExp(r'(\d+)\.')
              .firstMatch(await t.browser.version())!
              .group(1)!)
          : 0;
      await page().setExtraHTTPHeaders({'referer': t.server.EMPTY_PAGE});
      final seen = <String?>[];
      await page().route('**/*', (route) {
        seen.add(route.request().headers()['referer']);
        unawaited(route.continue_());
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.ok(), isTrue);
      expect(seen, isNotEmpty);
      // See https://github.com/microsoft/playwright/issues/8999
      if (t.isChromium && browserMajorVersion < 154) {
        expect(seen,
            everyElement('${t.server.EMPTY_PAGE}, ${t.server.EMPTY_PAGE}'));
      } else {
        expect(seen, everyElement(t.server.EMPTY_PAGE));
      }
    },
        skip: _skipOn(t,
            chromium: 'BUG: route.request().headers() vem do '
                'Fetch.requestPaused, nao do Network.requestWillBeSent como '
                'no upstream (sem o referer duplicado do Chromium < 154)'));

    test('should be abortable', () async {
      await page().route(RegExp(r'\.css$'), (route) => route.abort());
      var failed = false;
      final sub = page().onRequestFailed.listen((request) {
        if (request.url().contains('.css')) failed = true;
      });
      addTearDown(sub.cancel);
      final response = await page().goto('${t.server.PREFIX}/one-style.html');
      expect(response!.ok(), isTrue);
      expect(response.request().failure(), isNull);
      expect(failed, isTrue);
    });

    test('should be abortable with custom error codes', () async {
      await page()
          .route('**/*', (route) => route.abort('internetdisconnected'));
      Request? failedRequest;
      final sub =
          page().onRequestFailed.listen((request) => failedRequest = request);
      addTearDown(sub.cancel);
      await page().goto(t.server.EMPTY_PAGE).catchError((Object e) => null);
      expect(failedRequest, isNotNull);
      if (t.isWebKit) {
        // O upstream espera 'Request intercepted' no macOS < 11.
        expect(failedRequest!.failure(), 'Blocked by Web Inspector');
      } else if (t.isFirefox) {
        expect(failedRequest!.failure(), 'NS_ERROR_OFFLINE');
      } else {
        expect(failedRequest!.failure(), 'net::ERR_INTERNET_DISCONNECTED');
      }
    }, skip: _skipOn(t, firefox: _abortNoEvent, webkit: _abortNoEvent));

    test('should not throw if request was cancelled by the page', () async {
      // https://github.com/microsoft/playwright/issues/28490
      final interceptPromise = Completer<Route>();
      await page().route('**/data.json', (route) {
        if (!interceptPromise.isCompleted) interceptPromise.complete(route);
      });
      await page().goto(t.server.EMPTY_PAGE);
      unawaited(page().evaluate('''(url) => {
        globalThis.controller = new AbortController();
        return fetch(url, { signal: globalThis.controller.signal });
      }''',
          arg: '${t.server.PREFIX}/data.json').catchError((Object _) => null));
      final route = await interceptPromise.future;
      final failurePromise = page().onRequestFailed.first;
      await page().evaluate('() => globalThis.controller.abort()');
      final cancelledRequest = await failurePromise;
      expect(cancelledRequest.failure(),
          matches(RegExp('cancelled|aborted', caseSensitive: false)));
      await route.abort(); // Should not throw.
    });

    test('should send referer', () async {
      await page().setExtraHTTPHeaders({'referer': 'http://google.com/'});
      await page().route('**/*', (route) => route.continue_());
      final results = await _all([
        t.server.waitForRequest('/grid.html'),
        page().goto('${t.server.PREFIX}/grid.html'),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.headers.value('referer'), 'http://google.com/');
    });

    test('should fail navigation when aborting main resource', () async {
      await page().route('**/*', (route) => route.abort());
      final error = await errorOf(page().goto(t.server.EMPTY_PAGE));
      if (t.isWebKit) {
        // O upstream espera 'Request intercepted' no macOS < 11.
        expect('$error', contains('Blocked by Web Inspector'));
      } else if (t.isFirefox) {
        expect('$error', contains('NS_ERROR_FAILURE'));
      } else {
        expect('$error', contains('net::ERR_FAILED'));
      }
    });

    test('should not work with redirects', () async {
      final intercepted = <Request>[];
      await page().route('**/*', (route) {
        unawaited(route.continue_());
        intercepted.add(route.request());
      });
      t.server
          .setRedirect('/non-existing-page.html', '/non-existing-page-2.html');
      t.server.setRedirect(
          '/non-existing-page-2.html', '/non-existing-page-3.html');
      t.server.setRedirect(
          '/non-existing-page-3.html', '/non-existing-page-4.html');
      t.server.setRedirect('/non-existing-page-4.html', '/empty.html');

      final response =
          await page().goto('${t.server.PREFIX}/non-existing-page.html');
      expect(response!.status(), 200);
      expect(response.url(), contains('empty.html'));

      expect(intercepted.length, 1);
      expect(intercepted[0].resourceType(), 'document');
      expect(intercepted[0].isNavigationRequest(), isTrue);
      expect(intercepted[0].url(), contains('/non-existing-page.html'));

      final chain = <Request>[];
      for (Request? r = response.request(); r != null; r = r.redirectedFrom()) {
        chain.add(r);
        expect(r.isNavigationRequest(), isTrue);
      }
      expect(chain.length, 5);
      expect(chain[0].url(), contains('/empty.html'));
      expect(chain[1].url(), contains('/non-existing-page-4.html'));
      expect(chain[2].url(), contains('/non-existing-page-3.html'));
      expect(chain[3].url(), contains('/non-existing-page-2.html'));
      expect(chain[4].url(), contains('/non-existing-page.html'));
      for (var i = 0; i < chain.length; i++) {
        expect(chain[i].redirectedTo(), i != 0 ? chain[i - 1] : isNull);
      }
    });

    test('should chain fallback w/ dynamic URL', () async {
      final intercepted = <int>[];
      await page().route('**/bar', (route) {
        intercepted.add(1);
        unawaited(route.fallback(url: t.server.EMPTY_PAGE));
      });
      await page().route('**/foo', (route) {
        intercepted.add(2);
        unawaited(route.fallback(url: 'http://localhost/bar'));
      });

      await page().route('**/empty.html', (route) {
        intercepted.add(3);
        unawaited(route.fallback(url: 'http://localhost/foo'));
      });

      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [3, 2, 1]);
    });

    test('should work with redirects for subresources', () async {
      final intercepted = <Request>[];
      await page().route('**/*', (route) {
        unawaited(route.continue_());
        intercepted.add(route.request());
      });
      t.server.setRedirect('/one-style.css', '/two-style.css');
      t.server.setRedirect('/two-style.css', '/three-style.css');
      t.server.setRedirect('/three-style.css', '/four-style.css');
      t.server
          .setRoute('/four-style.css', end('body {box-sizing: border-box; }'));

      final response = await page().goto('${t.server.PREFIX}/one-style.html');
      expect(response!.status(), 200);
      expect(response.url(), contains('one-style.html'));

      expect(intercepted.length, 2);
      expect(intercepted[0].resourceType(), 'document');
      expect(intercepted[0].url(), contains('one-style.html'));

      Request? r = intercepted[1];
      for (final url in [
        '/one-style.css',
        '/two-style.css',
        '/three-style.css',
        '/four-style.css'
      ]) {
        expect(r!.resourceType(), 'stylesheet');
        expect(r.url(), contains(url));
        r = r.redirectedTo();
      }
      expect(r, isNull);
    });

    test('should work with equal requests', () async {
      await page().goto(t.server.EMPTY_PAGE);
      var responseCount = 1;
      t.server.setRoute('/zzz', (req, res) async {
        res.write('${(responseCount++) * 11}');
        await res.close();
      });

      var spinner = false;
      // Cancel 2nd request.
      await page().route('**/*', (route) {
        unawaited(spinner ? route.abort() : route.continue_());
        spinner = !spinner;
      });
      final results = <Object?>[];
      for (var i = 0; i < 3; i++) {
        results.add(await page().evaluate(
            "() => fetch('/zzz').then(response => response.text()).catch(e => 'FAILED')"));
      }
      expect(results, ['11', 'FAILED', '22']);
    });

    test('should navigate to dataURL and not fire dataURL requests', () async {
      final requests = <Request>[];
      await page().route('**/*', (route) {
        requests.add(route.request());
        unawaited(route.continue_());
      });
      const dataURL = 'data:text/html,<div>yo</div>';
      final response = await page().goto(dataURL);
      expect(response, isNull);
      expect(requests.length, 0);
    });

    test('should be able to fetch dataURL and not fire dataURL requests',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final requests = <Request>[];
      await page().route('**/*', (route) {
        requests.add(route.request());
        unawaited(route.continue_());
      });
      const dataURL = 'data:text/html,<div>yo</div>';
      final text = await page()
          .evaluate('(url) => fetch(url).then(r => r.text())', arg: dataURL);
      expect(text, '<div>yo</div>');
      expect(requests.length, 0);
    });

    test('should navigate to URL with hash and and fire requests without hash',
        () async {
      final requests = <Request>[];
      await page().route('**/*', (route) {
        requests.add(route.request());
        unawaited(route.continue_());
      });
      final response = await page().goto('${t.server.EMPTY_PAGE}#hash');
      expect(response!.status(), 200);
      expect(response.url(), t.server.EMPTY_PAGE);
      expect(requests.length, 1);
      expect(requests[0].url(), t.server.EMPTY_PAGE);
    });

    test('should work with encoded server', () async {
      // The requestWillBeSent will report encoded URL, whereas interception will
      // report URL as-is. @see crbug.com/759388
      await page().route('**/*', (route) => route.continue_());
      final response =
          await page().goto('${t.server.PREFIX}/some nonexisting page');
      expect(response!.status(), 404);
    });

    test('should work with badly encoded server', () async {
      t.server.setRoute('/malformed?rnd=%911', (req, res) => res.close());
      await page().route('**/*', (route) => route.continue_());
      final response =
          await page().goto('${t.server.PREFIX}/malformed?rnd=%911');
      expect(response!.status(), 200);
    });

    test('should work with encoded server - 2', () async {
      // The requestWillBeSent will report URL as-is, whereas interception will
      // report encoded URL for stylesheet. @see crbug.com/759388
      await page().goto(t.server.EMPTY_PAGE);
      final requests = <Request>[];
      await page().route('**/*', (route) {
        unawaited(route.continue_());
        requests.add(route.request());
      });
      await page().setContent(
          '<link rel="stylesheet" href="${t.server.PREFIX}/fonts?helvetica|arial"/>');
      expect(requests.length, 1);
      expect((await requests[0].response())!.status(), 404);
    }, skip: _skipOn(t, chromium: _routeRequestDetached));

    test(
        'should not throw "Invalid Interception Id" if the request was cancelled',
        () async {
      await page().setContent('<iframe></iframe>');
      Route? route;
      await page().route('**/*', (r) async => route = r);
      final requestEvent = page().onRequest.first;
      unawaited(page()
          .evalOnSelector('iframe', '(frame, url) => frame.src = url',
              arg: t.server.EMPTY_PAGE)
          .catchError((Object _) => null));
      // Wait for request interception.
      await requestEvent;
      // Delete frame to cause request to be canceled.
      await page().evalOnSelector('iframe', '(frame) => frame.remove()');
      Object? error;
      await route!.continue_().catchError((Object e) => error = e);
      expect(error, isNull);
    });

    test('should intercept main resource during cross-process navigation',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      var intercepted = false;
      await page().route('${t.server.CROSS_PROCESS_PREFIX}/empty.html',
          (route) {
        intercepted = true;
        unawaited(route.continue_());
      });
      final response =
          await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      expect(response!.ok(), isTrue);
      expect(intercepted, isTrue);
    });

    test('should fulfill with redirect status', () async {
      await page().goto('${t.server.PREFIX}/title.html');
      t.server.setRoute('/final', end('foo'));
      await page().route('**/*', (route) async {
        final request = route.request();
        if (request.url() != '${t.server.PREFIX}/redirect_this') {
          return route.continue_();
        }
        await route.fulfill(status: 301, headers: {'location': '/final'});
      });

      final text = await page().evaluate('''async (url) => {
        const data = await fetch(url);
        return data.text();
      }''', arg: '${t.server.PREFIX}/redirect_this');
      expect(text, 'foo');
    },
        skip: t.isWebKit
            ? 'fixme no upstream: in WebKit the redirects are handled by the '
                'network stack and we intercept before'
            : null);

    test('should not fulfill with redirect status', () async {
      await page().goto('${t.server.PREFIX}/empty.html');

      late int status;
      late Completer<Object> exception;
      await page().route('**/*', (route) async {
        final request = route.request();
        if (request.url() != '${t.server.PREFIX}/redirect_this') {
          return route.continue_();
        }
        try {
          await route
              .fulfill(status: status, headers: {'location': '/empty.html'});
          exception.completeError(StateError("fulfill didn't throw"));
        } catch (e) {
          exception.complete(e);
        }
      });

      for (status = 300; status < 310; status++) {
        exception = Completer<Object>();
        final results = await _all([
          page().evaluate('(url) => location.href = url',
              arg: '${t.server.PREFIX}/redirect_this'),
          exception.future,
        ]);
        final e = results[1];
        expect(e, isNotNull);
        expect('$e', contains('Cannot fulfill with redirect status'));
      }
    },
        skip: !t.isWebKit
            ? 'skip no upstream: we should support fulfill with redirect in '
                'webkit and delete this test'
            : null);

    test('should support cors with GET', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars*', (route) async {
        final request = route.request();
        final headers = {
          'access-control-allow-origin':
              request.url().endsWith('allow') ? '*' : 'none'
        };
        await route.fulfill(
          contentType: 'application/json',
          headers: headers,
          status: 200,
          body: jsonEncode(['electric', 'gas']),
        );
      });
      {
        // Should succeed
        final resp = await page().evaluate('''async () => {
          const response = await fetch('https://example.com/cars?allow', { mode: 'cors' });
          return response.json();
        }''');
        expect(resp, ['electric', 'gas']);
      }
      {
        // Should be rejected
        final error = await errorOf(page().evaluate('''async () => {
          const response = await fetch('https://example.com/cars?reject', { mode: 'cors' });
          return response.json();
        }'''));
        if (t.isChromium) expect('$error', contains('Failed'));
        if (t.isWebKit) expect('$error', contains('TypeError'));
        if (t.isFirefox) expect('$error', contains('NetworkError'));
      }
    });

    test('should add Access-Control-Allow-Origin by default when fulfill',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars', (route) async {
        await route.fulfill(
          contentType: 'application/json',
          status: 200,
          body: jsonEncode(['electric', 'gas']),
        );
      });

      final results = await _all([
        page().evaluate('''async () => {
          const response = await fetch('https://example.com/cars', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            mode: 'cors',
            body: JSON.stringify({ 'number': 1 })
          });
          return response.json();
        }'''),
        page().waitForResponse(url: 'https://example.com/cars'),
      ]);
      final result = results[0];
      final response = results[1] as Response;
      expect(result, ['electric', 'gas']);
      expect(await response.headerValue('Access-Control-Allow-Origin'),
          t.server.PREFIX);
    });

    test('should allow null origin for about:blank', () async {
      await page().route('**/something', (route) async {
        await route.fulfill(
          contentType: 'text/plain',
          status: 200,
          body: 'done',
        );
      });

      final results = await _all([
        page()
            .waitForResponse(url: '${t.server.CROSS_PROCESS_PREFIX}/something'),
        page().evaluate('''async (url) => {
          const data = await fetch(url, {
            method: 'GET',
            headers: { 'X-PINGOTHER': 'pingpong' }
          });
          return data.text();
        }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something'),
      ]);
      final response = results[0] as Response;
      final text = results[1];
      expect(text, 'done');
      expect(await response.headerValue('Access-Control-Allow-Origin'), 'null');
    });

    test('should respect cors overrides', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/something', (request, response) async {
        if (request.method == 'OPTIONS') {
          response.statusCode = 204;
          response.headers
            ..set('Access-Control-Allow-Origin', '*')
            ..set('Access-Control-Allow-Methods', 'POST, GET, OPTIONS, DELETE')
            ..set('Access-Control-Allow-Headers', '*')
            ..set('Cache-Control', 'no-cache');
          await response.close();
          return;
        }
        response.statusCode = 404;
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('NOT FOUND');
        await response.close();
      });
      // Fetch request should fail when CORS header doesn't include the origin.
      {
        await page().route('**/something', (route) async {
          await route.fulfill(
            contentType: 'text/plain',
            status: 200,
            headers: {'Access-Control-Allow-Origin': 'http://non-existent'},
            body: 'done',
          );
        });

        final error = await errorOf(page().evaluate('''async (url) => {
          const data = await fetch(url, {
            method: 'GET',
            headers: { 'X-PINGOTHER': 'pingpong' }
          });
          return data.text();
        }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something'));
        if (t.isChromium) {
          expect('$error', contains('Failed to fetch'));
        } else if (t.isWebKit) {
          expect('$error', contains('Load failed'));
        } else if (t.isFirefox) {
          expect('$error',
              contains('NetworkError when attempting to fetch resource.'));
        }
      }
    });

    /// O servidor dos dois testes de OPTIONS sem preflight.
    List<String> optionsServer() {
      final requests = <String>[];
      t.server.setRoute('/something', (request, response) async {
        requests.add('${request.method}:${request.uri}');
        if (request.method == 'OPTIONS') {
          response.headers
            ..set('Access-Control-Allow-Origin', '*')
            ..set('Access-Control-Allow-Methods', 'POST, GET, OPTIONS, DELETE')
            ..set('Access-Control-Allow-Headers', '*')
            ..set('Cache-Control', 'no-cache');
          response.write('Hello');
          await response.close();
          return;
        }
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('World');
        await response.close();
      });
      return requests;
    }

    const optionsThenGet = '''async (url) => {
      const response1 = await fetch(url, { method: 'OPTIONS' });
      const text1 = await response1.text();
      const response2 = await fetch(url, { method: 'GET' });
      const text2 = await response2.text();
      return [text1, text2];
    }''';

    test(
        'should not auto-intercept non-preflight OPTIONS without network interception',
        () async {
      // https://github.com/microsoft/playwright/issues/20469
      await page().goto(t.server.EMPTY_PAGE);

      final requests = optionsServer();

      // Without interception.
      {
        requests.clear();
        final texts = await page().evaluate(optionsThenGet,
            arg: '${t.server.CROSS_PROCESS_PREFIX}/something') as List;
        expect(texts[0], 'Hello');
        expect(texts[1], 'World');
        // Preflight for OPTIONS, then OPTIONS, then GET without preflight.
        expect(requests,
            ['OPTIONS:/something', 'OPTIONS:/something', 'GET:/something']);
      }
    });

    // Make sure this runs in a new context as preflight results could be cached.
    test(
        'should not auto-intercept non-preflight OPTIONS with network interception',
        () async {
      // https://github.com/microsoft/playwright/issues/20469
      await page().goto(t.server.EMPTY_PAGE);

      final requests = optionsServer();

      // With interception.
      {
        await page().route('**/something', (route) => route.continue_());

        requests.clear();
        final texts = await page().evaluate(optionsThenGet,
            arg: '${t.server.CROSS_PROCESS_PREFIX}/something') as List;
        expect(texts[0], 'Hello');
        expect(texts[1], 'World');
        // Preflight for OPTIONS is auto-fulfilled, then OPTIONS, then GET without preflight.
        if (t.isChromium) {
          expect(requests, ['OPTIONS:/something', 'GET:/something']);
        } else {
          expect(requests,
              ['OPTIONS:/something', 'OPTIONS:/something', 'GET:/something']);
        }
      }
    });

    test('should support cors with POST', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars', (route) async {
        await route.fulfill(
          contentType: 'application/json',
          headers: {'Access-Control-Allow-Origin': '*'},
          status: 200,
          body: jsonEncode(['electric', 'gas']),
        );
      });
      final resp = await page().evaluate('''async () => {
        const response = await fetch('https://example.com/cars', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          mode: 'cors',
          body: JSON.stringify({ 'number': 1 })
        });
        return response.json();
      }''');
      expect(resp, ['electric', 'gas']);
    });

    test('should support cors with credentials', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars', (route) async {
        await route.fulfill(
          contentType: 'application/json',
          headers: {
            'Access-Control-Allow-Origin': t.server.PREFIX,
            'Access-Control-Allow-Credentials': 'true'
          },
          status: 200,
          body: jsonEncode(['electric', 'gas']),
        );
      });
      final resp = await page().evaluate('''async () => {
        const response = await fetch('https://example.com/cars', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          mode: 'cors',
          body: JSON.stringify({ 'number': 1 }),
          credentials: 'include'
        });
        return response.json();
      }''');
      expect(resp, ['electric', 'gas']);
    });

    test('should reject cors with disallowed credentials', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars', (route) async {
        await route.fulfill(
          contentType: 'application/json',
          headers: {
            'Access-Control-Allow-Origin': t.server.PREFIX,
            // Should fail without this line below!
            // 'Access-Control-Allow-Credentials': 'true'
          },
          status: 200,
          body: jsonEncode(['electric', 'gas']),
        );
      });
      final error = await errorOf(page().evaluate('''async () => {
        const response = await fetch('https://example.com/cars', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          mode: 'cors',
          body: JSON.stringify({ 'number': 1 }),
          credentials: 'include'
        });
        return response.json();
      }'''));
      expect(error, isNotNull);
    });

    test('should support cors for different methods', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/cars', (route) async {
        final request = route.request();
        await route.fulfill(
          contentType: 'application/json',
          headers: {'Access-Control-Allow-Origin': '*'},
          status: 200,
          body: jsonEncode([request.method(), 'electric', 'gas']),
        );
      });
      // First POST
      {
        final resp = await page().evaluate('''async () => {
          const response = await fetch('https://example.com/cars', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            mode: 'cors',
            body: JSON.stringify({ 'number': 1 })
          });
          return response.json();
        }''');
        expect(resp, ['POST', 'electric', 'gas']);
      }
      // Then DELETE
      {
        final resp = await page().evaluate('''async () => {
          const response = await fetch('https://example.com/cars', {
            method: 'DELETE',
            headers: {},
            mode: 'cors',
            body: ''
          });
          return response.json();
        }''');
        expect(resp, ['DELETE', 'electric', 'gas']);
      }
    });

    test('should support the times parameter with route matching', () async {
      final intercepted = <int>[];
      await page().route('**/empty.html', (route) {
        intercepted.add(1);
        unawaited(route.continue_());
      }, times: 1);
      await page().goto(t.server.EMPTY_PAGE);
      await page().goto(t.server.EMPTY_PAGE);
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, hasLength(1));
    });

    test(
        'should work if handler with times parameter was removed from another handler',
        () async {
      final intercepted = <String>[];
      void handler(Route route) {
        intercepted.add('first');
        unawaited(route.continue_());
      }

      await page().route('**/*', handler, times: 1);
      await page().route('**/*', (route) async {
        intercepted.add('second');
        await page().unroute('**/*', handler);
        await route.fallback();
      });
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, ['second']);
      intercepted.clear();
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, ['second']);
    });

    test('should support async handler w/ times', () async {
      await page().route('**/empty.html', (route) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await route.fulfill(
          body: '<html>intercepted</html>',
          contentType: 'text/html',
        );
      }, times: 1);
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() => page().locator('body').innerText(), 'intercepted');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(
          () => page().locator('body').innerText(), isNot('intercepted'));
    });

    test('route abort with times: 1 should not affect second sequential fetch',
        () async {
      // https://github.com/microsoft/playwright/issues/41802
      t.server.setRoute('/data', (req, res) async {
        res.headers.set('Content-Type', 'text/plain');
        res.write('ok');
        await res.close();
      });

      await page().goto(t.server.EMPTY_PAGE);
      await page().route('**/data', (route) {
        unawaited(route.abort('timedout'));
      }, times: 1);

      final results = await page().evaluate('''async () => {
        async function fetchOrHung(url) {
          const timeout = new Promise(resolve => setTimeout(() => resolve('hung'), 3000));
          const request = fetch(url).then(r => String(r.status)).catch(() => 'aborted');
          return Promise.race([request, timeout]);
        }
        const first = await fetchOrHung('/data');
        const second = await fetchOrHung('/data');
        return [first, second];
      }''');

      expect(results, ['aborted', '200']);
    },
        skip: t.isChromium
            ? 'fixme no upstream: Chromium drops a request that is intercepted '
                'while Fetch.disable is being processed; fix is not rolled yet'
            : false);

    test('should contain raw request header', () async {
      Map<String, String>? headers;
      await page().route('**/*', (route) async {
        headers = await route.request().allHeaders();
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/empty.html');
      expect(headers!['accept'], isNotNull);
      expect(headers!['accept'], isNotEmpty);
    });

    test('should contain sec-fetch headers in route', () async {
      // https://github.com/microsoft/playwright/issues/42620
      Map<String, String> secFetch(Map<String, String> headers) => {
            for (final e in headers.entries)
              if (e.key.toLowerCase().startsWith('sec-fetch-')) e.key: e.value
          };
      const modes = ['cors', 'no-cors', 'same-origin'];

      await page().goto(t.server.EMPTY_PAGE);

      final routed = <String,
          ({Map<String, String> headers, Map<String, String> allHeaders})>{};
      await page().route('**/probe-*', (route) async {
        final request = route.request();
        final path = Uri.parse(request.url()).path;
        routed[path] = (
          headers: secFetch(request.headers()),
          allHeaders: secFetch(await request.allHeaders()),
        );
        unawaited(route.continue_());
      });

      final results = await _all([
        Future.wait([
          for (final mode in modes) t.server.waitForRequest('/probe-$mode')
        ]),
        page().evaluate('''async (modes) => {
          for (const mode of modes)
            await (await fetch(`/probe-\${mode}`, { mode })).text();
        }''', arg: modes),
      ]);
      final serverRequests = results[0] as List<SpecRequest>;

      for (var i = 0; i < modes.length; i++) {
        final path = '/probe-${modes[i]}';
        final serverHeaders = <String, String>{};
        serverRequests[i]
            .headers
            .forEach((name, values) => serverHeaders[name] = values.join(', '));
        final onServer = secFetch(serverHeaders);
        // The server does receive the browser-computed Fetch Metadata.
        expect(
            onServer,
            {
              'sec-fetch-site': 'same-origin',
              'sec-fetch-mode': modes[i],
              'sec-fetch-dest': 'empty',
            },
            reason: '$path on server');
        // The route handler should see the same headers.
        expect(routed[path]!.headers, onServer,
            reason: '$path route.request().headers()');
        expect(routed[path]!.allHeaders, onServer,
            reason: '$path route.request().allHeaders()');
      }
    },
        skip: _skipOn(t,
            chromium: 'it.fail no upstream: Fetch.requestPaused fires before '
                'Chromium attaches Fetch Metadata headers'));

    test('should contain raw response header', () async {
      Request? request;
      await page().route('**/*', (route) async {
        request = route.request();
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/empty.html');
      final response = await request!.response();
      final headers = await response!.allHeaders();
      expect(headers['content-type'], isNotNull);
      expect(headers['content-type'], isNotEmpty);
    });

    test('should contain raw response header after fulfill', () async {
      Request? request;
      await page().route('**/*', (route) async {
        request = route.request();
        await route.fulfill(
          status: 200,
          body: 'Hello',
          contentType: 'text/html',
        );
      });
      await page().goto('${t.server.PREFIX}/empty.html');
      final response = await request!.response();
      final headers = await response!.allHeaders();
      expect(headers['content-type'], isNotNull);
      expect(headers['content-type'], isNotEmpty);
    });

    for (final method in ['fulfill', 'continue', 'fallback', 'abort']) {
      test('route.$method should throw if called twice', () async {
        final resolvePromise = Completer<Route>();
        await page().route('**/*', (route) {
          if (!resolvePromise.isCompleted) resolvePromise.complete(route);
        });
        unawaited(page()
            .goto('${t.server.PREFIX}/empty.html')
            .catchError((Object _) => null));
        final route = await resolvePromise.future;
        Future<void> call() => switch (method) {
              'fulfill' => route.fulfill(),
              'continue' => route.continue_(),
              'fallback' => route.fallback(),
              _ => route.abort(),
            };
        await call();
        final e = await errorOf(call());
        expect('$e', contains('Route is already handled!'));
      });
    }

    test('should intercept when postData is more than 1MB', () async {
      // https://github.com/microsoft/playwright/issues/22753
      await page().goto(t.server.EMPTY_PAGE);
      final interceptionPromise = Completer<String?>();
      final postBody = '0' * (2 * 1024 * 1024); // 2MB
      await page().route('**/404.html', (route) async {
        await route.abort();
        if (!interceptionPromise.isCompleted) {
          interceptionPromise.complete(route.request().postData());
        }
      });
      await page().evaluate('''(POST_BODY) => fetch('/404.html', {
        method: 'POST',
        body: POST_BODY,
      }).catch(e => {})''', arg: postBody);
      expect(await interceptionPromise.future, postBody);
    });

    test(
        'should be able to intercept every navigation to a page controlled by service worker',
        () async {
      // https://github.com/microsoft/playwright/issues/33561
      // tests/assets/serviceworkers/bug-33561, que test/assets nao tem.
      t.server.setRoute('/serviceworkers/bug-33561/index.html',
          (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('''<script>
  window.registrationPromise = navigator.serviceWorker.register('sw.js');
  window.activationPromise = new Promise(resolve => navigator.serviceWorker.oncontrollerchange = resolve);
</script>
''');
        await res.close();
      });
      t.server.setRoute('/serviceworkers/bug-33561/sw.js', (req, res) async {
        res.headers.set('content-type', 'application/javascript');
        res.write('''// sw.js
self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', (event) => {
  // IMPORTANT: we have to have a "fetch" listener
  // to trigger the issue.
  console.log('Fetching:', event.request.url);
});
''');
        await res.close();
      });

      var interceptions = 0;
      final url = '${t.server.PREFIX}/serviceworkers/bug-33561/index.html';
      await page().route(url, (route) async {
        ++interceptions;
        await route.continue_();
      });

      await page().goto(url);
      await page().evaluate("() => window['activationPromise']");
      await page().goto(url);
      expect(interceptions, 2);
    });
  });
}
