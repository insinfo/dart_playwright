// Porte de tests/page/page-check.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-check.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();

    test('should check the box @smoke', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      await main().check('input');
      expect(await page().evaluate('() => window["checkbox"].checked'), true);
    });

    test('should not check the checked box', () async {
      await page()
          .setContent("<input id='checkbox' type='checkbox' checked></input>");
      await main().check('input');
      expect(await page().evaluate('() => window["checkbox"].checked'), true);
    });

    test('should uncheck the box', () async {
      await page()
          .setContent("<input id='checkbox' type='checkbox' checked></input>");
      await main().uncheck('input');
      expect(await page().evaluate('() => window["checkbox"].checked'), false);
    });

    test('should not uncheck the unchecked box', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      await main().uncheck('input');
      expect(await page().evaluate('() => window["checkbox"].checked'), false);
    });

    test('should check radio', () async {
      await page().setContent('''
    <input type='radio'>one</input>
    <input id='two' type='radio'>two</input>
    <input type='radio'>three</input>''');
      await main().check('#two');
      expect(await page().evaluate('() => window["two"].checked'), true);
    });

    test('should check radio by aria role', () async {
      await page().setContent('''<div role='radio' id='checkbox'>CHECKBOX</div>
    <script>
      checkbox.addEventListener('click', () => checkbox.setAttribute('aria-checked', 'true'));
    </script>''');
      await main().check('div');
      expect(
          await page().evaluate(
              '() => window["checkbox"].getAttribute("aria-checked")'),
          'true');
    });

    test('should uncheck radio by aria role', () async {
      await page().setContent(
          '''<div role='radio' id='checkbox' aria-checked="true">CHECKBOX</div>
    <script>
      checkbox.addEventListener('click', () => checkbox.setAttribute('aria-checked', 'false'));
    </script>''');
      await main().uncheck('div');
      expect(
          await page().evaluate(
              '() => window["checkbox"].getAttribute("aria-checked")'),
          'false');
    });

    const roles = [
      'checkbox',
      'menuitemcheckbox',
      'option',
      'radio',
      'switch',
      'menuitemradio',
      'treeitem'
    ];

    test('should check the box by aria role', () async {
      for (final role in roles) {
        await page()
            .setContent('''<div role='$role' id='checkbox'>CHECKBOX</div>
        <script>
          checkbox.addEventListener('click', () => checkbox.setAttribute('aria-checked', 'true'));
        </script>''');
        await main().check('div');
        expect(
            await page().evaluate(
                '() => window["checkbox"].getAttribute("aria-checked")'),
            'true',
            reason: 'role=$role');
      }
    });

    test('should uncheck the box by aria role', () async {
      for (final role in roles) {
        await page().setContent(
            '''<div role='$role' id='checkbox' aria-checked="true">CHECKBOX</div>
        <script>
          checkbox.addEventListener('click', () => checkbox.setAttribute('aria-checked', 'false'));
        </script>''');
        await main().uncheck('div');
        expect(
            await page().evaluate(
                '() => window["checkbox"].getAttribute("aria-checked")'),
            'false',
            reason: 'role=$role');
      }
    });

    test('should throw when not a checkbox', () async {
      await page().setContent('<div>Check me</div>');
      final error = await errorOf(main().check('div'));
      expect('$error', contains('Not a checkbox or radio button'));
    });

    test('should throw when not a checkbox 2', () async {
      await page().setContent('<div role=button>Check me</div>');
      final error = await errorOf(main().check('div'));
      expect('$error', contains('Not a checkbox or radio button'));
    });

    test('should check the box inside a button', () async {
      await page()
          .setContent("<div role='button'><input type='checkbox'></div>");
      await main().check('input');
      expect(await main().evalOnSelector('input', '(input) => input.checked'),
          true);
      expect(await main().isChecked('input'), true);
      expect(await (await main().querySelector('input'))!.isChecked(), true);
    });

    test('should check the label with position', () async {
      await page().setContent('''
    <input id='checkbox' type='checkbox' style='width: 5px; height: 5px;'>
    <label for='checkbox'>
      <a href=${jsonEncode(t.server.EMPTY_PAGE)}>I am a long link that goes away so that nothing good will happen if you click on me</a>
      Click me
    </label>''');
      final box =
          (await (await main().querySelector('text=Click me'))!.boundingBox())!;
      await page().check('text=Click me', position: (x: box.width - 10, y: 2));
      expect(await main().evalOnSelector('input', '(input) => input.checked'),
          true);
    });

    test('trial run should not check', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      await page().check('input', trial: true);
      expect(await page().evaluate("() => window['checkbox'].checked"), false);
    });

    test('trial run should not uncheck', () async {
      await page()
          .setContent("<input id='checkbox' type='checkbox' checked></input>");
      await page().uncheck('input', trial: true);
      expect(await page().evaluate("() => window['checkbox'].checked"), true);
    });

    test('should check the box using setChecked', () async {
      await page().setContent("<input id='checkbox' type='checkbox'></input>");
      // page.setChecked(sel) e o locator sem strict.
      await page().locator('input').setChecked(true, strict: false);
      expect(await page().evaluate('() => window["checkbox"].checked'), true);
      await page().locator('input').setChecked(false, strict: false);
      expect(await page().evaluate('() => window["checkbox"].checked'), false);
    });

    test('should throw when trying to uncheck radio button', () async {
      await page()
          .setContent("<input type='radio' name='test' checked id='radio'>");
      final error = await errorOf(main().uncheck('#radio'));
      expect('$error', contains('Cannot uncheck radio button'));
    });
  });
}
