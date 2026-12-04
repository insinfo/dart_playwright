// Porte de tests/page/eval-on-selector-all.spec.ts.
//
// O `page.$$eval` do upstream e `page.evalOnSelectorAll` no porte.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('eval-on-selector-all.spec.ts', (t) {
    Page page() => t.page;

    Future<dynamic> count(String selector) =>
        page().evalOnSelectorAll(selector, 'els => els.length');

    test('should work with css selector', () async {
      await page()
          .setContent('<div>hello</div><div>beautiful</div><div>world!</div>');
      final divsCount =
          await page().evalOnSelectorAll('css=div', 'divs => divs.length');
      expect(divsCount, 3);
    });

    test('should work with text selector', () async {
      await page().setContent('<div>hello</div><div>beautiful</div>'
          '<div>beautiful</div><div>world!</div>');
      final divsCount = await page()
          .evalOnSelectorAll('text="beautiful"', 'divs => divs.length');
      expect(divsCount, 2);
    });

    test('should work with xpath selector', () async {
      await page()
          .setContent('<div>hello</div><div>beautiful</div><div>world!</div>');
      final divsCount = await page()
          .evalOnSelectorAll('xpath=/html/body/div', 'divs => divs.length');
      expect(divsCount, 3);
    });

    test('should auto-detect css selector', () async {
      await page()
          .setContent('<div>hello</div><div>beautiful</div><div>world!</div>');
      final divsCount =
          await page().evalOnSelectorAll('div', 'divs => divs.length');
      expect(divsCount, 3);
    });

    test('should support >> syntax', () async {
      await page().setContent('<div><span>hello</span></div>'
          '<div>beautiful</div><div><span>wo</span><span>rld!</span></div>'
          '<span>Not this one</span>');
      final spansCount = await page()
          .evalOnSelectorAll('css=div >> css=span', 'spans => spans.length');
      expect(spansCount, 3);
    });

    test('should support * capture', () async {
      await page().setContent('<section><div><span>a</span></div></section>'
          '<section><div><span>b</span></div></section>');
      expect(await count('*css=div >> "b"'), 1);
      expect(await count('section >> *css=div >> "b"'), 1);
      expect(await count('section >> *'), 4);

      await page().setContent(
          '<section><div><span>a</span><span>a</span></div></section>');
      expect(await count('*css=div >> "a"'), 1);
      expect(await count('section >> *css=div >> "a"'), 1);

      await page().setContent('<div><span>a</span></div>'
          '<div><span>a</span></div>'
          '<section><div><span>a</span></div></section>');
      expect(await count('*css=div >> "a"'), 3);
      expect(await count('section >> *css=div >> "a"'), 1);
    });

    test('should support * capture when multiple paths match', () async {
      await page().setContent('<div><div><span></span></div></div><div></div>');
      expect(await count('*css=div >> span'), 2);
      await page().setContent('<div><div><span></span></div><span></span>'
          '<span></span></div><div></div>');
      expect(await count('*css=div >> span'), 2);
    });

    test('should return complex values', () async {
      await page()
          .setContent('<div>hello</div><div>beautiful</div><div>world!</div>');
      final texts = await page().evalOnSelectorAll(
          'css=div', 'divs => divs.map(div => div.textContent)');
      expect(texts, ['hello', 'beautiful', 'world!']);
    });

    test('should work with bogus Array.from', () async {
      await page()
          .setContent('<div>hello</div><div>beautiful</div><div>world!</div>');
      await page().evaluate('''() => {
        Array.from = () => [];
      }''');
      final divsCount =
          await page().evalOnSelectorAll('css=div', 'divs => divs.length');
      expect(divsCount, 3);
    });
  });
}
