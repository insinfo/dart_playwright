// Porte de tests/page/page-wait-for-url.spec.ts.
//
// O porte nao prefixa as mensagens com o nome da API (`page.waitForURL: `).
import 'dart:async';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-wait-for-url.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('url => window.location.href = url',
          arg: '${t.server.PREFIX}/grid.html');
      await page().waitForURL('**/grid.html');
    });

    test('should respect timeout', () async {
      final promise = errorOf(page().waitForURL('**/frame.html',
          timeout: const Duration(milliseconds: 2500)));
      await page().goto(t.server.EMPTY_PAGE);
      final error = await promise;
      expect('$error', contains('Timeout 2500ms exceeded.'));
    });

    test('should work with both domcontentloaded and load', () async {
      final held = Completer<HttpResponse>();
      t.server.setRoute('/one-style.css', (req, res) {
        if (!held.isCompleted) held.complete(res);
      });
      final navigationPromise =
          page().goto('${t.server.PREFIX}/one-style.html');
      final domContentLoadedPromise = page().waitForURL('**/one-style.html',
          waitUntil: WaitUntilState.domcontentloaded);
      var bothFired = false;
      final bothFiredPromise = Future.wait([
        page().waitForURL('**/one-style.html', waitUntil: WaitUntilState.load),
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
      await page()
          .waitForURL('**/empty.html', waitUntil: WaitUntilState.commit);
      expect(await page().title(), 'Hello');
    });

    test('should work with commit and about:blank', () async {
      await page().waitForURL('about:blank', waitUntil: WaitUntilState.commit);
    });

    test('should work with clicking on anchor links', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent("<a href='#foobar'>foobar</a>");
      await page().click('a');
      await page().waitForURL('**/*#foobar');
    });

    test('should work with history.pushState()', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
        <a onclick='javascript:pushState()'>SPA</a>
        <script>
          function pushState() { history.pushState({}, '', 'wow.html') }
        </script>
      ''');
      await page().click('a');
      await page().waitForURL('**/wow.html');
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
      await page().click('a');
      await page().waitForURL('**/replaced.html');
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

      await page().click('a#back');
      await page().waitForURL('**/first.html');
      expect(page().url(), '${t.server.PREFIX}/first.html');

      await page().click('a#forward');
      await page().waitForURL('**/second.html');
      expect(page().url(), '${t.server.PREFIX}/second.html');
    });

    test('should work with url match for same document navigations', () async {
      await page().goto(t.server.EMPTY_PAGE);
      var resolved = false;
      final waitPromise = page()
          .waitForURL(RegExp(r'third\.html'))
          .then((_) => resolved = true);
      expect(resolved, false);
      await page().evaluate('''() => {
        history.pushState({}, '', '/first.html');
      }''');
      expect(resolved, false);
      await page().evaluate('''() => {
        history.pushState({}, '', '/second.html');
      }''');
      expect(resolved, false);
      await page().evaluate('''() => {
        history.pushState({}, '', '/third.html');
      }''');
      await waitPromise;
      expect(resolved, true);
    });

    test('should work on frame', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().frames()[1];
      await frame.evaluate('url => window.location.href = url',
          arg: '${t.server.PREFIX}/grid.html');
      await frame.waitForURL('**/grid.html');
    });
  });
}
