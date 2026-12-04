// Porte de tests/page/page-strict.spec.ts.
//
// O `{ strict: true }` do upstream e o parametro nomeado `strict`. O
// `expect(locator).toBeVisible()` de "should escape tag names" vira o
// `locator.waitFor()` (visivel, estrito), que da a mesma violacao do modo
// estrito sem depender de um `expect` com polling.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-strict.spec.ts', (t) {
    Page page() => t.page;

    test('should fail page.textContent in strict mode', () async {
      await page()
          .setContent('<span>span1</span><div><span>target</span></div>');
      final error = await errorOf(page().textContent('span', strict: true));
      expect('$error', contains('strict mode violation'));
      expect(
          '$error', contains("1) <span>span1</span> aka getByText('span1')"));
      expect(
          '$error', contains("2) <span>target</span> aka getByText('target')"));
    });

    test('should fail page.getAttribute in strict mode', () async {
      await page()
          .setContent('<span>span1</span><div><span>target</span></div>');
      final error =
          await errorOf(page().getAttribute('span', 'id', strict: true));
      expect('$error', contains('strict mode violation'));
    });

    test('should fail page.fill in strict mode', () async {
      await page().setContent('<input></input><div><input></input></div>');
      final error = await errorOf(page().fill('input', 'text', strict: true));
      expect('$error', contains('strict mode violation'));
      expect(
          '$error', contains("1) <input/> aka getByRole('textbox').first()"));
      expect('$error',
          contains("2) <input/> aka locator('div').getByRole('textbox')"));
    });

    test('should fail page.\$ in strict mode', () async {
      await page()
          .setContent('<span>span1</span><div><span>target</span></div>');
      // const error = await page.$('span', { strict: true }).catch(e => e);
      final error = await errorOf(page().querySelector('span'));
      expect('$error', contains('strict mode violation'));
    }, skip: 'API: Page.querySelector nao aceita strict');

    test('should fail page.waitForSelector in strict mode', () async {
      await page()
          .setContent('<span>span1</span><div><span>target</span></div>');
      final error = await errorOf(page().waitForSelector('span', strict: true));
      expect('$error', contains('strict mode violation'));
    });

    test('should fail page.dispatchEvent in strict mode', () async {
      await page().setContent('<span></span><div><span></span></div>');
      final error = await errorOf(
          page().dispatchEvent('span', 'click', eventInit: {}, strict: true));
      expect('$error', contains('strict mode violation'));
      expect(
          '$error', contains("1) <span></span> aka locator('span').first()"));
      expect('$error', contains("2) <span></span> aka locator('div span')"));
    });

    test('should properly format :nth-child() in strict mode message',
        () async {
      await page().setContent('''
      <div>
        <div>
        </div>
        <div>
          <div>
          </div>
          <div>
          </div>
        </div>
      </div>
      <div>
        <div class='foo'>
        </div>
        <div class='foo'>
        </div>
      </div>
      ''');
      final error = await errorOf(page().locator('.foo').hover());
      expect('$error', contains('strict mode violation'));
      // Second div has body > div:nth-child(2) > div:nth-child(2) selector
      // which would be ambiguous if '>' were ' '.
      expect('$error', contains('body > div:nth-child(2) > div:nth-child(2)'));
    });

    test('should escape class names', () async {
      await page().setContent('''
      <div>
        <div></div>
        <div>
          <div></div>
          <div></div>
        </div>
      </div>
      <div>
        <div class='foo bar:0'>
        </div>
        <div class='foo bar:1'>
        </div>
      </div>
      ''');
      final error = await errorOf(page().locator('.foo').hover());
      expect('$error', contains('strict mode violation'));
      expect('$error', contains('<div class="foo bar:0'));
      expect('$error', contains('<div class="foo bar:1'));
    });

    test('should escape tag names', () async {
      await page().setContent('''
        <q:template> </q:template>
        <span>special test description</span>
        <q:template hidden="" aria-hidden="true">
          <span>special test description</span>
        </q:template>
      ''');
      final error =
          await errorOf(page().getByText('special test description').waitFor());
      expect('$error', contains('strict mode violation'));
      expect(
          '$error', contains("getByText('special test description').first()"));
      expect(
          '$error',
          contains("locator('q\\\\:template')"
              ".filter({ hasText: 'special test description' })"));
    });

    test('should keep the engine name for a "text=.." selector in strict mode',
        () async {
      await page().setContent('<div>..loading</div><div>..loading</div>');
      final error = await errorOf(page().locator('text=..loading').hover());
      expect('$error', contains('strict mode violation'));
      expect('$error', contains("locator('text=..loading')"));
    });
  });
}
