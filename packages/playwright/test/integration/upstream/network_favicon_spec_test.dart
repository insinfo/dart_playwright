// Porte dos testes de favicon de tests/page/page-request-intercept.spec.ts e
// tests/library/browsercontext-network-event.spec.ts.
//
// O Firefox busca o /favicon.ico mesmo headless. O upstream esconde esse
// pedido dos eventos de rede (frames.ts#requestStarted) e o aborta quando ha
// interceptacao; sem isso, o pedido do favicon aparecia nos `onRequest` e
// fazia `page-goto.spec.ts ... Cross-Origin-Opener-Policy after redirect`
// contar 3 pedidos em vez de 2.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-request-intercept.spec.ts', (t) {
    test('should abort favicon requests if interception is enabled', () async {
      var requestCount = 0;
      t.server.setRoute('/favicon.ico', (req, res) async {
        ++requestCount;
        res.headers.set('content-type', 'text/plain');
        res.write('my content');
        await res.close();
      });
      // Intercepta todos os pedidos.
      await t.page.route('**/*', (route) async {
        await route.fulfill(status: 200, body: 'Hello, world!');
      });
      await t.page.goto(t.server.EMPTY_PAGE);
      final response = await t.page.evaluate(
          "() => fetch('/favicon.ico').then(r => r.text()).catch(e => 'load failed')");
      expect(response, 'load failed');
      // O navegador pode pedir o favicon em segundo plano.
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(requestCount, 0);
    });
  });

  pageSpecs('browsercontext-network-event.spec.ts', (t) {
    test('should not fire events for favicon or favicon redirects', () async {
      const favicon = '/no-cache/favicon.ico';
      const hashedFaviconUrl = '/favicon-hashed.ico';
      const imagePath = '/fakeimage.png';
      const pagePath = '/page.html';
      t.server.setRedirect(favicon, hashedFaviconUrl);
      t.server.setRoute(pagePath, (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('''
          <!DOCTYPE html>
          <html>
            <head>
              <meta charset="utf-8">
              <link rel="icon" type="image/svg+xml" href="$favicon">
              <title>SVG Favicon Test</title>
            </head>
            <body>
              <img src="$imagePath" alt="my fake image">
            </body>
          </html>
        ''');
        await res.close();
      });

      final events = <String>[];
      final subs = [
        t.context.onRequest.listen((r) => events.add(r.url())),
        t.context.onResponse.listen((r) => events.add(r.url())),
        t.context.onRequestFinished.listen((r) => events.add(r.url())),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });

      await Future.wait([
        t.server.waitForRequest(favicon),
        t.server.waitForRequest(hashedFaviconUrl),
        t.page.goto('${t.server.PREFIX}$pagePath'),
      ]);

      expect(events, contains(contains(pagePath)));
      expect(events, contains(contains(imagePath)));
      expect(events, isNot(contains(contains(favicon))));
      expect(events, isNot(contains(contains(hashedFaviconUrl))));
    }, skip: t.isFirefox ? false : 'headless, so o Firefox pede o favicon');
  });
}
