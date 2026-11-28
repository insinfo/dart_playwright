// Ported from upstream tests/page/locator-element-handle.spec.ts.
//
// Upstream reads the handles back with `page.evaluate(fn, handle)`; the port's
// `page.evaluate` takes no argument, so the tests evaluate on the handle.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-element-handle.spec.ts', (t) {
    test('should query existing element @smoke', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/playground.html');
      await page.setContent(
          '<html><body><div class="second"><div class="inner">A</div></div></body></html>');
      final html = page.locator('html');
      final second = html.locator('.second');
      final inner = second.locator('.inner');
      final content =
          await (await inner.elementHandle()).evaluate('e => e.textContent');
      expect(content, 'A');
    });

    test('should query existing elements', () async {
      final page = t.page;
      await page.setContent(
          '<html><body><div>A</div><br/><div>B</div></body></html>');
      final html = page.locator('html');
      final elements = await html.locator('div').elementHandles();
      expect(elements.length, 2);
      final texts = await Future.wait(
          elements.map((element) => element.evaluate('e => e.textContent')));
      expect(texts, ['A', 'B']);
    });

    test('should return empty array for non-existing elements', () async {
      final page = t.page;
      await page.setContent(
          '<html><body><span>A</span><br/><span>B</span></body></html>');
      final html = page.locator('html');
      final elements = await html.locator('div').elementHandles();
      expect(elements.length, 0);
    });

    test('xpath should query existing element', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/playground.html');
      await page.setContent(
          '<html><body><div class="second"><div class="inner">A</div></div></body></html>');
      final html = page.locator('html');
      final second =
          html.locator("xpath=./body/div[contains(@class, 'second')]");
      final inner = second.locator("xpath=./div[contains(@class, 'inner')]");
      final content =
          await (await inner.elementHandle()).evaluate('e => e.textContent');
      expect(content, 'A');
    });

    test('xpath should return null for non-existing element', () async {
      final page = t.page;
      await page.setContent(
          '<html><body><div class="second"><div class="inner">B</div></div></body></html>');
      final html = page.locator('html');
      final second = await html
          .locator("xpath=/div[contains(@class, 'third')]")
          .elementHandles();
      expect(second, isEmpty);
    });
  });
}
