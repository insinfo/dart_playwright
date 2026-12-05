// Porte de tests/page/expect-to-have-value.spec.ts.
//
// Os `expect(locator).toX()` do upstream sao os `expectLocator` de
// package:playwright_test; o `error.message` e o `toString()` da falha, e o
// `stripAnsi` nao tem o que tirar, porque o porte nao colore as mensagens.
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _s1 = Duration(seconds: 1);

void main() {
  pageSpecs('expect-to-have-value.spec.ts', (t) {
    test('should work', () async {
      final page = t.page;
      await page.setContent('<input id=node></input>');
      final locator = page.locator('#node');
      await locator.fill('Text content');
      await expectLocator(locator).toHaveValue('Text content');
    });

    test('should work with label', () async {
      final page = t.page;
      await page.setContent('<label><input></input></label>');
      await page.locator('label input').fill('Text content');
      await expectLocator(page.locator('label')).toHaveValue('Text content');
    });

    test('should work with regex', () async {
      final page = t.page;
      await page.setContent('<input id=node></input>');
      final locator = page.locator('#node');
      await locator.fill('Text content');
      await expectLocator(locator).toHaveValue(RegExp('Text'));
    });

    test('should support failure', () async {
      final page = t.page;
      await page.setContent('<input id=node></input>');
      final locator = page.locator('#node');
      await locator.fill('Text content');
      final error = await errorOf(
          expectLocator(locator).toHaveValue(RegExp('Text2'), timeout: _s1));
      expect('$error', contains('"Text content"'));
    });

    group('toHaveValues with multi-select', () {
      test('works with text', () async {
        final page = t.page;
        await page.setContent('''
      <select multiple>
        <option value="R">Red</option>
        <option value="G">Green</option>
        <option value="B">Blue</option>
      </select>
    ''');
        final locator = page.locator('select');
        await locator.selectOption(['R', 'G']);
        await expectLocator(locator).toHaveValues(['R', 'G']);
      });

      test('follows labels', () async {
        final page = t.page;
        await page.setContent('''
      <label for="colors">Pick a Color</label>
      <select id="colors" multiple>
        <option value="R">Red</option>
        <option value="G">Green</option>
        <option value="B">Blue</option>
      </select>
    ''');
        final locator = page.locator('text=Pick a Color');
        await locator.selectOption(['R', 'G']);
        await expectLocator(locator).toHaveValues(['R', 'G']);
      });

      test('exact match with text failure', () async {
        final page = t.page;
        await page.setContent('''
      <select multiple>
        <option value="RR">Red</option>
        <option value="GG">Green</option>
      </select>
    ''');
        final locator = page.locator('select');
        await locator.selectOption(['RR', 'GG']);
        final error = await errorOf(
            expectLocator(locator).toHaveValues(['R', 'G'], timeout: _s1));
        expect('$error', contains('-   "R"'));
        expect('$error', contains('+   "RR"'));
      });

      test('works with regex', () async {
        final page = t.page;
        await page.setContent('''
      <select multiple>
        <option value="R">Red</option>
        <option value="G">Green</option>
        <option value="B">Blue</option>
      </select>
    ''');
        final locator = page.locator('select');
        await locator.selectOption(['R', 'G']);
        await expectLocator(locator).toHaveValues([RegExp('R'), RegExp('G')]);
      });

      test('fails when items not selected', () async {
        final page = t.page;
        await page.setContent('''
      <select multiple>
        <option value="R">Red</option>
        <option value="G">Green</option>
        <option value="B">Blue</option>
      </select>
    ''');
        final locator = page.locator('select');
        await locator.selectOption(['B']);
        final error = await errorOf(expectLocator(locator)
            .toHaveValues([RegExp('R'), RegExp('G')], timeout: _s1));
        expect('$error', contains('+   "B"'));
      });

      test('fails when multiple not specified', () async {
        final page = t.page;
        await page.setContent('''
      <select>
        <option value="R">Red</option>
        <option value="G">Green</option>
        <option value="B">Blue</option>
      </select>
    ''');
        final locator = page.locator('select');
        await locator.selectOption(['B']);
        final error = await errorOf(expectLocator(locator)
            .toHaveValues([RegExp('R'), RegExp('G')], timeout: _s1));
        expect('$error',
            contains('Not a select element with a multiple attribute'));
      });

      test('fails when not a select element', () async {
        final page = t.page;
        await page.setContent('''
      <input value="foo" />
    ''');
        final locator = page.locator('input');
        final error = await errorOf(expectLocator(locator)
            .toHaveValues([RegExp('R'), RegExp('G')], timeout: _s1));
        expect('$error',
            contains('Not a select element with a multiple attribute'));
      });
    });
  });
}
