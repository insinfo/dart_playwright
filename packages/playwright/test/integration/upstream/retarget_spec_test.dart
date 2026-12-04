// Porte de tests/page/retarget.spec.ts.
//
// Os `it.step` do upstream viram um laco com o nome do passo no `reason` dos
// `expect`; os `expect(locator).toX()` sao os `expectLocator` de
// package:playwright_test.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

typedef _Options = ({bool disabled, bool hidden, bool readonly});

const _none = (disabled: false, hidden: false, readonly: false);
const _disabled = (disabled: true, hidden: false, readonly: false);
const _hidden = (disabled: false, hidden: true, readonly: false);
const _readonly = (disabled: false, hidden: false, readonly: true);

String _optionsToAttributes(_Options options) =>
    ' ${options.disabled ? 'disabled' : ''} ${options.hidden ? 'hidden' : ''} '
    '${options.readonly ? 'readonly' : ''} ';
String _domInLabel(String dom, [_Options options = _none]) =>
    '<label ${_optionsToAttributes(options)}>Text $dom</label>';
String _domLabelFor(String dom, [_Options options = _none]) =>
    '<label ${_optionsToAttributes(options)} for="target"><h1>Text</h1></label>$dom';
String _domStandalone(String dom) => dom;
String _domInButton(String dom, [_Options options = _none]) =>
    '<button ${_optionsToAttributes(options)}>Button $dom</button>';
String _domInLink(String dom, [_Options options = _none]) =>
    '<button ${_optionsToAttributes(options)}>Button $dom</button>';

