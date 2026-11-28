// Ported from upstream tests/page/selectors-role.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

Future<List<String>> _outer(Locator locator) async =>
    ((await locator.evaluateAll('els => els.map(e => e.outerHTML)')) as List)
        .cast<String>();

void main() {
  upstreamSpec('selectors-role.spec.ts', (t) {
    test('should detect roles', () async {
      final page = t.page;
      await page.setContent('''
    <button>Hello</button>
    <select multiple="" size="2"></select>
    <select></select>
    <h3>Heading</h3>
    <details><summary>Hello</summary></details>
    <div role="dialog">I am a dialog</div>
  ''');
      expect(await _outer(page.locator('role=button')),
          ['<button>Hello</button>']);
      expect(await _outer(page.locator('role=listbox')),
          ['<select multiple="" size="2"></select>']);
      expect(
          await _outer(page.locator('role=combobox')), ['<select></select>']);
      expect(await _outer(page.locator('role=heading')), ['<h3>Heading</h3>']);
      expect(await _outer(page.locator('role=group')),
          ['<details><summary>Hello</summary></details>']);
      expect(await _outer(page.locator('role=dialog')),
          ['<div role="dialog">I am a dialog</div>']);
      expect(await _outer(page.locator('role=menuitem')), isEmpty);
      expect(await _outer(page.getByRole('menuitem')), isEmpty);
    });

    test('should support selected', () async {
      final page = t.page;
      await page.setContent('''
    <select>
      <option>Hi</option>
      <option selected>Hello</option>
    </select>
    <div>
      <div role="option" aria-selected="true">Hi</div>
      <div role="option" aria-selected="false">Hello</div>
    </div>
  ''');
      const selected = [
        '<option selected="">Hello</option>',
        '<div role="option" aria-selected="true">Hi</div>',
      ];
      const notSelected = [
        '<option>Hi</option>',
        '<div role="option" aria-selected="false">Hello</div>',
      ];
      expect(await _outer(page.locator('role=option[selected]')), selected);
      expect(
          await _outer(page.locator('role=option[selected=true]')), selected);
      expect(await _outer(page.getByRole('option', selected: true)), selected);
      expect(await _outer(page.locator('role=option[selected=false]')),
          notSelected);
      expect(
          await _outer(page.getByRole('option', selected: false)), notSelected);
    });

    test('should support checked', () async {
      final page = t.page;
      await page.setContent('''
    <input type=checkbox>
    <input type=checkbox checked>
    <input type=checkbox indeterminate>
    <div role=checkbox aria-checked="true">Hi</div>
    <div role=checkbox aria-checked="false">Hello</div>
    <div role=checkbox>Unknown</div>
  ''');
      await t.$eval('[indeterminate]', 'input => input.indeterminate = true');
      const checked = [
        '<input type="checkbox" checked="">',
        '<div role="checkbox" aria-checked="true">Hi</div>',
      ];
      const unchecked = [
        '<input type="checkbox">',
        '<div role="checkbox" aria-checked="false">Hello</div>',
        '<div role="checkbox">Unknown</div>',
      ];
      expect(await _outer(page.locator('role=checkbox[checked]')), checked);
      expect(
          await _outer(page.locator('role=checkbox[checked=true]')), checked);
      expect(await _outer(page.getByRole('checkbox', checked: true)), checked);
      expect(await _outer(page.locator('role=checkbox[checked=false]')),
          unchecked);
      expect(
          await _outer(page.getByRole('checkbox', checked: false)), unchecked);
      expect(await _outer(page.locator('role=checkbox[checked="mixed"]')),
          ['<input type="checkbox" indeterminate="">']);
      expect(await _outer(page.locator('role=checkbox')), [
        '<input type="checkbox">',
        '<input type="checkbox" checked="">',
        '<input type="checkbox" indeterminate="">',
        '<div role="checkbox" aria-checked="true">Hi</div>',
        '<div role="checkbox" aria-checked="false">Hello</div>',
        '<div role="checkbox">Unknown</div>',
      ]);
    });

    test('should support pressed', () async {
      final page = t.page;
      await page.setContent('''
    <button>Hi</button>
    <button aria-pressed="true">Hello</button>
    <button aria-pressed="false">Bye</button>
    <button aria-pressed="mixed">Mixed</button>
  ''');
      const pressed = ['<button aria-pressed="true">Hello</button>'];
      const notPressed = [
        '<button>Hi</button>',
        '<button aria-pressed="false">Bye</button>',
      ];
      expect(await _outer(page.locator('role=button[pressed]')), pressed);
      expect(await _outer(page.locator('role=button[pressed=true]')), pressed);
      expect(await _outer(page.getByRole('button', pressed: true)), pressed);
      expect(
          await _outer(page.locator('role=button[pressed=false]')), notPressed);
      expect(
          await _outer(page.getByRole('button', pressed: false)), notPressed);
      expect(await _outer(page.locator('role=button[pressed="mixed"]')),
          ['<button aria-pressed="mixed">Mixed</button>']);
      expect(await _outer(page.locator('role=button')), [
        '<button>Hi</button>',
        '<button aria-pressed="true">Hello</button>',
        '<button aria-pressed="false">Bye</button>',
        '<button aria-pressed="mixed">Mixed</button>',
      ]);
    });

    test('should support expanded', () async {
      final page = t.page;
      await page.setContent('''
    <div role="treeitem">Hi</div>
    <div role="treeitem" aria-expanded="true">Hello</div>
    <div role="treeitem" aria-expanded="false">Bye</div>
  ''');
      const all = [
        '<div role="treeitem">Hi</div>',
        '<div role="treeitem" aria-expanded="true">Hello</div>',
        '<div role="treeitem" aria-expanded="false">Bye</div>',
      ];
      expect(await _outer(page.locator('role=treeitem')), all);
      expect(await _outer(page.getByRole('treeitem')), all);
      const expanded = [
        '<div role="treeitem" aria-expanded="true">Hello</div>'
      ];
      expect(await _outer(page.locator('role=treeitem[expanded]')), expanded);
      expect(
          await _outer(page.locator('role=treeitem[expanded=true]')), expanded);
      expect(
          await _outer(page.getByRole('treeitem', expanded: true)), expanded);
      const collapsed = [
        '<div role="treeitem" aria-expanded="false">Bye</div>'
      ];
      expect(await _outer(page.locator('role=treeitem[expanded=false]')),
          collapsed);
      expect(
          await _outer(page.getByRole('treeitem', expanded: false)), collapsed);
      expect(await _outer(page.locator('[role=treeitem]:not([aria-expanded])')),
          ['<div role="treeitem">Hi</div>']);
    });

    test('should support disabled', () async {
      final page = t.page;
      await page.setContent('''
    <button>Hi</button>
    <button disabled>Bye</button>
    <button aria-disabled="true">Hello</button>
    <button aria-disabled="false">Oh</button>
    <fieldset disabled>
      <button>Yay</button>
    </fieldset>
    <select>
      <optgroup disabled>
        <option>one</option>
      </optgroup>
      <optgroup>
        <option>two</option>
      </optgroup>
      <option disabled>three</option>
    </select>
  ''');
      const disabled = [
        '<button disabled="">Bye</button>',
        '<button aria-disabled="true">Hello</button>',
        '<button>Yay</button>',
      ];
      const enabled = [
        '<button>Hi</button>',
        '<button aria-disabled="false">Oh</button>',
      ];
      expect(await _outer(page.locator('role=button[disabled]')), disabled);
      expect(
          await _outer(page.locator('role=button[disabled=true]')), disabled);
      expect(await _outer(page.getByRole('button', disabled: true)), disabled);
      expect(
          await _outer(page.locator('role=button[disabled=false]')), enabled);
      expect(await _outer(page.getByRole('button', disabled: false)), enabled);
      expect(await _outer(page.getByRole('option', disabled: true)),
          ['<option>one</option>', '<option disabled="">three</option>']);
      expect(await _outer(page.getByRole('option', disabled: false)),
          ['<option>two</option>']);
      expect(await _outer(page.getByRole('option')), [
        '<option>one</option>',
        '<option>two</option>',
        '<option disabled="">three</option>',
      ]);
    });

    test('should inherit disabled from the ancestor', () async {
      final page = t.page;
      await page.setContent('''
    <span aria-disabled="true">
      <button>Click me!</button>
    </span>
  ''');
      expect(await page.locator('button').isDisabled(), true);
      await page.setContent('''
    <span aria-disabled="true">
      <h1>Heading</h1>
    </span>
  ''');
      expect(await page.locator('h1').isDisabled(), false);
    });

    test('should support disabled fieldset', () async {
      final page = t.page;
      await page.setContent('''
    <fieldset disabled>
      <input></input>
      <button data-testid="inside-fieldset-element">x</button>
      <legend>
        <button data-testid="inside-legend-element">legend</button>
      </legend>
    </fieldset>

    <fieldset disabled>
      <legend>
        <div>
          <button data-testid="nested-inside-legend-element">x</button>
        </div>
      </legend>
    </fieldset>

    <fieldset disabled>
      <div></div>
      <legend>
        <button data-testid="first-legend-element">x</button>
      </legend>
      <legend>
        <button data-testid="second-legend-element">x</button>
      </legend>
    </fieldset>

    <fieldset disabled>
      <fieldset>
        <button data-testid="deep-button">x</button>
      </fieldset>
    </fieldset>
  ''');
      expect(await page.getByTestId('inside-legend-element').isEnabled(), true);
      expect(await page.getByTestId('nested-inside-legend-element').isEnabled(),
          true);
      expect(await page.getByTestId('first-legend-element').isEnabled(), true);
      expect(
          await page.getByTestId('second-legend-element').isDisabled(), true);
      expect(await page.getByTestId('deep-button').isDisabled(), true);
    });

    test('should support level', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Hello</h1>
    <h3>Hi</h3>
    <div role="heading" aria-level="5">Bye</div>
  ''');
      expect(await _outer(page.locator('role=heading[level=1]')),
          ['<h1>Hello</h1>']);
      expect(await _outer(page.getByRole('heading', level: 1)),
          ['<h1>Hello</h1>']);
      expect(
          await _outer(page.locator('role=heading[level=3]')), ['<h3>Hi</h3>']);
      expect(
          await _outer(page.getByRole('heading', level: 3)), ['<h3>Hi</h3>']);
      expect(await _outer(page.locator('role=heading[level=5]')),
          ['<div role="heading" aria-level="5">Bye</div>']);
    });

    test('should filter hidden, unless explicitly asked for', () async {
      final page = t.page;
      await page.setContent('''
    <button>Hi</button>
    <button hidden>Hello</button>
    <button aria-hidden="true">Yay</button>
    <button aria-hidden="false">Nay</button>
    <button style="visibility:hidden">Bye</button>
    <div style="visibility:hidden">
      <button>Oh</button>
    </div>
    <div style="visibility:hidden">
      <button style="visibility:visible">Still here</button>
    </div>
    <button style="display:none">Never</button>
    <div id=host1></div>
    <div id=host2 style="display:none"></div>

    <input name="one">
    <details>
      <summary>Open form</summary>
      <label>
         Label
         <input name="two">
      </label>
    </details>

    <select>
      <option style="visibility:hidden">One</option>
      <option style="display:none">Two</option>
      <option>Three</option>
    </select>

    <script>
      function addButton(host, text) {
        const root = host.attachShadow({ mode: 'open' });
        const button = document.createElement('button');
        button.textContent = text;
        root.appendChild(button);
      }
      addButton(document.getElementById('host1'), 'Shadow1');
      addButton(document.getElementById('host2'), 'Shadow2');
    </script>
  ''');
      const visible = [
        '<button>Hi</button>',
        '<button aria-hidden="false">Nay</button>',
        '<button style="visibility:visible">Still here</button>',
        '<button>Shadow1</button>',
      ];
      const all = [
        '<button>Hi</button>',
        '<button hidden="">Hello</button>',
        '<button aria-hidden="true">Yay</button>',
        '<button aria-hidden="false">Nay</button>',
        '<button style="visibility:hidden">Bye</button>',
        '<button>Oh</button>',
        '<button style="visibility:visible">Still here</button>',
        '<button style="display:none">Never</button>',
        '<button>Shadow1</button>',
        '<button>Shadow2</button>',
      ];
      expect(await _outer(page.locator('role=button')), visible);
      expect(await _outer(page.locator('role=button[include-hidden]')), all);
      expect(
          await _outer(page.locator('role=button[include-hidden=true]')), all);
      expect(await _outer(page.locator('role=button[include-hidden=false]')),
          visible);
      expect(
          await _outer(page.locator('role=textbox')), ['<input name="one">']);
      expect(await _outer(page.locator('role=option')), [
        '<option style="visibility:hidden">One</option>',
        '<option>Three</option>',
      ]);
    });

    test('should support name', () async {
      final page = t.page;
      await page.setContent('''
    <div role="button" aria-label=" Hello "></div>
    <div role="button" aria-label="Hallo"></div>
    <div role="button" aria-label="Hello" aria-hidden="true"></div>
    <div role="button" aria-label="123" aria-hidden="true"></div>
    <div role="button" aria-label='foo"bar' aria-hidden="true"></div>
  ''');
      const hello = '<div role="button" aria-label=" Hello "></div>';
      const hallo = '<div role="button" aria-label="Hallo"></div>';
      const hiddenHello =
          '<div role="button" aria-label="Hello" aria-hidden="true"></div>';
      const hidden123 =
          '<div role="button" aria-label="123" aria-hidden="true"></div>';
      expect(await _outer(page.locator('role=button[name="Hello"]')), [hello]);
      expect(await _outer(page.locator('role=button[name=" \n Hello "]')),
          [hello]);
      expect(await _outer(page.getByRole('button', name: 'Hello')), [hello]);
      expect(await _outer(page.locator('role=button[name*="all"]')), [hallo]);
      expect(await _outer(page.locator(r'role=button[name=/^H[ae]llo$/]')),
          [hello, hallo]);
      expect(
          await _outer(page.getByRole('button', name: RegExp(r'^H[ae]llo$'))),
          [hello, hallo]);
      expect(await _outer(page.locator('role=button[name=/h.*o/i]')),
          [hello, hallo]);
      expect(
          await _outer(page.getByRole('button',
              name: RegExp('h.*o', caseSensitive: false))),
          [hello, hallo]);
      expect(
          await _outer(
              page.locator('role=button[name="Hello"][include-hidden]')),
          [hello, hiddenHello]);
      expect(
          await _outer(
              page.getByRole('button', name: 'Hello', includeHidden: true)),
          [hello, hiddenHello]);
      expect(
          await _outer(
              page.getByRole('button', name: 'hello', includeHidden: true)),
          [hello, hiddenHello]);
      expect(await _outer(page.locator('role=button[name=Hello]')), [hello]);
      expect(
          await _outer(page.locator('role=button[name=123][include-hidden]')),
          [hidden123]);
      expect(
          await _outer(
              page.getByRole('button', name: '123', includeHidden: true)),
          [hidden123]);
    });

    test('should support option name with html whitespace', () async {
      await t.page.setContent('''
    <select>
      <option value="html">&nbsp;HTML</option>
    </select>
  ''');
      await expectLocator(t.page.getByRole('option', name: 'HTML'))
          .toHaveCount(1);
    });

    test('errors', () async {
      Future<String> error(String selector) async =>
          messageOf(await catchError(() => t.$(selector)));
      expect(await error('role=[bar]'), contains('Role must not be empty'));
      expect(
          await error('role=foo[sElected]'),
          contains(
              'Unknown attribute "sElected", must be one of "checked", "description", "disabled", "expanded", "include-hidden", "level", "name", "pressed", "selected"'));
      expect(await error('role=foo[bar . qux=true]'),
          contains('Unknown attribute "bar.qux"'));
      expect(await error('role=heading[level="bar"]'),
          contains('"level" attribute must be compared to a number'));
      expect(await error('role=checkbox[checked="bar"]'),
          contains('"checked" must be one of true, false, "mixed"'));
      expect(
          await error('role=checkbox[checked~=true]'),
          contains(
              'cannot use ~= in attribute with non-string matching value'));
      expect(
          await error('role=button[level=3]'),
          contains(
              '"level" attribute is only supported for roles: "heading", "listitem", "row", "treeitem"'));
      expect(await error('role=button[name]'),
          contains('"name" attribute must have a value'));
      expect(await error('role=treeitem[expanded="none"]'),
          contains('"expanded" must be one of true, false'));
    });

    test('hidden with shadow dom slots', () async {
      final page = t.page;
      await page.setContent('''
    <div make-hidden>
      <button>hidden1</button>
    </div>
    <div make-hidden>
      <span><button>hidden2</button></v>
    </div>
    <div>
      <button>visible1</button>
    </div>
    <div>
      <span><button>visible2</button></span>
    </div>
    <script>
      for (const div of document.querySelectorAll('div')) {
        const hidden = div.hasAttribute('make-hidden');
        div.attachShadow({ mode: 'open' }).innerHTML = hidden ? 'nothing to see here' : '<slot></slot>';
      }
    </script>
  ''');
      expect(await _outer(page.locator('role=button')),
          ['<button>visible1</button>', '<button>visible2</button>']);
      expect(await _outer(page.locator('role=button[include-hidden]')), [
        '<button>hidden1</button>',
        '<button>hidden2</button>',
        '<button>visible1</button>',
        '<button>visible2</button>',
      ]);
    });

    test('should support output accessible name', () async {
      await t.page.setContent('<label>Output1<output>output</output></label>');
      await expectLocator(t.page.getByRole('status', name: 'Output1'))
          .toBeVisible();
    });

    test('should not match scope by default', () async {
      await t.page.setContent('''
    <ul>
      <li aria-label="Parent list">
        Parent list
        <ul>
          <li>child 1</li>
          <li>child 2</li>
        </ul>
      </li>
    </ul>
  ''');
      final children = t.page
          .getByRole('listitem', name: 'Parent list')
          .getByRole('listitem');
      await expectLocator(children).toHaveCount(2);
      await expectLocator(children).toHaveText(['child 1', 'child 2']);
    });
  });
}
