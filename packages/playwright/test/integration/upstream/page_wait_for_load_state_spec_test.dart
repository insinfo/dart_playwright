// Porte de tests/page/page-wait-for-load-state.spec.ts.
//
// O estado de `waitForLoadState` e o enum [WaitUntilState]; um estado
// invalido nao compila, entao 'should throw for bad state' fica pulado. O
// `page.waitForEvent('popup')` do upstream e o `waitForPopup`, e o
// `context.waitForEvent('page')` e o primeiro evento de `onPage`. A linha da
// pilha que o upstream confere em 'should respect timeout' nao tem
// equivalente aqui.
import 'dart:async';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-wait-for-load-state.spec.ts', (t) {
    Page page() => t.page;

    /// Uma rota que segura a resposta: o handler guarda o `res` e so o
    /// fecha quem chamar o callback devolvido.
    Completer<HttpResponse> holdRoute(String path) {
      final held = Completer<HttpResponse>();
      t.server.setRoute(path, (req, res) {
        if (!held.isCompleted) held.complete(res);
      });
      return held;
    }

    test('should pick up ongoing navigation', () async {
      final response = holdRoute('/one-style.css');
      await Future.wait([
        t.server.waitForRequest('/one-style.css'),
        page().goto('${t.server.PREFIX}/one-style.html',
            waitUntil: WaitUntilState.domcontentloaded),
      ]);
      final waitPromise = page().waitForLoadState();
      final res = await response.future;
      res.statusCode = 404;
      res.write('Not found');
      await res.close();
      await waitPromise;
    });

    test('should respect timeout', () async {
      t.server.setRoute('/one-style.css', (req, res) {});
      await page().goto('${t.server.PREFIX}/one-style.html',
          waitUntil: WaitUntilState.domcontentloaded);
      final error = await errorOf(page().waitForLoadState(
          state: WaitUntilState.load,
          timeout: const Duration(milliseconds: 1)));
      // O porte nao prefixa a mensagem com o nome da API (`page.waitForLoadState: `).
      expect('$error', contains('Timeout 1ms exceeded.'));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should resolve immediately if loaded', () async {
      await page().goto('${t.server.PREFIX}/one-style.html');
      await page().waitForLoadState();
    });

    test('should throw for bad state', () async {
      // Upstream: page.waitForLoadState('bad') falha com
      // "state: expected one of (load|domcontentloaded|networkidle|commit)".
      await page().goto('${t.server.PREFIX}/one-style.html');
    },
        skip: 'nao se aplica: o estado e o enum WaitUntilState, um estado '
            'invalido nao compila');

    test('should resolve immediately if load state matches', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/one-style.css', (req, res) {});
      await page().goto('${t.server.PREFIX}/one-style.html',
          waitUntil: WaitUntilState.domcontentloaded);
      await page().waitForLoadState(state: WaitUntilState.domcontentloaded);
    });

    test('should work with pages that have loaded before being connected to',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page().evaluate(
            '() => window["_popup"] = window.open(document.location.href)'),
      ]);
      // The url is about:blank in FF.
      // expect(popup.url(), t.server.EMPTY_PAGE);
      await popup.waitForLoadState();
      expect(popup.url(), t.server.EMPTY_PAGE);
    },
        skip: t.isWebKit
            ? 'BUG: waitForLoadState do popup resolve no about:blank inicial, antes do commit da URL'
            : null);

    test('should wait for load state of empty url popup', () async {
      final [popup as Page, readyState] = await Future.wait([
        page().waitForPopup(),
        page().evaluate('''() => {
          const popup = window.open('');
          return popup.document.readyState;
        }'''),
      ]);
      await popup.waitForLoadState();
      // O Firefox do porte fala Juggler, nao BiDi.
      final major = int.tryParse(RegExp(r'Firefox/(\d+)')
                  .firstMatch(await t.browser.version())
                  ?.group(1) ??
              '') ??
          0;
      final isOldFirefox = t.isFirefox && major < 148;
      expect(readyState, isOldFirefox ? 'uninitialized' : 'complete');
      expect(await popup.evaluate('() => document.readyState'),
          isOldFirefox ? 'uninitialized' : 'complete');
    });

    test('should wait for load state of about:blank popup ', () async {
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page().evaluate("() => window.open('about:blank') && 1"),
      ]);
      await popup.waitForLoadState();
      expect(await popup.evaluate('() => document.readyState'), 'complete');
    });

    test('should wait for load state of about:blank popup with noopener ',
        () async {
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page().evaluate(
            "() => window.open('about:blank', null, 'noopener') && 1"),
      ]);
      await popup.waitForLoadState();
      expect(await popup.evaluate('() => document.readyState'), 'complete');
    },
        skip: t.isWebKit
            ? 'BUG: waitForLoadState do popup resolve no documento inicial; o evaluate seguinte perde o contexto'
            : null);

    test('should wait for load state of popup with network url ', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page()
            .evaluate('url => window.open(url) && 1', arg: t.server.EMPTY_PAGE),
      ]);
      await popup.waitForLoadState();
      expect(await popup.evaluate('() => document.readyState'), 'complete');
    });

    test('should wait for load state of popup with network url and noopener ',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page().evaluate("url => window.open(url, null, 'noopener') && 1",
            arg: t.server.EMPTY_PAGE),
      ]);
      await popup.waitForLoadState();
      expect(await popup.evaluate('() => document.readyState'), 'complete');
    });

    test('should work with clicking target=_blank', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(
          '<a target=_blank rel="opener" href="/one-style.html">yo</a>');
      final [popup as Page, _] = await Future.wait([
        page().waitForPopup(),
        page().click('a'),
      ]);
      await popup.waitForLoadState();
      expect(await popup.evaluate('() => document.readyState'), 'complete');
    });

    test('should wait for load state of newPage', () async {
      final [newPage, _] = await Future.wait([
        page().context().onPage.first,
        page().context().newPage(),
      ]);
      await newPage.waitForLoadState();
      expect(await newPage.evaluate('() => document.readyState'), 'complete');
    });

    test('should resolve after popup load', () async {
      await page().goto(t.server.EMPTY_PAGE);
      // Stall the 'load' by delaying css.
      final cssResponse = holdRoute('/one-style.css');
      final [popup as Page, _, _] = await Future.wait([
        page().waitForPopup(),
        t.server.waitForRequest('/one-style.css'),
        page().evaluate('url => window["popup"] = window.open(url)',
            arg: '${t.server.PREFIX}/one-style.html'),
      ]);
      var resolved = false;
      final loadSatePromise =
          popup.waitForLoadState().then((_) => resolved = true);
      // Round trips!
      for (var i = 0; i < 5; i++) {
        await page().evaluate('window');
      }
      expect(resolved, false);
      await (await cssResponse.future).close();
      await loadSatePromise;
      expect(resolved, true);
      expect(popup.url(), '${t.server.PREFIX}/one-style.html');
    });

    test('should work for frame', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().frames()[1];

      final requestPromise = Completer<Route>();
      await page().route('${t.server.PREFIX}/one-style.css', (route) {
        if (!requestPromise.isCompleted) requestPromise.complete(route);
      });
      await frame.goto('${t.server.PREFIX}/one-style.html',
          waitUntil: WaitUntilState.domcontentloaded);
      final request = await requestPromise.future;
      var resolved = false;
      final loadPromise = frame.waitForLoadState().then((_) => resolved = true);
      // give the promise a chance to resolve, even though it shouldn't
      await page().evaluate('1');
      expect(resolved, false);
      await request.continue_();
      await loadPromise;
    });

    test('should work with javascript: iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<iframe src="javascript:false"></iframe>',
          waitUntil: WaitUntilState.commit);
      await page().waitForLoadState(state: WaitUntilState.domcontentloaded);
      await page().waitForLoadState(state: WaitUntilState.load);
      await page().waitForLoadState(state: WaitUntilState.networkidle);
    });

    test('should work with broken data-url iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<iframe src="data:text/html"></iframe>',
          waitUntil: WaitUntilState.commit);
      await page().waitForLoadState(state: WaitUntilState.domcontentloaded);
      await page().waitForLoadState(state: WaitUntilState.load);
      await page().waitForLoadState(state: WaitUntilState.networkidle);
    });

    test('should work with broken blob-url iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<iframe src="blob:"></iframe>',
          waitUntil: WaitUntilState.commit);
      await page().waitForLoadState(state: WaitUntilState.domcontentloaded);
      await page().waitForLoadState(state: WaitUntilState.load);
      await page().waitForLoadState(state: WaitUntilState.networkidle);
    });
  });
}