void main() {
  pageSpecs('retarget.spec.ts', (t) {
    Future<void> giveItAChanceToResolve(Page page) => rafraf(page, 5);

    test(
        'element state checks should work as expected for label with zero-sized input',
        () async {
      await t.page.setContent('''
    <label>
      Click me
      <input disabled style="width:0;height:0;padding:0;margin:0;border:0;">
    </label>
  ''');
      // Visible checks the label.
      expect(await t.page.isVisible('text=Click me'), true);
      expect(await t.page.isHidden('text=Click me'), false);

      // Enabled checks the input.
      expect(await t.page.isEnabled('text=Click me'), false);
      expect(await t.page.isDisabled('text=Click me'), true);
    });

    test('should wait for enclosing disabled button', () async {
      await t.page.setContent('<button><span>Target</span></button>');
      final span = (await t.page.querySelector('text=Target'))!;
      var done = false;
      final promise =
          span.waitForElementState('disabled').then((_) => done = true);
      await giveItAChanceToResolve(t.page);
      expect(done, false);
      await span.evaluate('span => span.parentElement.disabled = true');
      await promise;
    });

    test('should wait for enclosing button with a disabled fieldset', () async {
      await t.page.setContent(
          '<fieldset disabled=true><button><span>Target</span></button></div>');
      final span = (await t.page.querySelector('text=Target'))!;
      var done = false;
      final promise =
          span.waitForElementState('enabled').then((_) => done = true);
      await giveItAChanceToResolve(t.page);
      expect(done, false);
      await span.evaluate(
          'span => span.parentElement.parentElement.disabled = false');
      await promise;
    });

    test('should wait for enclosing enabled button', () async {
      await t.page.setContent('<button disabled><span>Target</span></button>');
      final span = (await t.page.querySelector('text=Target'))!;
      var done = false;
      final promise =
          span.waitForElementState('enabled').then((_) => done = true);
      await giveItAChanceToResolve(t.page);
      expect(done, false);
      await span.evaluate('span => span.parentElement.disabled = false');
      await promise;
    });

    test('should check the box outside shadow dom label', () async {
      await t.page.setContent('<div></div>');
      await t.page.evalOnSelector('div', '''div => {
        const root = div.attachShadow({ mode: 'open' });
        const label = document.createElement('label');
        label.setAttribute('for', 'target');
        label.textContent = 'Click me';
        root.appendChild(label);
        const input = document.createElement('input');
        input.setAttribute('type', 'checkbox');
        input.setAttribute('id', 'target');
        root.appendChild(input);
      }''');
      await t.page.check('label');
      expect(
          await t.page.evalOnSelector('input', 'input => input.checked'), true);
    });

    test('setInputFiles should work with label', () async {
      await t.page.setContent(
          '<label for=target>Choose a file</label><input id=target type=file>');
      await t.page.setInputFiles(
          'text=Choose a file', t.server.asset('file-to-upload.txt'));
      expect(
          await t.page.evalOnSelector('input', 'input => input.files.length'),
          1);
      expect(
          await t.page
              .evalOnSelector('input', 'input => input.files?.[0].name'),
          'file-to-upload.txt');
    });

    test('enabled/disabled retargeting', () async {
      final cases = [
        (
          dom: _domInLabel('<input id=target>'),
          enabled: true,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<input id=target>'),
          enabled: true,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<input id=target>'),
          enabled: true,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target>'),
          enabled: true,
          locator: 'input'
        ),
        (dom: _domInLink('<input id=target>'), enabled: true, locator: 'input'),
        (
          dom: _domInButton('<input id=target>', _disabled),
          enabled: true,
          locator: 'input'
        ),
        (
          dom: _domInLabel(
              '<li role=menuitem id=target aria-disabled=false></li>'),
          enabled: true,
          locator: 'li'
        ),
        (
          dom: _domInLabel('<input id=target disabled>'),
          enabled: false,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<input id=target disabled>'),
          enabled: false,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<input id=target disabled>'),
          enabled: false,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target disabled>'),
          enabled: false,
          locator: 'input'
        ),
        (
          dom: _domInLink('<input id=target disabled>'),
          enabled: false,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target disabled>', _disabled),
          enabled: false,
          locator: 'input'
        ),
        (
          dom: _domInLabel(
              '<li role=menuitem id=target aria-disabled=true></li>'),
          enabled: false,
          locator: 'li'
        ),
      ];
      for (final (:dom, :enabled, :locator) in cases) {
        final step = '"$locator" in "$dom" should be enabled=$enabled';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;
        expect(await target.isEnabled(), enabled, reason: step);
        expect(await target.isDisabled(), !enabled, reason: step);
        if (enabled) {
          await expectLocator(target).toBeEnabled();
          await expectLocator(target).not.toBeDisabled();
          await handle.waitForElementState('enabled');
        } else {
          await expectLocator(target).not.toBeEnabled();
          await expectLocator(target).toBeDisabled();
          await handle.waitForElementState('disabled');
        }
      }
    });

    test('visible/hidden retargeting', () async {
      final cases = [
        (
          dom: _domInLabel('<span id=target>content</span>'),
          visible: true,
          locator: 'label'
        ),
        (
          dom: _domInLabel('<span id=target hidden>content</span>'),
          visible: true,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<span id=target>content</span>'),
          visible: true,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<span id=target hidden>content</span>'),
          visible: true,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<span id=target>content</span>'),
          visible: true,
          locator: 'span'
        ),
        (
          dom: _domInButton('<span id=target>content</span>'),
          visible: true,
          locator: 'span'
        ),
        (
          dom: _domInLink('<span id=target>content</span>'),
          visible: true,
          locator: 'span'
        ),
        (
          dom: _domInLabel('<span id=target>content</span>', _hidden),
          visible: false,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<span id=target>content</span>', _hidden),
          visible: false,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<span id=target hidden>content</span>'),
          visible: false,
          locator: 'span'
        ),
        (
          dom: _domInButton('<span id=target hidden>content</span>'),
          visible: false,
          locator: 'span'
        ),
        (
          dom: _domInButton('<span id=target>content</span>', _hidden),
          visible: false,
          locator: 'span'
        ),
        (
          dom: _domInLink('<span id=target hidden>content</span>'),
          visible: false,
          locator: 'span'
        ),
        (
          dom: _domInLink('<span id=target>content</span>', _hidden),
          visible: false,
          locator: 'span'
        ),
      ];
      for (final (:dom, :visible, :locator) in cases) {
        final step = '"$locator" in "$dom" should be visible=$visible';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;
        expect(await target.isVisible(), visible, reason: step);
        expect(await target.isHidden(), !visible, reason: step);
        if (visible) {
          await expectLocator(target).toBeVisible();
          await expectLocator(target).not.toBeHidden();
          await handle.waitForElementState('visible');
        } else {
          await expectLocator(target).not.toBeVisible();
          await expectLocator(target).toBeHidden();
          await handle.waitForElementState('hidden');
        }
      }
    });

    test('editable retargeting', () async {
      final cases = [
        (
          dom: _domInLabel('<input id=target>'),
          editable: true,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<input id=target>'),
          editable: true,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<input id=target>'),
          editable: true,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target>'),
          editable: true,
          locator: 'input'
        ),
        (
          dom: _domInLink('<input id=target>'),
          editable: true,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target>', _readonly),
          editable: true,
          locator: 'input'
        ),
        (
          dom: _domInLabel('<input id=target readonly>'),
          editable: false,
          locator: 'label'
        ),
        (
          dom: _domLabelFor('<input id=target readonly>'),
          editable: false,
          locator: 'label'
        ),
        (
          dom: _domStandalone('<input id=target readonly>'),
          editable: false,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target readonly>'),
          editable: false,
          locator: 'input'
        ),
        (
          dom: _domInLink('<input id=target readonly>'),
          editable: false,
          locator: 'input'
        ),
        (
          dom: _domInButton('<input id=target readonly>', _readonly),
          editable: false,
          locator: 'input'
        ),
      ];
      for (final (:dom, :editable, :locator) in cases) {
        final step = '"$locator" in "$dom" should be editable=$editable';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;
        expect(await target.isEditable(), editable, reason: step);
        if (editable) {
          await expectLocator(target).toBeEditable();
          await handle.waitForElementState('editable');
        } else {
          await expectLocator(target).not.toBeEditable();
        }
      }
    });

    test('input value retargeting', () async {
      final cases = [
        (dom: _domInLabel('<input id=target>'), locator: 'label'),
        (dom: _domLabelFor('<input id=target>'), locator: 'label'),
        (dom: _domStandalone('<input id=target>'), locator: 'input'),
        (dom: _domInButton('<input id=target>'), locator: 'input'),
        (dom: _domInLink('<input id=target>'), locator: 'input'),
        (dom: _domInButton('<input id=target>'), locator: 'input'),
      ];
      for (final (:dom, :locator) in cases) {
        final step = '"$locator" in "$dom" input value';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;

        expect(await target.inputValue(), '', reason: step);
        expect(await handle.inputValue(), '', reason: step);
        await expectLocator(target).toHaveValue('');

        await target.fill('foo');
        expect(await target.inputValue(), 'foo', reason: step);
        expect(await handle.inputValue(), 'foo', reason: step);
        await expectLocator(target).toHaveValue('foo');

        await t.page.evalOnSelector('#target', "input => input.value = 'bar'");
        expect(await target.inputValue(), 'bar', reason: step);
        expect(await handle.inputValue(), 'bar', reason: step);
        await expectLocator(target).toHaveValue('bar');

        await target.selectText();
        expect(await t.page.evaluate('() => window.getSelection().toString()'),
            'bar',
            reason: step);
      }
    });

    test('selection retargeting', () async {
      final cases = [
        (
          dom: _domStandalone('<div contenteditable id=target>content</div>'),
          locator: 'div'
        ),
        (
          dom: _domInButton('<div contenteditable id=target>content</div>'),
          locator: 'div'
        ),
        (
          dom: _domInLink('<div contenteditable id=target>content</div>'),
          locator: 'div'
        ),
        (
          dom: _domInButton('<div contenteditable id=target>content</div>'),
          locator: 'div'
        ),
      ];
      for (final (:dom, :locator) in cases) {
        final step = '"$locator" in "$dom" text selection';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;

        expect(await target.isEditable(), true, reason: step);
        expect(await handle.isEditable(), true, reason: step);
        await expectLocator(t.page.locator('#target')).toHaveText('content');

        await target.fill('foo');
        await expectLocator(t.page.locator('#target')).toHaveText('foo');

        await target.selectText();
        expect(await t.page.evaluate('() => window.getSelection().toString()'),
            'foo',
            reason: step);
      }
    });

    test('select options retargeting', () async {
      const select =
          '<select id=target multiple><option value=dog selected>Dog</option><option value=cat>Cat</option></select>';
      final cases = [
        (dom: _domInLabel(select), locator: 'label'),
        (dom: _domLabelFor(select), locator: 'label'),
        (dom: _domStandalone(select), locator: 'select'),
        (dom: _domInButton(select), locator: 'select'),
        (dom: _domInLink(select), locator: 'select'),
        (dom: _domInButton(select), locator: 'select'),
      ];
      for (final (:dom, :locator) in cases) {
        final step = '"$locator" in "$dom" select option';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        final handle = (await t.page.querySelector(locator))!;

        expect(await target.inputValue(), 'dog', reason: step);
        expect(await handle.inputValue(), 'dog', reason: step);
        await expectLocator(target).toHaveValue('dog');
        await expectLocator(target).toHaveValues(['dog']);

        await target.selectOption('cat');
        expect(await target.inputValue(), 'cat', reason: step);
        expect(await handle.inputValue(), 'cat', reason: step);
        await expectLocator(target).toHaveValue('cat');
        await expectLocator(target).toHaveValues(['cat']);
      }
    });

    test('direct actions retargeting', () async {
      final cases = [
        (
          dom: _domInLabel('<div>content</div><input id=target value=oh>'),
          locator: 'div'
        ),
        (
          dom: _domLabelFor('<div>content</div><input id=target value=oh>'),
          locator: 'div'
        ),
        (dom: _domStandalone('<div>content</div>'), locator: 'div'),
        (dom: _domInButton('<div>content</div>'), locator: 'div'),
        (dom: _domInLink('<div>content</div>'), locator: 'div'),
        (dom: _domInButton('<div>content</div>'), locator: 'div'),
      ];
      for (final (:dom, :locator) in cases) {
        final step = '"$locator" in "$dom" direct actions';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);

        expect(await target.innerText(), 'content', reason: step);
        expect(await target.textContent(), 'content', reason: step);
        await expectLocator(target).toHaveText('content');
        await expectLocator(target).toContainText('content');
        await expectLocator(target).not.toBeFocused();
        await expectLocator(target).toHaveCount(1);

        await t.page.evalOnSelector('div', "div => div.foo = 'bar'");
        await expectLocator(target).toHaveJSProperty('foo', 'bar');

        await t.page.evalOnSelector('div', "div => div.classList.add('cls')");
        await expectLocator(target).toHaveClass('cls');

        await t.page.evalOnSelector('div', "div => div.id = 'myid'");
        await expectLocator(target).toHaveId('myid');
        await expectLocator(target).toHaveAttribute('id', 'myid');
        expect(await target.getAttribute('id'), 'myid', reason: step);
      }
    });

    test('check retargeting', () async {
      final cases = [
        (dom: _domInLabel('<input type=checkbox id=target>'), locator: 'label'),
        (
          dom: _domLabelFor('<input type=checkbox id=target>'),
          locator: 'label'
        ),
        (
          dom: _domStandalone('<input type=checkbox id=target>'),
          locator: 'input'
        ),
        (
          dom: _domInButton('<input type=checkbox id=target>'),
          locator: 'input'
        ),
        (dom: _domInLink('<input type=checkbox id=target>'), locator: 'input'),
        (
          dom: _domInButton('<input type=checkbox id=target>'),
          locator: 'input'
        ),
      ];
      for (final (:dom, :locator) in cases) {
        final step = '"$locator" in "$dom" check';
        await t.page.setContent(dom);
        final target = t.page.locator(locator);
        expect(await target.isChecked(), false, reason: step);
        await expectLocator(target).not.toBeChecked();
        await expectLocator(target).toBeChecked(checked: false);

        await t.page.evalOnSelector('input', 'input => input.checked = true');
        expect(await target.isChecked(), true, reason: step);
        await expectLocator(target).toBeChecked();
        await expectLocator(target).toBeChecked(checked: true);

        await target.uncheck();
        expect(await t.page.evalOnSelector('input', 'input => input.checked'),
            false,
            reason: step);

        await target.check();
        expect(await t.page.evalOnSelector('input', 'input => input.checked'),
            true,
            reason: step);

        await target.setChecked(false);
        expect(await t.page.evalOnSelector('input', 'input => input.checked'),
            false,
            reason: step);
      }
    });

    test('should not retarget anchor into parent label', () async {
      await t.page.setContent('''
    <label disabled>Text<a href='#' onclick='window.__clicked=1'>Target</a></label>
  ''');
      await t.page.locator('a').click();
      expect(await t.page.evaluate('window.__clicked'), 1);

      await t.page.setContent('''
    <input type="radio" id="input-id" checked disabled />
    <label for="input-id">Text<a href='#' onclick='window.__clicked=2'>Target</a></label>
  ''');
      await t.page.locator('a').click();
      expect(await t.page.evaluate('window.__clicked'), 2);
    });
  });
}
