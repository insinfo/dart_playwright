// Porte de tests/page/elementhandle-query-selector.spec.ts.
//
// `page.evaluate(e => e.textContent, handle)` vira `handle.evaluate(...)`:
// o argumento do evaluate do porte e JSON, nao leva handle.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-query-selector.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;

    test('should query existing element', () async {
      await page().goto('${t.server.PREFIX}/playground.html');
      await page().setContent('<html><body><div class="second">'
          '<div class="inner">A</div></div></body></html>');
      final html = await $('html');
      final second = (await html.querySelector('.second'))!;
      final inner = (await second.querySelector('.inner'))!;
      expect(await inner.evaluate('(e) => e.textContent'), 'A');
    });

    test('should return null for non-existing element', () async {
      await page().setContent('<html><body><div class="second">'
          '<div class="inner">B</div></div></body></html>');
      final html = await $('html');
      expect(await html.querySelector('.third'), isNull);
    });

    test('should work for adopted elements', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final popupFuture = page().waitForPopup();
      await page().evaluate(
          '(url) => { window["__popup"] = window.open(url); }',
          arg: t.server.EMPTY_PAGE);
      final popup = await popupFuture;
      final divHandle = await page().evaluateHandle('''() => {
    const div = document.createElement('div');
    document.body.appendChild(div);
    const span = document.createElement('span');
    span.textContent = 'hello';
    div.appendChild(span);
    return div;
  }''') as ElementHandle;
      expect(await divHandle.querySelector('span'), isNotNull);
      expect(await divHandle.evalOnSelector('span', '(e) => e.textContent'),
          'hello');
      await popup.waitForLoadState(state: WaitUntilState.domcontentloaded);
      await page().evaluate('''() => {
    const div = document.querySelector('div');
    window['__popup'].document.body.appendChild(div);
  }''');
      expect(await divHandle.querySelector('span'), isNotNull);
      expect(await divHandle.evalOnSelector('span', '(e) => e.textContent'),
          'hello');
    });

    test('should query existing elements', () async {
      await page().setContent(
          '<html><body><div>A</div><br/><div>B</div></body></html>');
      final html = await $('html');
      final elements = await html.querySelectorAll('div');
      expect(elements.length, 2);
      expect(
          await Future.wait(
              elements.map((e) => e.evaluate('(e) => e.textContent'))),
          ['A', 'B']);
    });

    test('should return empty array for non-existing elements', () async {
      await page().setContent(
          '<html><body><span>A</span><br/><span>B</span></body></html>');
      final html = await $('html');
      expect(await html.querySelectorAll('div'), isEmpty);
    });

    test('xpath should query existing element', () async {
      await page().goto('${t.server.PREFIX}/playground.html');
      await page().setContent('<html><body><div class="second">'
          '<div class="inner">A</div></div></body></html>');
      final html = await $('html');
      final second = await html
          .querySelectorAll("xpath=./body/div[contains(@class, 'second')]");
      final inner = await second[0]
          .querySelectorAll("xpath=./div[contains(@class, 'inner')]");
      expect(await inner[0].evaluate('(e) => e.textContent'), 'A');
    });

    test('xpath should return null for non-existing element', () async {
      await page().setContent('<html><body><div class="second">'
          '<div class="inner">B</div></div></body></html>');
      final html = await $('html');
      expect(
          await html.querySelectorAll("xpath=/div[contains(@class, 'third')]"),
          isEmpty);
    });
  });
}
