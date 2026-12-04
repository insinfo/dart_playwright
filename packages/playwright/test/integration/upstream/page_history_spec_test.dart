// Porte de tests/page/page-history.spec.ts.
//
// O `page.once('request')` do upstream vira `onRequest.first`, e o
// `page.waitForEvent('console', predicado)` vira `onConsole.firstWhere`,
// assinado antes da acao. Os `expect(page).toHaveURL(...)` e
// `expect(locator).toHaveText(...)` viram `expectPoll`.
//
// A pasta /cached/ do upstream (bfcached.html e one-style.css, servidos com
// cache HTTP pelo `enableHTTPCache` de serverFixtures.ts) nao esta nos
// assets do porte; o teste de bfcache a serve por rotas proprias, com os
// mesmos cabecalhos de cache.
import 'dart:async';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O conteudo de tests/assets/cached/bfcached.html.
const _bfcachedHtml = '''<!DOCTYPE html>
<link rel='stylesheet' href='./one-style.css'>
<div>BFCached</div>
<script>
  window.didShow = new Promise(f => window.addEventListener('pageshow', event => {
    console.log(event);
    window._persisted = !!event.persisted;
    window._event = event;
    f({ persisted: !!event.persisted });
  }));
</script>
''';

/// O conteudo de tests/assets/cached/one-style.css.
const _cachedCss = '''body {
  background-color: pink;
}
''';

