// Porte de tests/page/elementhandle-convenience.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-convenience.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    Future<ElementHandle> $(String selector) async =>
        (await main().querySelector(selector))!;

    test('should have a nice preview', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      final outer = await $('#outer');
      final inner = await $('#inner');
      final check = await $('#check');
      final text = await inner.evaluateHandle('(e) => e.firstChild');
      // Give them a chance to calculate the preview.
      await page().evaluate('() => 1');
      expect('$outer', 'JSHandle@<div id="outer" name="value">…</div>');
      expect('$inner', 'JSHandle@<div id="inner">Text,↵more text</div>');
      expect('$text', 'JSHandle@#text=Text,↵more text');
      expect('$check',
          'JSHandle@<input checked id="check" foo="bar"" type="checkbox"/>');
    });

    test('should have a nice preview for non-ascii attributes/children',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<div title="${'😛' * 100}">${'😛' * 100}');
      final handle = await $('div');
      await expectPoll(() async => '$handle',
          'JSHandle@<div title="${'😛' * 100}">${'😛' * 49}…</div>');
    });

    test('getAttribute should work', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      final handle = await $('#outer');
      expect(await handle.getAttribute('name'), 'value');
      expect(await handle.getAttribute('foo'), isNull);
      expect(await main().getAttribute('#outer', 'name'), 'value');
      expect(await main().getAttribute('#outer', 'foo'), isNull);
    });

    test('inputValue should work', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      await main().selectOption('#select', 'foo');
      expect(await main().inputValue('#select'), 'foo');
      await page().fill('#textarea', 'text value');
      expect(await main().inputValue('#textarea'), 'text value');
      await page().fill('#input', 'input value');
      expect(await main().inputValue('#input'), 'input value');
      final handle = await $('#input');
      expect(await handle.inputValue(), 'input value');
      expect('${await errorOf(main().inputValue('#inner'))}',
          contains('Node is not an <input>, <textarea> or <select> element'));
      final handle2 = await $('#inner');
      expect('${await errorOf(handle2.inputValue())}',
          contains('Node is not an <input>, <textarea> or <select> element'));
    });

    test('innerHTML should work', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      final handle = await $('#outer');
      expect(
          await handle.innerHTML(), '<div id="inner">Text,\nmore text</div>');
      expect(await main().innerHTML('#outer'),
          '<div id="inner">Text,\nmore text</div>');
    });

    test('innerText should work', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      final handle = await $('#inner');
      expect(await handle.innerText(), 'Text, more text');
      expect(await main().innerText('#inner'), 'Text, more text');
    });

    test('innerText should throw', () async {
      await page().setContent('<svg>text</svg>');
      final error1 = await errorOf(main().innerText('svg'));
      expect('$error1', contains('Node is not an HTMLElement'));
      final handle = await $('svg');
      final error2 = await errorOf(handle.innerText());
      expect('$error2', contains('Node is not an HTMLElement'));
    });

    test('textContent should work', () async {
      await page().goto('${t.server.PREFIX}/dom.html');
      final handle = await $('#inner');
      expect(await handle.textContent(), 'Text,\nmore text');
      expect(await main().textContent('#inner'), 'Text,\nmore text');
    });

    test('textContent should work on ShadowRoot', () async {
      await page().setContent('''
    <div></div>
    <script>
      document.querySelector('div').attachShadow({ mode: 'open' }).innerHTML = '<div>hello</div>';
    </script>
  ''');
      final div = await $('div');
      final root =
          await div.evaluateHandle('(div) => div.shadowRoot') as ElementHandle;
      expect(await root.textContent(), 'hello');
      // We do not match ShadowRoot as ":scope".
      expect(await root.querySelectorAll(':scope div'), isEmpty);
    });

    test('isVisible and isHidden should work', () async {
      await page().setContent('<div>Hi</div><span></span>');
      final div = await $('div');
      expect(await div.isVisible(), true);
      expect(await div.isHidden(), false);
      expect(await main().isVisible('div'), true);
      expect(await main().isHidden('div'), false);
      final span = await $('span');
      expect(await span.isVisible(), false);
      expect(await span.isHidden(), true);
      expect(await main().isVisible('span'), false);
      expect(await main().isHidden('span'), true);
      expect(await main().isVisible('no-such-element'), false);
      expect(await main().isHidden('no-such-element'), true);
    });

    test('isVisible should not throw when the DOM element is not connected',
        () async {
      await page().setContent('<div id="root"></div>');
      await page().evaluate('''() => {
    function insert() {
      document.getElementById('root').innerHTML = '<div id="problem">Problem</div>';
      window.requestAnimationFrame(remove);
    }
    function remove() {
      const node = document.getElementById('problem');
      node?.parentNode?.removeChild(node);
      window.requestAnimationFrame(insert);
    }
    window.requestAnimationFrame(insert);
  }''');
      for (var i = 0; i < 10; i++) {
        await main().isVisible('#problem');
      }
    });

    test('isEnabled and isDisabled should work', () async {
      await page().setContent('''
    <button disabled>button1</button>
    <button>button2</button>
    <div>div</div>
  ''');
      final div = await $('div');
      expect(await div.isEnabled(), true);
      expect(await div.isDisabled(), false);
      expect(await main().isEnabled('div'), true);
      expect(await main().isDisabled('div'), false);
      final button1 = await $(':text("button1")');
      expect(await button1.isEnabled(), false);
      expect(await button1.isDisabled(), true);
      expect(await main().isEnabled(':text("button1")'), false);
      expect(await main().isDisabled(':text("button1")'), true);
      final button2 = await $(':text("button2")');
      expect(await button2.isEnabled(), true);
      expect(await button2.isDisabled(), false);
      expect(await main().isEnabled(':text("button2")'), true);
      expect(await main().isDisabled(':text("button2")'), false);
    });

    test(
        'isEnabled and isDisabled should work with <select/> option/optgroup correctly',
        () async {
      await page().setContent('''
    <select name="select">
      <option id="enabled1" value="1">Enabled</option>
      <option id="disabled1" value="2" disabled>Disabled</option>
      <optgroup label="Foo1">
        <option value="mercedes">Mercedes</option>
      </optgroup>
      <optgroup label="Foo2" disabled>
        <option value="mercedes">Mercedes</option>
      </optgroup>
    </select>
  ''');
      expect(await (await $('#enabled1')).isEnabled(), true);
      expect(await (await $('#enabled1')).isDisabled(), false);
      expect(await (await $('#disabled1')).isEnabled(), false);
      expect(await (await $('#disabled1')).isDisabled(), true);
      expect(await (await $('optgroup >> nth=0')).isEnabled(), true);
      expect(await (await $('optgroup >> nth=0')).isDisabled(), false);
      expect(await (await $('optgroup >> nth=1')).isEnabled(), false);
      expect(await (await $('optgroup >> nth=1')).isDisabled(), true);
    });

    test('isEditable should work', () async {
      await page().setContent(
          '<input id=input1 disabled><textarea></textarea><input id=input2>');
      await main().evalOnSelector('textarea', '(t) => t.readOnly = true');
      final input1 = await $('#input1');
      expect(await input1.isEditable(), false);
      expect(await main().isEditable('#input1'), false);
      final input2 = await $('#input2');
      expect(await input2.isEditable(), true);
      expect(await main().isEditable('#input2'), true);
      final textarea = await $('textarea');
      expect(await textarea.isEditable(), false);
      expect(await main().isEditable('textarea'), false);
    });

    test('isChecked should work', () async {
      await page().setContent(
          "<input type='checkbox' checked><div>Not a checkbox</div>");
      final handle = await $('input');
      expect(await handle.isChecked(), true);
      expect(await main().isChecked('input'), true);
      await handle.evaluate('(input) => input.checked = false');
      expect(await handle.isChecked(), false);
      expect(await main().isChecked('input'), false);
      final error = await errorOf(main().isChecked('div'));
      expect('$error', contains('Not a checkbox or radio button'));
    });
  });
}
