// Porte de tests/page/page-wait-for-navigation.spec.ts.
//
// O porte nao prefixa as mensagens com o nome da
// API (`page.waitForNavigation: `). O `window.builtins.setTimeout` do
// upstream e o `setTimeout` da pagina: o porte nao instala `builtins`.
import 'dart:async';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `expectedSSLError` de tests/config/utils.ts.
RegExp _expectedSSLError(PageSpecs t) {
  if (t.isChromium) {
    return RegExp(r'net::(ERR_CERT_AUTHORITY_INVALID|ERR_CERT_INVALID)');
  }
  if (t.isWebKit) {
    if (t.isMac) return RegExp('The certificate for this server is invalid');
    if (t.isWindows) {
      return RegExp('SSL peer certificate or SSH remote key was not OK');
    }
    return RegExp('Unacceptable TLS certificate|Operation was cancelled');
  }
  return RegExp('SSL_ERROR_UNKNOWN');
}

void main() {
  pageSpecs('page-wait-for-navigation.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final [response as Response?, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().evaluate('url => window.location.href = url',
            arg: '${t.server.PREFIX}/grid.html'),
      ]);
      expect(response!.ok(), true);
      expect(response.url(), contains('grid.html'));
    });

    test('should respect timeout', () async {
      final promise = errorOf(page().waitForNavigation(
          url: '**/frame.html', timeout: const Duration(milliseconds: 5000)));
      await page().goto(t.server.EMPTY_PAGE);
      final error = await promise;
      expect('$error', contains('Timeout 5000ms exceeded.'));
      expect('$error',
          contains('waiting for navigation to "**/frame.html" until "load"'));
      expect('$error', contains('navigated to "${t.server.EMPTY_PAGE}"'));
    });

    test('should work with both domcontentloaded and load', () async {
      final held = Completer<HttpResponse>();
      t.server.setRoute('/one-style.css', (req, res) {
        if (!held.isCompleted) held.complete(res);
      });
      final navigationPromise =
          page().goto('${t.server.PREFIX}/one-style.html');
      final domContentLoadedPromise =
          page().waitForNavigation(waitUntil: WaitUntilState.domcontentloaded);

      var bothFired = false;
      final bothFiredPromise = Future.wait([
        page().waitForNavigation(waitUntil: WaitUntilState.load),
        domContentLoadedPromise,
      ]).then((_) => bothFired = true);

      await t.server.waitForRequest('/one-style.css');
      await domContentLoadedPromise;
      expect(bothFired, false);
      await (await held.future).close();
      await bothFiredPromise;
      await navigationPromise;
    });

    test('should work with commit', () async {
      t.server.setRoute('/script.js', (req, res) {});
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('<title>Hello</title><script src="script.js"></script>');
        await res.close();
      });
      unawaited(
          page().goto(t.server.EMPTY_PAGE).catchError((Object _) => null));
      await page().waitForNavigation(waitUntil: WaitUntilState.commit);
      expect(await page().title(), 'Hello');
    });

    test('should work with clicking on anchor links', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent("<a href='#foobar'>foobar</a>");
      final [response, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().click('a'),
      ]);
      expect(response, isNull);
      expect(page().url(), '${t.server.EMPTY_PAGE}#foobar');
    });

    test('should work with clicking on links which do not commit navigation',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page()
          .setContent("<a href='${t.httpsServer.EMPTY_PAGE}'>foobar</a>");
      final [error, _] = await Future.wait<Object?>([
        errorOf(page().waitForNavigation()),
        page().click('a'),
      ]);
      expect('$error', matches(_expectedSSLError(t)));
    });

    test('should work with history.pushState()', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
        <a onclick='javascript:pushState()'>SPA</a>
        <script>
          function pushState() { history.pushState({}, '', 'wow.html') }
        </script>
      ''');
      final [response, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().click('a'),
      ]);
      expect(response, isNull);
      expect(page().url(), '${t.server.PREFIX}/wow.html');
    });

    test('should work with history.replaceState()', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
        <a onclick='javascript:replaceState()'>SPA</a>
        <script>
          function replaceState() { history.replaceState({}, '', '/replaced.html') }
        </script>
      ''');
      final [response, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().click('a'),
      ]);
      expect(response, isNull);
      expect(page().url(), '${t.server.PREFIX}/replaced.html');
    });

    test('should work with DOM history.back()/history.forward()', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
        <a id=back onclick='javascript:goBack()'>back</a>
        <a id=forward onclick='javascript:goForward()'>forward</a>
        <script>
          function goBack() { history.back(); }
          function goForward() { history.forward(); }
          history.pushState({}, '', '/first.html');
          history.pushState({}, '', '/second.html');
        </script>
      ''');
      expect(page().url(), '${t.server.PREFIX}/second.html');
      final [backResponse, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().click('a#back'),
      ]);
      expect(backResponse, isNull);
      expect(page().url(), '${t.server.PREFIX}/first.html');
      final [forwardResponse, _] = await Future.wait<Object?>([
        page().waitForNavigation(),
        page().click('a#forward'),
      ]);
      expect(forwardResponse, isNull);
      expect(page().url(), '${t.server.PREFIX}/second.html');
    });

    test('should work when subframe issues window.stop()', () async {
      t.server.setRoute('/frames/style.css', (req, res) {});
      var done = false;
      final frameAttached = page().onFrameAttached.first;
      unawaited(page()
          .goto('${t.server.PREFIX}/frames/one-frame.html')
          .then((_) => done = true)
          .catchError((Object _) => false));
      final frame = await frameAttached;
      await page().onFrameNavigated.firstWhere((f) => f == frame);
      await frame.evaluate('() => window.stop()');
      expect(done, true);
    },
        skip: t.isWebKit
            ? 'fixme no upstream: WebKit issues load event in some cases, '
                'but not always'
            : null);

    test('should work with url match', () async {
      Response? response1;
      final response1Promise = page()
          .waitForNavigation(url: RegExp(r'one-style\.html'))
          .then((response) => response1 = response);
      Response? response2;
      final response2Promise = page()
          .waitForNavigation(url: RegExp(r'\/frame.html'))
          .then((response) => response2 = response);
      Response? response3;
      final response3Promise = page()
          .waitForNavigation(
              url: (Uri url) => url.queryParameters['foo'] == 'bar')
          .then((response) => response3 = response);
      expect(response1, isNull);
      expect(response2, isNull);
      expect(response3, isNull);
      await page().goto(t.server.EMPTY_PAGE);
      expect(response1, isNull);
      expect(response2, isNull);
      expect(response3, isNull);
      await page().goto('${t.server.PREFIX}/frame.html');
      expect(response1, isNull);
      await response2Promise;
      expect(response2, isNotNull);
      expect(response3, isNull);
      await page().goto('${t.server.PREFIX}/one-style.html');
      await response1Promise;
      expect(response1, isNotNull);
      expect(response2, isNotNull);
      expect(response3, isNull);
      await page().goto('${t.server.PREFIX}/frame.html?foo=bar');
      await response3Promise;
      expect(response1, isNotNull);
      expect(response2, isNotNull);
      expect(response3, isNotNull);
      await page().goto('${t.server.PREFIX}/empty.html');
      expect(response1!.url(), '${t.server.PREFIX}/one-style.html');
      expect(response2!.url(), '${t.server.PREFIX}/frame.html');
      expect(response3!.url(), '${t.server.PREFIX}/frame.html?foo=bar');
    });

    test('should work with url match for same document navigations', () async {
      await page().goto(t.server.EMPTY_PAGE);
      var resolved = false;
      final waitPromise = page()
          .waitForNavigation(url: RegExp(r'third\.html'))
          .then((_) => resolved = true);
      expect(resolved, false);
      await page()
          .evaluate("() => { history.pushState({}, '', '/first.html'); }");
      expect(resolved, false);
      await page()
          .evaluate("() => { history.pushState({}, '', '/second.html'); }");
      expect(resolved, false);
      await page()
          .evaluate("() => { history.pushState({}, '', '/third.html'); }");
      await waitPromise;
      expect(resolved, true);
    });

    test('should work for cross-process navigations', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final waitPromise =
          page().waitForNavigation(waitUntil: WaitUntilState.domcontentloaded);
      final url = '${t.server.CROSS_PROCESS_PREFIX}/empty.html';
      final gotoPromise = page().goto(url);
      final response = await waitPromise;
      expect(response!.url(), url);
      expect(page().url(), url);
      expect(await page().evaluate('document.location.href'), url);
      await gotoPromise;
    });

    test('should work on frame', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().frames()[1];
      final [response as Response?, _] = await Future.wait<Object?>([
        frame.waitForNavigation(),
        frame.evaluate('url => window.location.href = url',
            arg: '${t.server.PREFIX}/grid.html'),
      ]);
      expect(response!.ok(), true);
      expect(response.url(), contains('grid.html'));
      expect(response.frame(), frame);
      expect(page().url(), contains('/frames/one-frame.html'));
    });

    test('should fail when frame detaches', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().frames()[1];
      t.server.setRoute('/empty.html', (req, res) {});
      t.server.setRoute('/one-style.css', (req, res) {});
      final [error, _, _] = await Future.wait<Object?>([
        errorOf(frame.waitForNavigation()),
        page().evalOnSelector('iframe',
            "frame => { frame.contentWindow.location.href = '/one-style.html'; }"),
        // Make sure policy checks pass and navigation actually begins before
        // removing the frame to avoid other errors
        t.server.waitForRequest('/one-style.css').then((_) => page()
            .evalOnSelector(
                'iframe', 'frame => setTimeout(() => frame.remove(), 0)')),
      ]);
      expect('$error', contains('waiting for navigation until "load"'));
      expect('$error', contains('frame was detached'));
    });
  });
}
