// Porte de tests/page/elementhandle-misc.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-misc.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().mainFrame().querySelector(selector))!;

    test('should hover', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      final button = await $('#button-6');
      await button.hover();
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });
    test('should hover when Node is removed', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await page().evaluate('() => delete window["Node"]');
      final button = await $('#button-6');
      await button.hover();
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });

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

    test('should check the box', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      final input = await $('input');
      await input.check();
      expect(await page().evaluate('checkbox.checked'), true);
    });
    test('should check the box using setChecked', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      final input = await $('input');
      await input.setChecked(true);
      expect(await page().evaluate('checkbox.checked'), true);
      await input.setChecked(false);
      expect(await page().evaluate('checkbox.checked'), false);
    });
    test('should uncheck the box', () async {
      await page()
          .setContent("<input id='checkbox' type='checkbox' checked></input>");
      final input = await $('input');
      await input.uncheck();
      expect(await page().evaluate('checkbox.checked'), false);
    });
    test('should select single option', () async {
      await page().goto('${t.server.PREFIX}/input/select.html');
      final select = await $('select');
      await select.selectOption('blue');
      expect(await page().evaluate('() => window["result"].onInput'), ['blue']);
      expect(
          await page().evaluate('() => window["result"].onChange'), ['blue']);
    });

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
