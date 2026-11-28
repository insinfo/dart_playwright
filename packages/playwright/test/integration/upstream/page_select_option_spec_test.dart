// Porte de tests/page/page-select-option.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
//
// As opcoes `{value, label, index}` do upstream viram mapas.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-select-option.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    Future<void> giveItAChanceToResolve() => rafraf(t.page, 5);
    Future<void> gotoSelect() =>
        page().goto('${t.server.PREFIX}/input/select.html');
    Future<dynamic> result(String key) =>
        page().evaluate('() => window["result"].$key');

    test('should select single option @smoke', () async {
      await gotoSelect();
      await main().selectOption('select', 'blue');
      expect(await result('onInput'), ['blue']);
      expect(await result('onChange'), ['blue']);
    });

    test('should select single option by value', () async {
      await gotoSelect();
      await main().selectOption('select', {'value': 'blue'});
      expect(await result('onInput'), ['blue']);
      expect(await result('onChange'), ['blue']);
    });

    test('should fall back to selecting by label', () async {
      await gotoSelect();
      await main().selectOption('select', 'Blue');
      expect(await result('onInput'), ['blue']);
      expect(await result('onChange'), ['blue']);
    });

    test('should select single option by label', () async {
      await gotoSelect();
      await main().selectOption('select', {'label': 'Indigo'});
      expect(await result('onInput'), ['indigo']);
      expect(await result('onChange'), ['indigo']);
    });

    test('should select single option by label with html whitespace', () async {
      await gotoSelect();
      await main().selectOption('select', {'label': 'HTML'});
      expect(await result('onInput'), ['html']);
      expect(await result('onChange'), ['html']);
    });

    test('should select single option by handle', () async {
      await gotoSelect();
      await main().selectOption(
          'select', await main().querySelector('[id=whiteOption]'));
      expect(await result('onInput'), ['white']);
      expect(await result('onChange'), ['white']);
    });

    test('should select single option by index', () async {
      await gotoSelect();
      await main().selectOption('select', {'index': 2});
      expect(await result('onInput'), ['brown']);
      expect(await result('onChange'), ['brown']);
    });

    test('should select single option by multiple attributes', () async {
      await gotoSelect();
      await main().selectOption('select', {'value': 'green', 'label': 'Green'});
      expect(await result('onInput'), ['green']);
      expect(await result('onChange'), ['green']);
    });

    test('should not select single option when some attributes do not match',
        () async {
      await gotoSelect();
      await main().evalOnSelector('select', '(s) => s.value = undefined');
      try {
        await main().selectOption(
            'select', {'value': 'green', 'label': 'Brown'},
            timeout: const Duration(seconds: 1));
      } catch (e) {
        expect('$e', contains('Timeout'));
      }
      expect(
          await page().evaluate('() => document.querySelector("select").value'),
          '');
    });

    test('should select only first option', () async {
      await gotoSelect();
      await main().selectOption('select', ['blue', 'green', 'red']);
      expect(await result('onInput'), ['blue']);
      expect(await result('onChange'), ['blue']);
    });

    test('should not throw when select causes navigation', () async {
      await gotoSelect();
      await main().evalOnSelector(
          'select',
          "(select) => select.addEventListener('input', () => "
              "window.location.href = '/empty.html')");
      await Future.wait([
        main().selectOption('select', 'blue'),
        page().waitForNavigation(),
      ]);
      expect(await page().url(), contains('empty.html'));
    });

    test('should select multiple options', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      await main().selectOption('select', ['blue', 'green', 'red']);
      expect(await result('onInput'), ['blue', 'green', 'red']);
      expect(await result('onChange'), ['blue', 'green', 'red']);
    });

    test('should select multiple options with attributes', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      await main().selectOption('select', [
        {'value': 'blue'},
        {'label': 'Green'},
        {'index': 4}
      ]);
      expect(await result('onInput'), ['blue', 'gray', 'green']);
      expect(await result('onChange'), ['blue', 'gray', 'green']);
    });

    test('should respect event bubbling', () async {
      await gotoSelect();
      await main().selectOption('select', 'blue');
      expect(await result('onBubblingInput'), ['blue']);
      expect(await result('onBubblingChange'), ['blue']);
    });

    test('should throw when element is not a <select>', () async {
      await gotoSelect();
      final error = await errorOf(main().selectOption('body', ''));
      expect('$error', contains('Element is not a <select> element'));
    });

    test('should return [] on no matched values', () async {
      await gotoSelect();
      expect(await main().selectOption('select', <String>[]), isEmpty);
    });

    test('should return an array of matched values', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      final result =
          await main().selectOption('select', ['blue', 'black', 'magenta']);
      expect(
          result.every((v) => ['blue', 'black', 'magenta'].contains(v)), true);
    });

    test('should return an array of one element when multiple is not set',
        () async {
      await gotoSelect();
      final result = await main()
          .selectOption('select', ['42', 'blue', 'black', 'magenta']);
      expect(result.length, 1);
    });

    test('should return [] on no values', () async {
      await gotoSelect();
      expect(await main().selectOption('select', <String>[]), isEmpty);
    });

    test('should not allow null items', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      final error = await errorOf(
          main().selectOption('select', ['blue', null, 'black', 'magenta']));
      expect('$error', contains('options[1]: expected object, got null'));
    });

    test('should unselect with null', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      final result =
          await main().selectOption('select', ['blue', 'black', 'magenta']);
      expect(
          result.every((v) => ['blue', 'black', 'magenta'].contains(v)), true);
      await main().selectOption('select', null);
      expect(
          await main().evalOnSelector(
              'select',
              '(select) => Array.from(select.options)'
                  '.every(option => !option.selected)'),
          true);
    });

    test(
        'should deselect all options when passed no values for a multiple select',
        () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      await main().selectOption('select', ['blue', 'black', 'magenta']);
      await main().selectOption('select', <String>[]);
      expect(
          await main().evalOnSelector(
              'select',
              '(select) => Array.from(select.options)'
                  '.every(option => !option.selected)'),
          true);
    });

    test(
        'should deselect all options when passed no values for a select without multiple',
        () async {
      await gotoSelect();
      await main().selectOption('select', ['blue', 'black', 'magenta']);
      await main().selectOption('select', <String>[]);
      expect(
          await main().evalOnSelector(
              'select',
              '(select) => Array.from(select.options)'
                  '.every(option => !option.selected)'),
          true);
    });

    test('should throw if passed wrong types', () async {
      await page().setContent('<select><option value="12"/></select>');
      var error = await errorOf(main().selectOption('select', 12));
      expect('$error', contains('options[0]: expected object, got number'));
      error = await errorOf(main().selectOption('select', {'value': 12}));
      expect(
          '$error', contains('options[0].value: expected string, got number'));
      error = await errorOf(main().selectOption('select', {'label': 12}));
      expect(
          '$error', contains('options[0].label: expected string, got number'));
      error = await errorOf(main().selectOption('select', {'index': '12'}));
      expect(
          '$error', contains('options[0].index: expected integer, got string'));
    });

    test('should work when re-defining top-level Event class', () async {
      await gotoSelect();
      await page().evaluate('() => window.Event = null');
      await main().selectOption('select', 'blue');
      expect(await result('onInput'), ['blue']);
      expect(await result('onChange'), ['blue']);
    });

    const addScarlet = '''(select) => {
    const option = document.createElement('option');
    option.value = 'scarlet';
    option.textContent = 'Scarlet';
    select.appendChild(option);
  }''';

    test('should wait for option to be present', () async {
      await gotoSelect();
      final selectPromise = main().selectOption('select', 'scarlet');
      var didSelect = false;
      selectPromise.then((_) => didSelect = true).ignore();
      await giveItAChanceToResolve();
      expect(didSelect, false);
      await main().evalOnSelector('select', addScarlet);
      expect(await selectPromise, ['scarlet']);
    });

    test('should wait for option index to be present', () async {
      await gotoSelect();
      final len = await main()
          .evalOnSelector('select', '(select) => select.options.length');
      final selectPromise = main().selectOption('select', {'index': len});
      var didSelect = false;
      selectPromise.then((_) => didSelect = true).ignore();
      await giveItAChanceToResolve();
      expect(didSelect, false);
      await main().evalOnSelector('select', addScarlet);
      expect(await selectPromise, ['scarlet']);
    });

    test('should wait for multiple options to be present', () async {
      await gotoSelect();
      await page().evaluate('() => window["makeMultiple"]()');
      final selectPromise = main().selectOption('select', ['green', 'scarlet']);
      var didSelect = false;
      selectPromise.then((_) => didSelect = true).ignore();
      await giveItAChanceToResolve();
      expect(didSelect, false);
      await main().evalOnSelector('select', addScarlet);
      expect(await selectPromise, ['green', 'scarlet']);
    });

    test('input event.composed should be true and cross shadow dom boundary',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(r'''<body><script>
  const div = document.createElement('div');
  const shadowRoot = div.attachShadow({mode: 'open'});
  shadowRoot.innerHTML = `<select>
    <option value="black">Black</option>
    <option value="blue">Blue</option>
  </select>`;
  document.body.appendChild(div);
</script></body>''');
      await page().locator('body').evaluate('''select => {
    window.firedBodyEvents = [];
    for (const event of ['input', 'change']) {
      select.addEventListener(event, e => {
        window.firedBodyEvents.push(e.type + ':' + e.composed);
      }, false);
    }
  }''');
      await page().locator('select').evaluate('''select => {
    window.firedEvents = [];
    for (const event of ['input', 'change']) {
      select.addEventListener(event, e => {
        window.firedEvents.push(e.type + ':' + e.composed);
      }, false);
    }
  }''');
      await main().selectOption('select', 'blue');
      expect(await page().evaluate('() => window["firedEvents"]'),
          ['input:true', 'change:false']);
      expect(await page().evaluate('() => window["firedBodyEvents"]'),
          ['input:true']);
    });

    test('should wait for select to be enabled', () async {
      await page().setContent('''
    <select disabled>
      <option>one</option>
      <option>two</option>
    </select>

    <script>
    function hydrate() {
      const select = document.querySelector('select');
      select.removeAttribute('disabled');
      select.addEventListener('change', () => {
        window['result'] = select.value;
      });
    }
    </script>
  ''');
      final selectPromise = page().locator('select').selectOption('two');
      await Future<void>.delayed(const Duration(seconds: 1));
      await page().evaluate('() => window.hydrate()');
      await selectPromise;
      expect(await page().evaluate('() => window["result"]'), 'two');
      await expectPoll(() => page().locator('select').inputValue(), 'two');
    });

    test('should wait for option to be enabled', () async {
      await page().setContent('''
    <select>
      <option>one</option>
      <option disabled id=myoption>two</option>
    </select>

    <script>
    function hydrate() {
      const option = document.querySelector('#myoption');
      option.removeAttribute('disabled');
      const select = document.querySelector('select');
      select.addEventListener('change', () => {
        window['result'] = select.value;
      });
    }
    </script>
  ''');
      final error = await errorOf(page()
          .locator('select')
          .selectOption('two', timeout: const Duration(seconds: 1)));
      expect('$error', contains('option being selected is not enabled'));

      final selectPromise = page().locator('select').selectOption('two');
      await Future<void>.delayed(const Duration(seconds: 1));
      await page().evaluate('() => window.hydrate()');
      await selectPromise;
      expect(await page().evaluate('() => window["result"]'), 'two');
      await expectPoll(() => page().locator('select').inputValue(), 'two');
    });

    test('should wait for optgroup to be enabled', () async {
      await page().setContent('''
    <select>
      <option>one</option>
      <optgroup label="Group" disabled id=mygroup>
        <option>two</option>
      </optgroup>
    </select>

    <script>
    function hydrate() {
      const group = document.querySelector('#mygroup');
      group.removeAttribute('disabled');
      const select = document.querySelector('select');
      select.addEventListener('change', () => {
        window['result'] = select.value;
      });
    }
    </script>
  ''');
      final error = await errorOf(page()
          .locator('select')
          .selectOption('two', timeout: const Duration(seconds: 1)));
      expect('$error', contains('option being selected is not enabled'));

      final selectPromise = page().locator('select').selectOption('two');
      await Future<void>.delayed(const Duration(seconds: 1));
      await page().evaluate('() => window.hydrate()');
      await selectPromise;
      expect(await page().evaluate('() => window["result"]'), 'two');
      await expectPoll(() => page().locator('select').inputValue(), 'two');
    });

    test('should wait for select to be swapped', () async {
      await page().setContent('''
    <select disabled>
      <option>one</option>
      <option>two</option>
    </select>

    <script>
    function hydrate() {
      const select = document.querySelector('select');
      select.remove();

      const newSelect = document.createElement('select');
      const option1 = document.createElement('option');
      option1.textContent = 'one';
      newSelect.appendChild(option1);
      const option2 = document.createElement('option');
      option2.textContent = 'two';
      newSelect.appendChild(option2);

      document.body.appendChild(newSelect);

      newSelect.addEventListener('change', () => {
        window['result'] = newSelect.value;
      });
    }
    </script>
  ''');
      final selectPromise = page().locator('select').selectOption('two');
      await Future<void>.delayed(const Duration(seconds: 1));
      await page().evaluate('() => window.hydrate()');
      await selectPromise;
      await expectPoll(() => page().locator('select').inputValue(), 'two');
      expect(await page().evaluate('() => window["result"]'), 'two');
    });
  });
}
