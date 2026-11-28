// Ported from upstream tests/page/locator-list.spec.ts.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-list.spec.ts', (t) {
    test('locator.all should work', () async {
      final page = t.page;
      await page.setContent('<div><p>A</p><p>B</p><p>C</p></div>');
      final texts = <String>[];
      for (final p in await page.locator('div >> p').all()) {
        texts.add(await p.textContent());
      }
      expect(texts, ['A', 'B', 'C']);
    });
  });
}
