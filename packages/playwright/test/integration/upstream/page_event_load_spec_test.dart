// Porte de tests/page/page-event-load.spec.ts.
//
// O `page.on('load')` do upstream vira `onLoad`. A corrida entre
// `page.waitForEvent('load')` e `page.waitForTimeout(1000)` vira
// `onLoad.first` com `timeout` de 1s. O `expect(...).toContainText` vira
// `expectPoll`, e os `expect.soft` viram `expect` comuns.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-event-load.spec.ts', (t) {
    Page page() => t.page;

    // O upstream: it.fixme(browserName === 'firefox' && !isBidi). O porte
    // fala Juggler com o Firefox, nunca BiDi.
    final firefoxFixme = t.isFirefox
        ? 'fixme no upstream: o Firefox as vezes dispara duas vezes'
        : null;

    test('should fire once', () async {
      // https://github.com/microsoft/playwright/issues/15086
      var count = 0;
      final sub = page().onLoad.listen((_) => count++);
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/one-style.html');
      await page().waitForTimeout(const Duration(seconds: 1));
      expect(count, 1);
    }, skip: firefoxFixme);

    test('should fire once with iframe navigation', () async {
      // https://github.com/microsoft/playwright/issues/15086
      var requestCount = 0;
      t.server.setRoute('/tracker', (_, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('request count: ${++requestCount}');
        await res.close();
      });
      t.server.setRoute('/home', (_, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('''
      <!DOCTYPE html>
      <html>
        <head>
        </head>
        <body>
          <script>
            window.eventLog = [];
            window.addEventListener('load', () => {
              window.eventLog.push('load');
            });
          </script>
          <form id="trackerForm" action="/tracker" method="post" target="tracker">
            <input type="submit">
          </form>
          <iframe name="tracker" src="/tracker">
        </body>
      </html>
    ''');
        await res.close();
      });
      var count = 0;
      final sub = page().onLoad.listen((_) => count++);
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/home');
      final trackingFrame = page().frameLocator('[name=tracker]');
      await expectPoll(() => trackingFrame.locator(':scope').textContent(),
          contains('request count: 1'));
      final loadFired = page()
          .onLoad
          .first
          .then((_) => 'loadfired')
          .timeout(const Duration(seconds: 1), onTimeout: () => 'timeout');
      await page().locator('input[type=submit]').click();
      expect(await loadFired, 'timeout');
      expect(count, 1);
      expect(await page().evaluate("() => window['eventLog']"), ['load']);
    }, skip: firefoxFixme);
  });
}
