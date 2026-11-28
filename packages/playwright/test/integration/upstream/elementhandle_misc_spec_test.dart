// Porte de tests/page/elementhandle-misc.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-misc.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().mainFrame().querySelector(selector))!;

    test('should hover', () {}, skip: 'API ausente: ElementHandle.hover');
    test('should hover when Node is removed', () {},
        skip: 'API ausente: ElementHandle.hover');

    test('should fill input', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final handle = await $('input');
      await handle.fill('some value');
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should fill input when Node is removed', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().evaluate('() => delete window["Node"]');
      final handle = await $('input');
      await handle.fill('some value');
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should check the box', () {},
        skip: 'API ausente: ElementHandle.check');
    test('should check the box using setChecked', () {},
        skip: 'API ausente: ElementHandle.setChecked');
    test('should uncheck the box', () {},
        skip: 'API ausente: ElementHandle.uncheck');
    test('should select single option', () {},
        skip: 'API ausente: ElementHandle.selectOption');

    test('should focus a button', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      final button = await $('button');
      expect(
          await button
              .evaluate('(button) => document.activeElement === button'),
          false);
      await button.focus();
      expect(
          await button
              .evaluate('(button) => document.activeElement === button'),
          true);
    });

    test('should allow disposing twice', () async {
      await page().setContent('<section>39</section>');
      final element = await $('section');
      await element.dispose();
      await element.dispose();
    });
  });
}
