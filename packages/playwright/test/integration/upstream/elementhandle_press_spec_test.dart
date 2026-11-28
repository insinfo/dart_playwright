// Porte de tests/page/elementhandle-press.spec.ts.
//
// Apesar do nome, o spec usa `page.press(seletor, ...)`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-press.spec.ts', (t) {
    Page page() => t.page;
    Future<dynamic> value() =>
        page().evalOnSelector('input', '(input) => input.value');

    test('should work', () async {
      await page().setContent("<input type='text' />");
      await page().press('input', 'h');
      expect(await value(), 'h');
    });

    test('should not select existing value', () async {
      await page().setContent("<input type='text' value='hello' />");
      await page().press('input', 'w');
      expect(await value(), 'whello');
    });

    test('should reset selection when not focused', () async {
      await page().setContent(
          "<input type='text' value='hello' /><div tabIndex=2>text</div>");
      await page().evalOnSelector('input', '''(input) => {
    input.selectionStart = 2;
    input.selectionEnd = 4;
    document.querySelector('div').focus();
  }''');
      await page().press('input', 'w');
      expect(await value(), 'whello');
    });

    test('should not modify selection when focused', () async {
      await page().setContent("<input type='text' value='hello' />");
      await page().evalOnSelector('input', '''(input) => {
    input.focus();
    input.selectionStart = 2;
    input.selectionEnd = 4;
  }''');
      await page().press('input', 'w');
      expect(await value(), 'hewo');
    });

    test('should work with number input', () async {
      await page().setContent("<input type='number' value=2 />");
      await page().press('input', '1');
      expect(await value(), '12');
    }, skip: t.isWebKit ? 'upstream it.fail(webkit): WebKit c92a2aea' : null);
  });
}
