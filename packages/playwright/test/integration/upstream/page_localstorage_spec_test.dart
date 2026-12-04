// Porte de tests/page/page-localstorage.spec.ts.
//
// Os itens sao records `(name:, value:)`, que se comparam por valor como os
// objetos do `toEqual` do upstream.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-localstorage.spec.ts', (t) {
    Page page() => t.page;

    test('localStorage.items returns empty array on fresh origin', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().localStorage.items(), isEmpty);
    });

    test('localStorage.getItem returns null for missing key', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().localStorage.getItem('absent'), isNull);
    });

    test('localStorage.setItem persists and surfaces in items()/getItem()',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().localStorage.setItem('alpha', '1');
      await page().localStorage.setItem('beta', '2');

      expect((await page().localStorage.items()).toSet(), {
        (name: 'alpha', value: '1'),
        (name: 'beta', value: '2'),
      });
      expect(await page().localStorage.getItem('alpha'), '1');
      expect(await page().evaluate("() => localStorage.getItem('alpha')"), '1');
    });

    test('localStorage.setItem overwrites existing value', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().localStorage.setItem('k', 'first');
      await page().localStorage.setItem('k', 'second');
      expect(await page().localStorage.getItem('k'), 'second');
    });

    test('localStorage.removeItem removes a single item', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().localStorage.setItem('a', '1');
      await page().localStorage.setItem('b', '2');

      await page().localStorage.removeItem('a');
      expect(await page().localStorage.items(), [(name: 'b', value: '2')]);
    });

    test('localStorage.clear empties storage', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().localStorage.setItem('a', '1');
      await page().localStorage.setItem('b', '2');

      await page().localStorage.clear();
      expect(await page().localStorage.items(), isEmpty);
    });

    test('sessionStorage round-trip', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().sessionStorage.items(), isEmpty);

      await page().sessionStorage.setItem('s1', 'v1');
      await page().sessionStorage.setItem('s2', 'v2');
      expect((await page().sessionStorage.items()).toSet(), {
        (name: 's1', value: 'v1'),
        (name: 's2', value: 'v2'),
      });
      expect(await page().sessionStorage.getItem('s1'), 'v1');

      await page().sessionStorage.removeItem('s1');
      expect(await page().sessionStorage.items(), [(name: 's2', value: 'v2')]);

      await page().sessionStorage.clear();
      expect(await page().sessionStorage.items(), isEmpty);
    });

    test('localStorage and sessionStorage are independent', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().localStorage.setItem('shared', 'local');
      await page().sessionStorage.setItem('shared', 'session');

      expect(await page().localStorage.getItem('shared'), 'local');
      expect(await page().sessionStorage.getItem('shared'), 'session');

      await page().localStorage.clear();
      expect(await page().localStorage.items(), isEmpty);
      expect(await page().sessionStorage.getItem('shared'), 'session');
    });

    test('storage methods are scoped to the current origin', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      await page().localStorage.setItem('k', 'origin-1');

      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      expect(await page().localStorage.items(), isEmpty);
      await page().localStorage.setItem('k', 'origin-2');

      await page().goto('${t.server.PREFIX}/empty.html');
      expect(await page().localStorage.getItem('k'), 'origin-1');
    });
  });
}
