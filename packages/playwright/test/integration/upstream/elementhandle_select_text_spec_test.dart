// Porte de tests/page/elementhandle-select-text.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-select-text.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;
    Future<dynamic> selection() =>
        page().evaluate('() => window.getSelection().toString()');

    test('should select textarea', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = await $('textarea');
      await textarea.evaluate("(textarea) => textarea.value = 'some value'");
      await textarea.selectText();
      expect(await selection(), 'some value');
    });

    test('should select input', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final input = await $('input');
      await input.evaluate("(input) => input.value = 'some value'");
      await input.selectText();
      expect(await selection(), 'some value');
    });

    test('should select plain div', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final div = await $('div.plain');
      await div.selectText();
      expect(await selection(), 'Plain div');
    });

    test('should timeout waiting for invisible element', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = await $('textarea');
      await textarea.evaluate("(e) => e.style.display = 'none'");
      final error = await errorOf(
          textarea.selectText(timeout: const Duration(seconds: 3)));
      expect('$error', contains('element is not visible'));
    });

    test('should wait for visible', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = await $('textarea');
      await textarea.evaluate("(textarea) => textarea.value = 'some value'");
      await textarea.evaluate("(e) => e.style.display = 'none'");
      var done = false;
      final promise = textarea
          .selectText(timeout: const Duration(seconds: 3))
          .then((_) => done = true);
      await page().waitForTimeout(const Duration(seconds: 1));
      expect(done, false);
      await textarea.evaluate("(e) => e.style.display = 'block'");
      await promise;
    });
  });
}
