// Porte de tests/page/page-fill.spec.ts.
//
// `page.$eval(sel, fn, arg)` vira `mainFrame().evalOnSelector(sel, fn)` com o
// argumento embutido no texto (o porte nao passa argumentos a evaluate).
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-fill.spec.ts', (t) {
    Page page() => t.page;
    Future<dynamic> evalOn(String selector, String fn) =>
        t.page.mainFrame().evalOnSelector(selector, fn);
    Future<void> giveItAChanceToFill() => rafraf(t.page, 5);

    test('should fill textarea @smoke', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().fill('textarea', 'some value');
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should fill input', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().fill('input', 'some value');
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should throw on unsupported inputs', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      for (final type in [
        'button',
        'checkbox',
        'file',
        'image',
        'radio',
        'reset',
        'submit'
      ]) {
        await evalOn('input',
            '(input) => input.setAttribute("type", ${jsonEncode(type)})');
        final error = await errorOf(page().fill('input', ''));
        expect('$error', contains('Input of type "$type" cannot be filled'));
      }
    });

    test('should fill different input types', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      for (final type in [
        'password',
        'search',
        'tel',
        'text',
        'url',
        'invalid-type'
      ]) {
        await evalOn('input',
            '(input) => input.setAttribute("type", ${jsonEncode(type)})');
        await page().fill('input', 'text $type');
        expect(await page().evaluate('() => window["result"]'), 'text $type');
      }
    });

    test('should fill range input', () async {
      await page().setContent('<input type=range min=0 max=100 value=50>');
      await page().fill('input', '42');
      expect(await evalOn('input', '(input) => input.value'), '42');
    });

    test('should throw on incorrect range value', () async {
      await page().setContent('<input type=range min=0 max=100 value=50>');
      final error1 = await errorOf(page().fill('input', 'foo'));
      expect('$error1', contains('Malformed value'));
      final error2 = await errorOf(page().fill('input', '200'));
      expect('$error2', contains('Malformed value'));
      final error3 = await errorOf(page().fill('input', '15.43'));
      expect('$error3', contains('Malformed value'));
    });

    test('should fill color input', () async {
      await page().setContent('<input type=color value="#e66465">');
      await page().fill('input', '#aaaaaa');
      expect(await evalOn('input', '(input) => input.value'), '#aaaaaa');
    });

    test('should fill color input case insensitive', () async {
      await page().setContent('<input type=color value="#e66465">');
      await page().fill('input', '#AbCd00');
      if (t.isWebKit && t.isWindows) {
        expect(await evalOn('input', '(input) => input.value'), '#AbCd00');
      } else {
        expect(await evalOn('input', '(input) => input.value'), '#abcd00');
      }
    });

    test('should throw on incorrect color value', () async {
      await page().setContent('<input type=color value="#e66465">');
      final error1 = await errorOf(page().fill('input', 'badvalue'));
      expect('$error1', contains('Malformed value'));
    },
        skip: t.isWebKit && t.isWindows
            ? 'WebKit win does not support color inputs'
            : null);

    test('should fill date input after clicking', () async {
      await page().setContent('<input type=date>');
      await page().click('input');
      await page().fill('input', '2020-03-02');
      expect(await evalOn('input', '(input) => input.value'), '2020-03-02');
    });

    const composedCases = {
      'color': '#aaaaaa',
      'date': '2020-03-02',
      'time': '13:15',
      'datetime-local': '2020-03-02T13:15:30',
      'month': '2020-03',
      'range': '42',
      'week': '2020-W50',
    };
    for (final MapEntry(key: type, :value) in composedCases.entries) {
      test(
          'input event.composed should be true and cross shadow dom boundary - $type',
          () async {
        await page().goto(t.server.EMPTY_PAGE);
        await page().setContent('''<body><script>
    const div = document.createElement('div');
    const shadowRoot = div.attachShadow({mode: 'open'});
    shadowRoot.innerHTML = '<input type=$type></input>';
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
        await page().locator('input').evaluate('''select => {
      window.firedEvents = [];
      for (const event of ['input', 'change']) {
        select.addEventListener(event, e => {
          window.firedEvents.push(e.type + ':' + e.composed);
        }, false);
      }
    }''');
        await page().locator('input').fill(value);
        expect(await page().evaluate('() => window["firedEvents"]'),
            ['input:true', 'change:false']);
        expect(await page().evaluate('() => window["firedBodyEvents"]'),
            ['input:true']);
      },
          skip: (!t.isChromium && ['month', 'week'].contains(type)) ||
                  (t.isWebKit &&
                      t.isWindows &&
                      ['color', 'date', 'time', 'datetime-local']
                          .contains(type))
              ? 'Some browser/platforms do not implement certain input types'
              : null);
    }

    test('should throw on incorrect date', () async {
      await page().setContent('<input type=date>');
      final error = await errorOf(page().fill('input', '2020-13-05'));
      expect('$error', contains('Malformed value'));
    }, skip: t.isWebKit ? 'WebKit does not support date inputs' : null);

    test('should fill time input', () async {
      await page().setContent('<input type=time>');
      await page().fill('input', '13:15');
      expect(await evalOn('input', '(input) => input.value'), '13:15');
    });

    test('should fill month input', () async {
      await page().setContent('<input type=month>');
      await page().fill('input', '2020-07');
      expect(await evalOn('input', '(input) => input.value'), '2020-07');
    });

    test('should throw on incorrect month', () async {
      await page().setContent('<input type=month>');
      final error = await errorOf(page().fill('input', '2020-13'));
      expect('$error', contains('Malformed value'));
    }, skip: !t.isChromium ? 'Only Chromium supports month inputs' : null);

    test('should fill week input', () async {
      await page().setContent('<input type=week>');
      await page().fill('input', '2020-W50');
      expect(await evalOn('input', '(input) => input.value'), '2020-W50');
    });

    test('should throw on incorrect week', () async {
      await page().setContent('<input type=week>');
      final error = await errorOf(page().fill('input', '2020-123'));
      expect('$error', contains('Malformed value'));
    }, skip: !t.isChromium ? 'Only Chromium supports week inputs' : null);

    test('should throw on incorrect time', () async {
      await page().setContent('<input type=time>');
      final error = await errorOf(page().fill('input', '25:05'));
      expect('$error', contains('Malformed value'));
    }, skip: t.isWebKit ? 'WebKit does not support time inputs' : null);

    test('should fill datetime-local input', () async {
      await page().setContent('<input type=datetime-local>');
      await page().fill('input', '2020-03-02T05:15');
      expect(
          await evalOn('input', '(input) => input.value'), '2020-03-02T05:15');
    });

    test('should throw on incorrect datetime-local', () async {
      await page().setContent('<input type=datetime-local>');
      final error = await errorOf(page().fill('input', 'abc'));
      expect('$error', contains('Malformed value'));
    },
        skip: !t.isChromium
            ? 'Only Chromium supports datetime-local inputs'
            : null);

    test('should fill contenteditable', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().fill('div[contenteditable]', 'some value');
      expect(await evalOn('div[contenteditable]', '(div) => div.textContent'),
          'some value');
    });

    test('should fill contenteditable with new lines', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<div contenteditable="true"></div>');
      await page().locator('div[contenteditable]').fill('John\nDoe');
      expect(await page().locator('div[contenteditable]').innerText(),
          'John\nDoe');
    },
        skip: t.isFirefox
            ? 'fixme: Firefox does not handle new lines in contenteditable'
            : null);

    test(
        'should not double-fill in contenteditable with beforeinput handler in Firefox',
        () async {
      await page().setContent('''
    <div id="editor" contenteditable="true"></div>
    <script>
      const editor = document.getElementById('editor');
      editor.addEventListener('beforeinput', (event) => {
        event.preventDefault();
        editor.textContent = event.data;
      });
    </script>
  ''');
      final locator = page().locator('#editor');
      const testValue = 'Playwright';
      await locator.fill(testValue);
      await expectPoll(() => locator.textContent(), testValue);
    },
        skip: t.isFirefox
            ? 'fixme: https://github.com/microsoft/playwright/issues/36715'
            : null);

    test('should fill elements with existing value and selection', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');

      await evalOn('input', "(input) => input.value = 'value one'");
      await page().fill('input', 'another value');
      expect(await page().evaluate('() => window["result"]'), 'another value');

      await evalOn('input', '''(input) => {
    input.selectionStart = 1;
    input.selectionEnd = 2;
  }''');
      await page().fill('input', 'maybe this one');
      expect(await page().evaluate('() => window["result"]'), 'maybe this one');

      await evalOn('div[contenteditable]', '''(div) => {
    div.innerHTML = 'some text <span>some more text<span> and even more text';
    const range = document.createRange();
    range.selectNodeContents(div.querySelector('span'));
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }''');
      await page().fill('div[contenteditable]', 'replace with this');
      expect(await evalOn('div[contenteditable]', '(div) => div.textContent'),
          'replace with this');
    });

    test(
        'should throw nice error without injected script stack when element is not an <input>',
        () async {
      await page().setContent('<select><option>value1</option></select>');
      final error = await errorOf(page().fill('select', ''));
      expect(
          '$error',
          contains('Error: Element is not an <input>, <textarea> or '
              '[contenteditable] element'));
    });

    test('should throw if passed a non-string value', () {},
        skip: 'Dart e tipado: fill(String) nao aceita numero');

    test('should retry on disabled element', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await evalOn('input', '(i) => i.disabled = true');
      var done = false;
      final promise =
          page().fill('input', 'some value').then((_) => done = true);
      await giveItAChanceToFill();
      expect(done, isFalse);
      expect(await page().evaluate('() => window["result"]'), '');

      await evalOn('input', '(i) => i.disabled = false');
      await promise;
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should retry on readonly element', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await evalOn('textarea', '(i) => i.readOnly = true');
      var done = false;
      final promise =
          page().fill('textarea', 'some value').then((_) => done = true);
      await giveItAChanceToFill();
      expect(done, isFalse);
      expect(await page().evaluate('() => window["result"]'), '');

      await evalOn('textarea', '(i) => i.readOnly = false');
      await promise;
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should retry on invisible element', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await evalOn('input', "(i) => i.style.display = 'none'");
      var done = false;
      final promise =
          page().fill('input', 'some value').then((_) => done = true);
      await giveItAChanceToFill();
      expect(done, isFalse);
      expect(await page().evaluate('() => window["result"]'), '');

      await evalOn('input', "(i) => i.style.display = 'inline'");
      await promise;
      expect(await page().evaluate('() => window["result"]'), 'some value');
    });

    test('should be able to fill the body', () async {
      await page().setContent('<body contentEditable="true"></body>');
      await page().fill('body', 'some value');
      expect(await page().evaluate('() => document.body.textContent'),
          'some value');
    });

    test('should fill fixed position input', () async {
      await page().setContent("<input style='position: fixed;' />");
      await page().fill('input', 'some value');
      expect(
          await page().evaluate('() => document.querySelector("input").value'),
          'some value');
    });

    test('should be able to fill when focus is in the wrong frame', () async {
      await page().setContent('''
    <div contentEditable="true"></div>
    <iframe></iframe>
  ''');
      // page.focus do upstream e o focus do frame principal.
      await page().mainFrame().focus('iframe');
      await page().fill('div', 'some value');
      expect(await evalOn('div', '(d) => d.textContent'), 'some value');
    });

    test('should be able to fill the input[type=number]', () async {
      await page().setContent('<input id="input" type="number"></input>');
      await page().fill('input', '42');
      expect(await page().evaluate('() => window["input"].value'), '42');
    });

    test('should be able to fill exponent into the input[type=number]',
        () async {
      await page().setContent('<input id="input" type="number"></input>');
      await page().fill('input', '-10e5');
      expect(await page().evaluate('() => window["input"].value'), '-10e5');
    });

    test('should be able to fill input[type=number] with empty string',
        () async {
      await page()
          .setContent('<input id="input" type="number" value="123"></input>');
      await page().fill('input', '');
      expect(await page().evaluate('() => window["input"].value'), '');
    });

    test('should not be able to fill text into the input[type=number]',
        () async {
      await page().setContent('<input id="input" type="number"></input>');
      final error = await errorOf(page().fill('input', 'abc'));
      expect('$error', contains('Cannot type text into input[type=number]'));
    });

    test('should be able to clear using fill()', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().fill('input', 'some value');
      expect(await page().evaluate('() => window["result"]'), 'some value');
      await page().fill('input', '');
      expect(await page().evaluate('() => window["result"]'), '');
    });

    test('should not throw when fill causes navigation', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().setContent('<input type=date>');
      await evalOn(
          'input',
          "(select) => select.addEventListener('input', () => "
              "window.location.href = '/empty.html')");
      await Future.wait([
        page().fill('input', '2020-03-02'),
        page().waitForNavigation(),
      ]);
      expect(await page().url(), contains('empty.html'));
    });

    test('fill back to back', () async {
      await page()
          .setContent('<input id="one"></input><input id="two"></input>');
      await page().fill('id=one', 'first value');
      await page().fill('id=two', 'second value');
      await expectPoll(
          () => page().locator('id=one').inputValue(), 'first value');
      await expectPoll(
          () => page().locator('id=two').inputValue(), 'second value');
    });

    test(
        'should fill contenteditable with focus handler that collapses selection',
        () async {
      await page().setContent('''
    <div contenteditable="true">initial text</div>
    <script>
      const editor = document.querySelector('[contenteditable]');
      editor.addEventListener('focus', () => {
        const selection = window.getSelection();
        if (selection.rangeCount > 0)
          selection.collapseToEnd();
      });
    </script>
  ''');
      await page().fill('div[contenteditable]', 'some value');
      expect(await page().locator('div[contenteditable]').textContent(),
          'some value');
    });
  });
}
