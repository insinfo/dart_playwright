// Porte de tests/page/page-autowaiting-no-hang.spec.ts.
//
// O `page.waitForEvent('popup')` do upstream e o `waitForPopup`; o
// `req.socket.destroy()` e o `detachSocket` do `HttpResponse` seguido de
// `destroy`. Os `expect(locator).toHaveText/toContainText` do playwright_test
// viram `expectPoll` sobre o `textContent`.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-autowaiting-no-hang.spec.ts', (t) {
    Page page() => t.page;

    test('clicking on links which do not commit navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page()
          .setContent("<a href='${t.httpsServer.EMPTY_PAGE}'>foobar</a>");
      await page().click('a');
    });

    test('calling window.stop async', () async {
      t.server.setRoute('/empty.html', (req, res) {});
      await page().evaluate('''url => {
        window.location.href = url;
        setTimeout(() => window.stop(), 100);
      }''', arg: t.server.EMPTY_PAGE);
    });

    test('calling window.stop sync', () async {
      await page().evaluate('''url => {
        window.location.href = url;
        window.stop();
      }''', arg: t.server.EMPTY_PAGE);
    });

    test('assigning location to about:blank', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('window.location.href = "about:blank";');
    });

    test('assigning location to about:blank after non-about:blank', () async {
      t.server.setRoute('/empty.html', (req, res) {});
      await page().evaluate('''
      window.location.href = "${t.server.EMPTY_PAGE}";
      window.location.href = "about:blank";''');
    });

    test('calling window.open and window.close', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        const popup = window.open(window.location.href);
        popup.close();
      }''');
    });

    test('opening a popup', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await Future.wait<Object?>([
        page().waitForPopup(),
        page().evaluate('() => window.open(window.location.href) && 1'),
      ]);
    });

    test('clicking in the middle of navigation that aborts', () async {
      final abortPromise = Completer<void>();
      final stallPromise = Completer<void>();

      t.server.setRoute('/stall.html', (req, res) async {
        // O Chromium refaz a requisicao numa conexao keep-alive que fechou
        // sem resposta; o `stallCallback` do upstream aguenta ser chamado de
        // novo.
        if (!stallPromise.isCompleted) stallPromise.complete();
        await abortPromise.future;
        final socket = await res.detachSocket(writeHeaders: false);
        socket.destroy();
      });

      await page().goto('${t.server.PREFIX}/one-style.html');
      unawaited(page()
          .goto('${t.server.PREFIX}/stall.html')
          .catchError((Object _) => null));
      await stallPromise.future;

      final clickPromise = page().click('body');
      await page().waitForTimeout(const Duration(milliseconds: 1000));
      abortPromise.complete();

      await clickPromise;
    });

    test('clicking in the middle of navigation that commits', () async {
      final commitPromise = Completer<void>();
      final stallPromise = Completer<void>();

      t.server.setRoute('/stall.html', (req, res) async {
        // O Chromium refaz a requisicao numa conexao keep-alive que fechou
        // sem resposta; o `stallCallback` do upstream aguenta ser chamado de
        // novo.
        if (!stallPromise.isCompleted) stallPromise.complete();
        await commitPromise.future;
        res.statusCode = 200;
        res.headers.set('Content-Type', 'text/html');
        res.write('hello world');
        await res.close();
      });

      await page().goto('${t.server.PREFIX}/one-style.html');
      unawaited(page()
          .goto('${t.server.PREFIX}/stall.html')
          .catchError((Object _) => null));
      await stallPromise.future;

      final clickPromise = page().click('body');
      await page().waitForTimeout(const Duration(milliseconds: 1000));
      commitPromise.complete();

      await clickPromise;
      await expectPoll(
          () => page().locator('body').textContent(), contains('hello world'));
    });

    // annotation: { type: 'issue', description:
    // 'https://github.com/microsoft/playwright/issues/41125' }
    test('clicking a link intercepted by the Navigation API same-document',
        () async {
      t.server.setRoute('/intercept.html', (req, res) async {
        res.statusCode = 200;
        res.headers.set('Content-Type', 'text/html');
        res.write('''
          <a id="go" href="/other">go</a>
          <p id="status">initial</p>
          <script>
            navigation.addEventListener('navigate', event => {
              if (!event.canIntercept)
                return;
              event.intercept({
                handler: async () => {
                  const dest = new URL(event.destination.url).pathname;
                  document.getElementById('status').textContent = 'intercepted:' + dest;
                },
              });
            });
          </script>
        ''');
        await res.close();
      });

      await page().goto('${t.server.PREFIX}/intercept.html');
      await expectPoll(
          () => page().locator('#status').textContent(), 'initial');

      // Should not hang waiting for the same-document navigation to commit.
      await page().locator('#go').click();

      await expectPoll(
          () => page().locator('#status').textContent(), 'intercepted:/other');
      expect(Uri.parse(page().url()).path, '/other');
    });

    test('goBack in the middle of navigation that commits', () async {
      final commitPromise = Completer<void>();
      final stallPromise = Completer<void>();

      t.server.setRoute('/stall.html', (req, res) async {
        // O Chromium refaz a requisicao numa conexao keep-alive que fechou
        // sem resposta; o `stallCallback` do upstream aguenta ser chamado de
        // novo.
        if (!stallPromise.isCompleted) stallPromise.complete();
        await commitPromise.future;
        res.statusCode = 200;
        res.headers.set('Content-Type', 'text/html');
        res.write('hello world');
        await res.close();
      });

      await page().goto('${t.server.PREFIX}/one-style.html');
      unawaited(page()
          .goto('${t.server.PREFIX}/stall.html')
          .catchError((Object _) => null));
      await stallPromise.future;

      final goBackPromise =
          page().goBack().then<void>((_) {}).catchError((Object _) {});
      await page().waitForTimeout(const Duration(milliseconds: 1000));
      commitPromise.complete();

      await goBackPromise;
    });
  });
}