void main() {
  pageSpecs('page-history.spec.ts', (t) {
    Page page() => t.page;

    /// Um arquivo da pasta /cached/, como o `_serveFile` do upstream o serve
    /// com o cache HTTP ligado.
    void cachedRoute(String path, String body, String mimeType) {
      final startTime = DateTime.now().toUtc().toIso8601String();
      t.server.setRoute(path, (req, res) async {
        if (req.headers.value('if-modified-since') != null) {
          res.statusCode = 304;
          await res.close();
          return;
        }
        res.headers.set('cache-control', 'public, max-age=31536000, no-cache');
        res.headers.set('last-modified', startTime);
        res.headers.set('content-type', mimeType);
        res.write(body);
        await res.close();
      });
    }

    void htmlRoute(String path, String Function() body) {
      t.server.setRoute(path, (req, res) async {
        res.headers.set('content-type', 'text/html; charset=utf-8');
        res.write(body());
        await res.close();
      });
    }

    test('page.goBack should work @smoke', () async {
      expect(await page().goBack(), null);

      await page().goto(t.server.EMPTY_PAGE);
      await page().goto('${t.server.PREFIX}/grid.html');

      var response = (await page().goBack())!;
      expect(response.ok(), true);
      expect(response.url(), contains(t.server.EMPTY_PAGE));

      response = (await page().goForward())!;
      expect(response.ok(), true);
      expect(response.url(), contains('/grid.html'));

      expect(await page().goForward(), null);
    });

    test('page.goBack should work with HistoryAPI', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        history.pushState({}, '', '/first.html');
        history.pushState({}, '', '/second.html');
      }''');
      expect(page().url(), '${t.server.PREFIX}/second.html');

      await page().goBack();
      expect(page().url(), '${t.server.PREFIX}/first.html');
      await page().goBack();
      expect(page().url(), t.server.EMPTY_PAGE);
      await page().goForward();
      expect(page().url(), '${t.server.PREFIX}/first.html');
    });

    test('page.goBack should work for file urls', () async {
      final url1 = Uri.file(t.server.asset('consolelog.html')).toString();
      final url2 = '${t.server.PREFIX}/consolelog.html';
      Future<ConsoleMessage> consoleFor(String url) => page()
          .onConsole
          .firstWhere((message) => message.text() == 'here:$url');

      await Future.wait([consoleFor(url1), page().goto(url1)]);
      await page().setContent("<a href='$url2'>url2</a>");
      expect(page().url().toLowerCase(), url1.toLowerCase());

      await Future.wait([consoleFor(url2), page().click('a')]);
      expect(page().url(), url2);

      await Future.wait([consoleFor(url1), page().goBack()]);
      expect(page().url().toLowerCase(), url1.toLowerCase());
      // Should be able to evaluate in the new context, and
      // not reach for the old cross-process one.
      expect(await page().evaluate('() => window.scrollX'), 0);
      // Should be able to screenshot.
      await page().screenshot();

      await Future.wait([consoleFor(url2), page().goForward()]);
      expect(page().url(), url2);
      expect(await page().evaluate('() => window.scrollX'), 0);
      await page().screenshot();
    });

    test('goBack/goForward should work with bfcache-able pages', () async {
      cachedRoute('/cached/bfcached.html', _bfcachedHtml, 'text/html');
      cachedRoute('/cached/bfcached.html?foo', _bfcachedHtml, 'text/html');
      cachedRoute('/cached/one-style.css', _cachedCss, 'text/css');

      await page().goto('${t.server.PREFIX}/cached/bfcached.html');
      await page().setContent(
          '<a href="${t.server.PREFIX}/cached/bfcached.html?foo">click me</a>');
      await page().click('a');

      var response = (await page().goBack())!;
      expect(response.url(), '${t.server.PREFIX}/cached/bfcached.html');
      // BFCache should be disabled.
      expect(await page().evaluate('window.didShow'), {'persisted': false});

      response = (await page().goForward())!;
      expect(response.url(), '${t.server.PREFIX}/cached/bfcached.html?foo');
    });

    test('page.reload should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => window['_foo'] = 10");
      await page().reload();
      expect(await page().evaluate("() => window['_foo']"), null);
    });

    test('page.reload should work with data url', () async {
      await page().goto('data:text/html,hello');
      expect(await page().content(), contains('hello'));
      expect(await page().reload(), null);
      expect(await page().content(), contains('hello'));
    });

    test('page.reload during renderer-initiated navigation', () async {
      await page().goto('${t.server.PREFIX}/one-style.html');
      await page().setContent(
          "<form method='POST' action='/post'>Form is here<input type='submit'></form>");
      t.server.setRoute('/post', (req, res) => Completer<void>().future);

      final reloadFailedPromise = page().onRequest.first.then((_) async {
        await page().reload().then((_) {}, onError: (Object _) {});
      });
      final clickPromise =
          page().click('input[type=submit]').catchError((Object _) {});
      await reloadFailedPromise;
      await clickPromise;

      // Form submit should be canceled, and reload should eventually arrive
      // to the original one-style.html.
      await page().waitForSelector('text=hello');
    },
        skip: t.isFirefox
            ? 'BUG: depois do reload que cancela o POST pendente, o script '
                'injetado (__pwDart) nao existe no novo documento e o '
                'waitForSelector nunca acha o elemento'
            : null);

    test('page.reload should not resolve with same-document navigation',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      // 1. Make sure execution contexts are ready for fast evaluate.
      await page().evaluate('1');

      // 2. Stall the reload request.
      final response = Completer<HttpResponse>();
      t.server.setRoute('/empty.html', (req, res) {
        response.complete(res);
        return Completer<void>().future;
      });
      final requestPromise = t.server.waitForRequest('/empty.html');

      // 3. Trigger push state that could resolve the reload.
      unawaited(page()
          .evaluate('() => { window.history.pushState({}, ""); }')
          .then((_) {}, onError: (Object _) {}));

      // 4. Trigger the reload, it should not resolve.
      final reloadPromise = page().reload();

      // 5. Trigger push state again, for the good measure :)
      unawaited(page()
          .evaluate('() => { window.history.pushState({}, ""); }')
          .then((_) {}, onError: (Object _) {}));

      // 5. Serve the request, it should resolve the reload.
      await requestPromise;
      final res = await response.future;
      res.write('hello');
      await res.close();

      // 6. Check the reload response.
      final gotResponse = (await reloadPromise)!;
      expect(await gotResponse.text(), 'hello');
    });

    test('page.reload should work with same origin redirect', () async {
      // https://github.com/microsoft/playwright/issues/16147
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRedirect('/empty.html', '${t.server.PREFIX}/title.html');
      await page().reload();
      await expectPoll(
          () async => page().url(), '${t.server.PREFIX}/title.html');
    });

    test('page.reload should work with cross-origin redirect', () async {
      // https://github.com/microsoft/playwright/issues/16147
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRedirect(
          '/empty.html', '${t.server.CROSS_PROCESS_PREFIX}/title.html');
      await page().reload();
      await expectPoll(() async => page().url(),
          '${t.server.CROSS_PROCESS_PREFIX}/title.html');
    });

    test('page.reload should work on a page with a hash', () async {
      // https://github.com/microsoft/playwright/issues/21145
      await page().goto('${t.server.EMPTY_PAGE}#hash');
      await page().reload();
      await expectPoll(() async => page().url(), '${t.server.EMPTY_PAGE}#hash');
    });

    test('page.reload should work on a page with a hash at the end', () async {
      // https://github.com/microsoft/playwright/issues/21430
      await page().goto('${t.server.EMPTY_PAGE}#');
      await page().reload();
      await expectPoll(() async => page().url(), '${t.server.EMPTY_PAGE}#');
    });

    test('page.goBack during renderer-initiated navigation', () async {
      await page().goto('${t.server.PREFIX}/one-style.html');
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(
          "<form method='POST' action='/post'>Form is here<input type='submit'></form>");
      t.server.setRoute('/post', (req, res) => Completer<void>().future);

      final reloadFailedPromise = page().onRequest.first.then((_) async {
        await page().goBack().then((_) {}, onError: (Object _) {});
      });
      final clickPromise =
          page().click('input[type=submit]').catchError((Object _) {});
      await reloadFailedPromise;
      await clickPromise;

      // Form submit should be canceled, and goBack should eventually arrive
      // to the original one-style.html.
      await page().waitForSelector('text=hello');
    });

    test('page.goForward during renderer-initiated navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().goto('${t.server.PREFIX}/one-style.html');
      await page().goBack();

      await page().setContent(
          "<form method='POST' action='/post'>Form is here<input type='submit'></form>");
      t.server.setRoute('/post', (req, res) => Completer<void>().future);

      final reloadFailedPromise = page().onRequest.first.then((_) async {
        await page().goForward().then((_) {}, onError: (Object _) {});
      });
      final clickPromise =
          page().click('input[type=submit]').catchError((Object _) {});
      await reloadFailedPromise;
      await clickPromise;

      // Form submit should be canceled, and goForward should eventually
      // arrive to the original one-style.html.
      await page().waitForSelector('text=hello');
    });

    test('regression test for issue 20791', () async {
      // https://github.com/microsoft/playwright/issues/20791
      htmlRoute(
          '/iframe.html',
          () => '''
      <!doctype html>
      <script type="text/javascript">
        console.log(window.parent.foo);
      </script>
    ''');
      htmlRoute(
          '/main.html',
          () => '''
      <!doctype html>
      <iframe id=myframe src="about:blank"></iframe>
      <script type="text/javascript">
        setTimeout(() => window.foo = 'foo', 0);
        setTimeout(() => myframe.contentDocument.location.href = '${t.server.PREFIX}/iframe.html', 0);
      </script>
    ''');
      final messages = <String>[];
      final sub = page().onConsole.listen((msg) => messages.add(msg.text()));
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/main.html');
      await expectPoll(() async => messages, ['foo']);
      await page().reload();
      await expectPoll(() async => messages, ['foo', 'foo']);
    });

    test('should reload proper page', () async {
      var mainRequest = 0;
      var popupRequest = 0;
      htmlRoute(
          '/main.html', () => '<!doctype html><h1>main: ${++mainRequest}</h1>');
      htmlRoute('/popup.html',
          () => '<!doctype html><h1>popup: ${++popupRequest}</h1>');
      await page().goto('${t.server.PREFIX}/main.html');
      final [popup as Page, _] = await Future.wait<Object?>([
        page().waitForEvent<Page>('popup'),
        page().evaluate("() => window.open('/popup.html')"),
      ]);
      Future<String> h1(Page p) => p.locator('h1').textContent();
      await expectPoll(() => h1(page()), 'main: 1');
      await expectPoll(() => h1(popup), 'popup: 1');

      await page().reload();
      await expectPoll(() => h1(page()), 'main: 2');
      await expectPoll(() => h1(popup), 'popup: 1');

      await popup.reload();
      await expectPoll(() => h1(page()), 'main: 2');
      await expectPoll(() => h1(popup), 'popup: 2');
    });
  });
}
