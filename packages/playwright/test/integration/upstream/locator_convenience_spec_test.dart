// Ported from upstream tests/page/locator-convenience.spec.ts.
//
// `page.getAttribute(selector)` and the other selector-taking state getters
// are `page.mainFrame()` delegates upstream; the port has them on [Frame]
// only, so the tests call them there.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-convenience.spec.ts', (t) {
    test('should have a nice preview', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/dom.html');
      final outer = page.locator('#outer');
      final inner = outer.locator('#inner');
      final check = page.locator('#check');
      final text = await inner.evaluateHandle('e => e.firstChild');
      await page.evaluate('() => 1');
      expect('$outer', "locator('#outer')");
      expect('$inner', "locator('#outer').locator('#inner')");
      expect('$text', 'JSHandle@#text=Text,↵more text');
      expect('$check', "locator('#check')");
    });

    test('getAttribute should work', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/dom.html');
      final locator = page.locator('#outer');
      expect(await locator.getAttribute('name'), 'value');
      expect(await locator.getAttribute('foo'), isNull);
      expect(await page.mainFrame().getAttribute('#outer', 'name'), 'value');
      expect(await page.mainFrame().getAttribute('#outer', 'foo'), isNull);
    });

    test('inputValue should work', () async {
      final page = t.page;
      final frame = page.mainFrame();
      await page.goto('${t.server.PREFIX}/dom.html');

      await frame.selectOption('#select', 'foo');
      expect(await frame.inputValue('#select'), 'foo');

      await page.fill('#textarea', 'text value');
      expect(await frame.inputValue('#textarea'), 'text value');

      await page.fill('#input', 'input value');
      expect(await frame.inputValue('#input'), 'input value');
      final locator = page.locator('#input');
      expect(await locator.inputValue(), 'input value');

      expect(messageOf(await catchError(() => frame.inputValue('#inner'))),
          contains('Node is not an <input>, <textarea> or <select> element'));
      final locator2 = page.locator('#inner');
      expect(messageOf(await catchError(() => locator2.inputValue())),
          contains('Node is not an <input>, <textarea> or <select> element'));
    });

    test('innerHTML should work', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/dom.html');
      final locator = page.locator('#outer');
      expect(await locator.innerHTML(),
          '<div id="inner">Text,\nmore text</div>');
      expect(await page.mainFrame().innerHTML('#outer'),
          '<div id="inner">Text,\nmore text</div>');
    });

    test('innerText should work', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/dom.html');
      final locator = page.locator('#inner');
      expect(await locator.innerText(), 'Text, more text');
      expect(await page.mainFrame().innerText('#inner'), 'Text, more text');
    });

    test('innerText should throw', () async {
      final page = t.page;
      await page.setContent('<svg>text</svg>');
      final error1 = await catchError(() => page.mainFrame().innerText('svg'));
      expect(messageOf(error1), contains('Node is not an HTMLElement'));
      final locator = page.locator('svg');
      final error2 = await catchError(() => locator.innerText());
      expect(messageOf(error2), contains('Node is not an HTMLElement'));
    });

    test('innerText should produce log', () async {
      final page = t.page;
      await page.setContent('<div>Hello</div>');
      final locator = page.locator('span');
      final error = await catchError(
          () => locator.innerText(timeout: const Duration(seconds: 1)));
      expect(messageOf(error), contains("waiting for locator('span')"));
    });

    test('textContent should work', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/dom.html');
      final locator = page.locator('#inner');
      expect(await locator.textContent(), 'Text,\nmore text');
      expect(await page.mainFrame().textContent('#inner'), 'Text,\nmore text');
    });

    test('isEnabled and isDisabled should work', () async {
      final page = t.page;
      final frame = page.mainFrame();
      await page.setContent('''
    <button disabled>button1</button>
    <button>button2</button>
    <div>div</div>
  ''');
      final div = page.locator('div');
      expect(await div.isEnabled(), true);
      expect(await div.isDisabled(), false);
      expect(await frame.isEnabled('div'), true);
      expect(await frame.isDisabled('div'), false);
      final button1 = page.locator(':text("button1")');
      expect(await button1.isEnabled(), false);
      expect(await button1.isDisabled(), true);
      expect(await frame.isEnabled(':text("button1")'), false);
      expect(await frame.isDisabled(':text("button1")'), true);
      final button2 = page.locator(':text("button2")');
      expect(await button2.isEnabled(), true);
      expect(await button2.isDisabled(), false);
      expect(await frame.isEnabled(':text("button2")'), true);
      expect(await frame.isDisabled(':text("button2")'), false);
    });

    test('isEditable should work', () async {
      final page = t.page;
      final frame = page.mainFrame();
      await page.setContent('''
    <input id=input1 disabled>
    <textarea></textarea>
    <input id=input2>
    <div contenteditable="true"></div>
    <span id=span1 role=textbox aria-readonly=true></span>
    <span id=span2 role=textbox></span>
    <button>button</button>
  ''');
      await t.evalOnSelector('textarea', 't => t.readOnly = true');
      final input1 = page.locator('#input1');
      expect(await input1.isEditable(), false);
      expect(await frame.isEditable('#input1'), false);
      final input2 = page.locator('#input2');
      expect(await input2.isEditable(), true);
      expect(await frame.isEditable('#input2'), true);
      final textarea = page.locator('textarea');
      expect(await textarea.isEditable(), false);
      expect(await frame.isEditable('textarea'), false);
      expect(await page.locator('div').isEditable(), true);
      expect(await page.locator('#span1').isEditable(), false);
      expect(await page.locator('#span2').isEditable(), true);
      final error =
          await catchError(() => page.locator('button').isEditable());
      expect(
          messageOf(error),
          contains(
              'Element is not an <input>, <textarea>, <select> or [contenteditable] and does not have a role allowing [aria-readonly]'));
    });

    test('isChecked should work', () async {
      final page = t.page;
      final frame = page.mainFrame();
      await page.setContent(
          "<input type='checkbox' checked><div>Not a checkbox</div>");
      final element = page.locator('input');
      expect(await element.isChecked(), true);
      expect(await frame.isChecked('input'), true);
      await element.evaluate('input => input.checked = false');
      expect(await element.isChecked(), false);
      expect(await frame.isChecked('input'), false);
      final error = await catchError(() => frame.isChecked('div'));
      expect(messageOf(error), contains('Not a checkbox or radio button'));
    });

    test('isChecked should work for indeterminate input', () async {
      final page = t.page;
      await page.setContent('<input type="checkbox" checked>');
      await page.locator('input').evaluate('e => e.indeterminate = true');

      expect(await page.locator('input').isChecked(), true);
      await expectLocator(page.locator('input')).toBeChecked();

      await page.locator('input').uncheck();

      expect(await page.locator('input').isChecked(), false);
      await expectLocator(page.locator('input')).not.toBeChecked();
    });

    test('allTextContents should work', () async {
      final page = t.page;
      await page.setContent('<div>A</div><div>B</div><div>C</div>');
      expect(await page.locator('div').allTextContents(), ['A', 'B', 'C']);
    });

    test('allInnerTexts should work', () async {
      final page = t.page;
      await page.setContent('<div>A</div><div>B</div><div>C</div>');
      expect(await page.locator('div').allInnerTexts(), ['A', 'B', 'C']);
    });

    test('should return page', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/two-frames.html');
      final outer = page.locator('#outer');
      expect(outer.page, same(page));

      final inner = outer.locator('#inner');
      expect(inner.page, same(page));

      final inFrame = page.frames()[1].locator('div');
      expect(inFrame.page, same(page));
    });

    test('description should return null for locator without description',
        () async {
      final locator = t.page.locator('button');
      expect(locator.description(), isNull);
    });

    test(
        'description should return description for locator with simple description',
        () async {
      final locator = t.page.locator('button').describe('Submit button');
      expect(locator.description(), 'Submit button');
    });

    test('description should return description with special characters',
        () async {
      final locator = t.page
          .locator('div')
          .describe('Button with "quotes" and \'apostrophes\'');
      expect(locator.description(), 'Button with "quotes" and \'apostrophes\'');
    });

    test('description should return description for chained locators',
        () async {
      final locator =
          t.page.locator('form').locator('input').describe('Form input field');
      expect(locator.description(), 'Form input field');
    });

    test(
        'description should return description for locator with multiple describe calls',
        () async {
      final locator1 = t.page.locator('foo').describe('First description');
      expect(locator1.description(), 'First description');
      final locator2 =
          locator1.locator('button').describe('Second description');
      expect(locator2.description(), 'Second description');
      final locator3 = locator2.locator('button');
      expect(locator3.description(), isNull);
    });

    test('toString() returns formatted locator', () async {
      final locator = t.page.getByRole('button', name: 'Submit');
      expect(locator.toString(), "getByRole('button', { name: 'Submit' })");
      expect(locator.description(), isNull);
    });

    test('toString() prefers description', () async {
      final locator = t.page
          .getByRole('button', name: 'Submit')
          .describe('Submit button');
      expect(locator.toString(), 'Submit button');
      expect(locator.toString(), locator.description());
    });
  });
}
