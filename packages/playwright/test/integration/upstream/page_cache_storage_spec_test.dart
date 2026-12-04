// Porte de tests/page/page-cache-storage.spec.ts.
//
// O `test.fail(browserName === 'webkit')` do upstream vira a verificacao
// invertida no WebKit: o CacheStorage efemero nao sobrevive ao reload.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-cache-storage.spec.ts', (t) {
    Page page() => t.page;

    // https://github.com/microsoft/playwright/issues/41618
    test('CacheStorage entry should survive page.reload()', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''async () => {
        const cache = await caches.open('repro-cache');
        await cache.put('/meta', new Response('payload'));
      }''');

      await page().reload();

      final after = await page().evaluate('''async () => {
        const cache = await caches.open('repro-cache');
        const resp = await cache.match('/meta');
        return resp ? await resp.text() : null;
      }''');
      if (t.isWebKit) {
        // Ephemeral CacheStorage is not persisted across reload in WebKit,
        // consistent with Safari (test.fail no upstream).
        expect(after, isNot('payload'));
      } else {
        expect(after, 'payload');
      }
    });
  });
}
