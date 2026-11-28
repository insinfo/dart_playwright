// Porte de tests/page/elementhandle-type.spec.ts.
//
// Apesar do nome, o spec usa `page.type(seletor, ...)`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-type.spec.ts', (t) {
    Page page() => t.page;
    Future<dynamic> value() =>
        page().evalOnSelector('input', '(input) => input.value');

    test('should work', () async {
      await page().setContent("<input type='text' />");
      await page().type('input', 'hello');
      expect(await value(), 'hello');
    });

    test('should not select existing value', () async {
      await page().setContent("<input type='text' value='hello' />");
      await page().type('input', 'world');
      expect(await value(), 'worldhello');
    });

    test('should reset selection when not focused', () async {
      await page().setContent(
          "<input type='text' value='hello' /><div tabIndex=2>text</div>");
      await page().evalOnSelector('input', '''(input) => {
    input.selectionStart = 2;
    input.selectionEnd = 4;
    document.querySelector('div').focus();
  }''');
      await page().type('input', 'world');
      expect(await value(), 'worldhello');
    });

    test('should not modify selection when focused', () async {
      await page().setContent("<input type='text' value='hello' />");
      await page().evalOnSelector('input', '''(input) => {
    input.focus();
    input.selectionStart = 2;
    input.selectionEnd = 4;
  }''');
      await page().type('input', 'world');
      expect(await value(), 'heworldo');
    });

    test('should work with number input', () async {
      await page().setContent("<input type='number' value=2 />");
      await page().type('input', '13');
      expect(await value(), '132');
    }, skip: t.isWebKit ? 'upstream it.fail(webkit): WebKit c92a2aea' : null);
  });
}
