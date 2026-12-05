// Porte de tests/page/expect-boolean.spec.ts.
//
// Os `expect(locator).toX()` do upstream sao os `expectLocator` de
// package:playwright_test, e `expect(response)` e o `expectResponse`. O
// `error.message` do upstream e o `toString()` da falha; o `stripAnsi` nao
// tem o que tirar, porque o porte nao colore as mensagens. Os `test.describe`
// viram `group`, entao o nome completo de cada teste e o do upstream.
import 'dart:async';
import 'dart:io';

import 'package:playwright_test/playwright_test.dart'
    show expectLocator, expectResponse;
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _s1 = Duration(seconds: 1);
const _s3 = Duration(seconds: 3);
const _ms1 = Duration(milliseconds: 1);

void main() {
  pageSpecs('expect-boolean.spec.ts', (t) {
    group('toBeChecked', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeChecked();
      });

      test('with checked:true', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeChecked(checked: true);
      });

      test('with checked:false', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeChecked(checked: false);
      });

      test('with indeterminate:true', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        await page.locator('input').evaluate('(e) => e.indeterminate = true');
        final locator = page.locator('input');
        await expectLocator(locator).toBeChecked(indeterminate: true);
      });

      test('with indeterminate:true and checked', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        await page.locator('input').evaluate('(e) => e.indeterminate = true');
        final locator = page.locator('input');
        final error = await errorOf(expectLocator(locator)
            .toBeChecked(indeterminate: true, checked: false));
        expect(
            '$error',
            contains(
                "Can't assert indeterminate and checked at the same time"));
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        final locator = page.locator('input');
        final error =
            await errorOf(expectLocator(locator).toBeChecked(timeout: _s1));
        expect(
            '$error',
            contains('expect(locator).toBeChecked() failed\n'
                '\n'
                "Locator:  locator('input')\n"
                'Expected: checked\n'
                'Received: unchecked\n'
                'Timeout:  1000ms'));
        expect(
            '$error',
            contains('- Expect "toBeChecked" locator(\'input\') with timeout '
                '1000ms'));
      });

      test('with not', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeChecked();
      });

      test('with not and checked:false', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeChecked(checked: false);
      });

      test('fail with not', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        final locator = page.locator('input');
        final error =
            await errorOf(expectLocator(locator).not.toBeChecked(timeout: _s1));
        expect(
            '$error',
            contains('expect(locator).not.toBeChecked() failed\n'
                '\n'
                "Locator:  locator('input')\n"
                'Expected: not checked\n'
                'Received: checked\n'
                'Timeout:  1000ms'));
        expect(
            '$error',
            contains('- Expect "not toBeChecked" locator(\'input\') with '
                'timeout 1000ms'));
        expect('$error',
            contains('locator resolved to <input checked type="checkbox"/>'));
      });

      test('fail with checked:false', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        final locator = page.locator('input');
        final error = await errorOf(
            expectLocator(locator).toBeChecked(checked: false, timeout: _s1));
        expect(
            '$error',
            contains('expect(locator).toBeChecked({ checked: false }) failed\n'
                '\n'
                "Locator:  locator('input')\n"
                'Expected: unchecked\n'
                'Received: checked\n'
                'Timeout:  1000ms'));
        expect(
            '$error',
            contains('- Expect "toBeChecked" locator(\'input\') with timeout '
                '1000ms'));
        expect('$error',
            contains('locator resolved to <input checked type="checkbox"/>'));
      });

      test('fail with indeterminate: true', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        final locator = page.locator('input');
        final error = await errorOf(expectLocator(locator)
            .toBeChecked(indeterminate: true, timeout: _s1));
        expect(
            '$error',
            contains(
                'expect(locator).toBeChecked({ indeterminate: true }) failed\n'
                '\n'
                "Locator:  locator('input')\n"
                'Expected: indeterminate\n'
                'Received: unchecked\n'
                'Timeout:  1000ms'));
        expect(
            '$error',
            contains('- Expect "toBeChecked" locator(\'input\') with timeout '
                '1000ms'));
      });

      test('fail missing', () async {
        final page = t.page;
        await page.setContent('<div>no inputs here</div>');
        final locator2 = page.locator('input2');
        final error = await errorOf(
            expectLocator(locator2).not.toBeChecked(timeout: _s1));
        expect(
            '$error',
            contains('expect(locator).not.toBeChecked() failed\n'
                '\n'
                "Locator: locator('input2')\n"
                'Expected: not checked\n'
                'Timeout: 1000ms\n'
                'Error: element(s) not found\n'
                '\n'
                'Call log:\n'
                '  - Expect "not toBeChecked" locator(\'input2\') with timeout '
                '1000ms\n'
                "  - waiting for locator('input2')\n"));
      });

      test('with role', () async {
        final page = t.page;
        for (final role in [
          'checkbox',
          'menuitemcheckbox',
          'option',
          'radio',
          'switch',
          'menuitemradio',
          'treeitem'
        ]) {
          // test.step(`role=${role}`)
          await page.setContent(
              '<div role=$role aria-checked=true>I am checked</div>');
          final locator = page.locator('div');
          await expectLocator(locator).toBeChecked();
        }
      });

      test('friendly log', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        final message1 =
            '${await errorOf(expectLocator(page.locator('input')).toBeChecked(timeout: _s1))}';
        expect(message1, contains('unexpected value "unchecked"'));

        await page.setContent('<input type=checkbox checked></input>');
        final message2 =
            '${await errorOf(expectLocator(page.locator('input')).toBeChecked(checked: false, timeout: _s1))}';
        expect(message2, contains('unexpected value "checked"'));
      });

      test('with impossible timeout', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox checked></input>');
        await expectLocator(page.locator('input')).toBeChecked(timeout: _ms1);
      });

      test('with impossible timeout .not', () async {
        final page = t.page;
        await page.setContent('<input type=checkbox></input>');
        await expectLocator(page.locator('input'))
            .not
            .toBeChecked(timeout: _ms1);
      });
    });

    group('toBeEditable', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeEditable();
      });

      test('with not', () async {
        final page = t.page;
        await page.setContent('<input readonly></input>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeEditable();
      });

      test('with editable:true', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeEditable(editable: true);
      });

      test('with editable:false', () async {
        final page = t.page;
        await page.setContent('<input readonly></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeEditable(editable: false);
      });

      test('with not and editable:false', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeEditable(editable: false);
      });

      test('throws', () async {
        final page = t.page;
        await page.setContent('<button>');
        final locator = page.locator('button');
        final error = await errorOf(expectLocator(locator).toBeEditable());
        expect(
            '$error',
            contains('Element is not an <input>, <textarea>, <select> or '
                '[contenteditable] and does not have a role allowing '
                '[aria-readonly]'));
      });
    });

    group('toBeEnabled', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<button>Text</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeEnabled();
      });

      test('with enabled:true', () async {
        final page = t.page;
        await page.setContent('<button>Text</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeEnabled(enabled: true);
      });

      test('with enabled:false', () async {
        final page = t.page;
        await page.setContent('<button disabled>Text</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeEnabled(enabled: false);
      });

      test('failed', () async {
        final page = t.page;
        await page.setContent('<button disabled>Text</button>');
        final locator = page.locator('button');
        final error =
            await errorOf(expectLocator(locator).toBeEnabled(timeout: _s1));
        expect('$error',
            contains('locator resolved to <button disabled>Text</button>'));
      });

      test('eventually', () async {
        final page = t.page;
        await page.setContent('<button disabled>Text</button>');
        final locator = page.locator('button');
        unawaited(Future<void>.delayed(const Duration(milliseconds: 500), () {
          return locator
              .evaluate("(e) => e.removeAttribute('disabled')")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).toBeEnabled();
      });

      test('eventually with not', () async {
        final page = t.page;
        await page.setContent('<button>Text</button>');
        final locator = page.locator('button');
        unawaited(Future<void>.delayed(const Duration(milliseconds: 500), () {
          return locator
              .evaluate("(e) => e.setAttribute('disabled', '')")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).not.toBeEnabled();
      });

      test('with not and enabled:false', () async {
        final page = t.page;
        await page.setContent('<button>Text</button>');
        final locator = page.locator('button');
        await expectLocator(locator).not.toBeEnabled(enabled: false);
      });

      test('toBeDisabled', () async {
        final page = t.page;
        await page.setContent('<button disabled>Text</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeDisabled();
      });
    });

    test('toBeEmpty input', () async {
      final page = t.page;
      await page.setContent('<input></input>');
      final locator = page.locator('input');
      await expectLocator(locator).toBeEmpty();
    });

    test('not.toBeEmpty', () async {
      final page = t.page;
      await page.setContent('<input value=text></input>');
      final locator = page.locator('input');
      await expectLocator(locator).not.toBeEmpty();
    });

    test('toBeEmpty div', () async {
      final page = t.page;
      await page.setContent('<div style="width: 50; height: 50px"></div>');
      final locator = page.locator('div');
      await expectLocator(locator).toBeEmpty();
    });

    test('toBeDisabled with value', () async {
      final page = t.page;
      await page.setContent('<button disabled="yes">Text</button>');
      final locator = page.locator('button');
      await expectLocator(locator).toBeDisabled();
    });

    test('toBeChecked with value', () async {
      final page = t.page;
      await page.setContent('<input type=checkbox checked="yes"></input>');
      final locator = page.locator('input');
      await expectLocator(locator).toBeChecked();
    });

    test('toBeHidden with value', () async {
      final page = t.page;
      await page.setContent('<input type=checkbox hidden="of course"></input>');
      final locator = page.locator('input');
      await expectLocator(locator).toBeHidden();
    });

    test('not.toBeDisabled div', () async {
      final page = t.page;
      await page.setContent('<div disabled="yes"></div>');
      final locator = page.locator('div');
      await expectLocator(locator).not.toBeDisabled();
    });

    group('toBeVisible', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeVisible();
      });

      test('with not', () async {
        final page = t.page;
        await page.setContent('<button style="display: none">hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).not.toBeVisible();
      });

      test('with visible:true', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeVisible(visible: true);
      });

      test('with visible:false', () async {
        final page = t.page;
        await page.setContent('<button hidden>hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeVisible(visible: false);
      });

      test('with not and visible:false', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).not.toBeVisible(visible: false);
      });

      test('eventually', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector(
                  'div', "(div) => div.innerHTML = '<span>Hello</span>'")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).toBeVisible();
      });

      test('eventually with not', () async {
        final page = t.page;
        await page.setContent('<div><span>Hello</span></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector('span', "(span) => span.textContent = ''")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).not.toBeVisible();
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<button style="display: none"></button>');
        final locator = page.locator('button');
        final error =
            await errorOf(expectLocator(locator).toBeVisible(timeout: _s1));
        expect('$error', contains('locator resolved to <button></button>'));
      });

      test('fail with not', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        final error =
            await errorOf(expectLocator(locator).not.toBeVisible(timeout: _s1));
        expect('$error', contains('locator resolved to <input/>'));
      });

      test('with impossible timeout', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('#node')).toBeVisible(timeout: _ms1);
      });

      test('with impossible timeout .not', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('no-such-thing'))
            .not
            .toBeVisible(timeout: _ms1);
      });

      test('with frameLocator', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.frameLocator('iframe').locator('input');
        var done = false;
        final promise =
            expectLocator(locator).toBeVisible().then((_) => done = true);
        await page.waitForTimeout(_s1);
        expect(done, false);
        await page.setContent('<iframe srcdoc="<input>"></iframe>');
        await promise;
        expect(done, true);
      });

      test('with frameLocator 2', () async {
        final page = t.page;
        await page.setContent('<iframe></iframe>');
        final locator = page.frameLocator('iframe').locator('input');
        var done = false;
        final promise =
            expectLocator(locator).toBeVisible().then((_) => done = true);
        await page.waitForTimeout(_s1);
        expect(done, false);
        await page.setContent('<iframe srcdoc="<input>"></iframe>');
        await promise;
        expect(done, true);
      });

      test('over navigation', () async {
        final page = t.page;
        await page.goto(t.server.EMPTY_PAGE);
        var done = false;
        final promise = expectLocator(page.locator('input'))
            .toBeVisible()
            .then((_) => done = true);
        await page.waitForTimeout(_s1);
        expect(done, false);
        await page.goto('${t.server.PREFIX}/input/checkbox.html');
        await promise;
        expect(done, true);
      });
    });

    group('toBeHidden', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<button style="display: none"></button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeHidden();
      });

      test('when nothing matches', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeHidden();
      });

      test('with not', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeHidden();
      });

      test('eventually with not', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector(
                  'div', "(div) => div.innerHTML = '<span>Hello</span>'")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).not.toBeHidden();
      });

      test('eventually', () async {
        final page = t.page;
        await page.setContent('<div><span>Hello</span></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector('span', "(span) => span.textContent = ''")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).toBeHidden();
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        final error =
            await errorOf(expectLocator(locator).toBeHidden(timeout: _s3));
        expect('$error', contains('locator resolved to <input/>'));
      });

      test('fail with not', () async {
        final page = t.page;
        await page.setContent('<button style="display: none"></button>');
        final locator = page.locator('button');
        final error =
            await errorOf(expectLocator(locator).not.toBeHidden(timeout: _s3));
        expect('$error', contains('locator resolved to <button></button>'));
      });

      test('fail with not when nothing matching', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('button');
        final error =
            await errorOf(expectLocator(locator).not.toBeHidden(timeout: _s1));
        expect(
            '$error',
            contains('expect(locator).not.toBeHidden() failed\n'
                '\n'
                "Locator: locator('button')\n"
                'Expected: not hidden\n'
                'Timeout: 1000ms\n'
                'Error: element(s) not found\n'
                '\n'
                'Call log:\n'
                '  - Expect "not toBeHidden" locator(\'button\') with timeout '
                '1000ms\n'));
      });

      test('with impossible timeout .not', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('#node'))
            .not
            .toBeHidden(timeout: _ms1);
      });

      test('with impossible timeout', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('no-such-thing'))
            .toBeHidden(timeout: _ms1);
      });
    });

    test('toBeFocused', () async {
      final page = t.page;
      await page.setContent('<input></input>');
      final locator = page.locator('input');
      await locator.focus();
      await expectLocator(locator).toBeFocused();
    });

    test('toBeFocused with shadow elements', () async {
      final page = t.page;
      await page.setContent('''
    <div id="app">
    </div>
    <script>
      const root = document.querySelector('div');
      const shadowRoot = root.attachShadow({ mode: 'open' });
      const input = document.createElement('input');
      input.id = "my-input"
      shadowRoot.appendChild(input);
    </script>
  ''');

      await page.locator('input').focus();
      expect(
          await page.evaluate(
              '() => document.activeElement.shadowRoot.activeElement.id'),
          'my-input');
      await expectLocator(page.locator('#app')).toBeFocused();
      await expectLocator(page.locator('input')).toBeFocused();
    });

    test('should print unknown engine error', () async {
      final page = t.page;
      final error =
          await errorOf(expectLocator(page.locator('row="row"')).toBeVisible());
      expect('$error',
          contains('Unknown engine "row" while parsing selector row="row"'));
    });

    test('should print selector syntax error', () async {
      final page = t.page;
      final error =
          await errorOf(expectLocator(page.locator('row]')).toBeVisible());
      expect('$error',
          contains('Unexpected token "]" while parsing css selector "row]"'));
    });

    test('toBeOK', () async {
      final page = t.page;
      final res = await page.request.get(t.server.EMPTY_PAGE);
      await expectResponse(res).toBeOK();
    });

    test('not.toBeOK', () async {
      final page = t.page;
      final res = await page.request.get('${t.server.PREFIX}/unknown');
      await expectResponse(res).not.toBeOK();
    });

    test('toBeOK fail with invalid argument', () async {},
        skip: 'API: expectResponse so aceita APIResponse no tipo; o '
            '`(expect(page) as any).toBeOK()` do upstream nao tem como ser '
            'escrito em Dart');

    test('toBeOK fail with promise', () async {},
        skip: 'API: expectResponse so aceita APIResponse no tipo; um '
            'Future<APIResponse> no lugar e erro de compilacao em Dart');

    group('toBeOK should print response with text content type when fails', () {
      setUp(() {
        t.server.setRoute('/text-content-type', (req, res) {
          res.statusCode = 404;
          res.headers.set('Content-type', 'text/plain');
          res.write('Text error');
          return res.close();
        });
        t.server.setRoute('/no-content-type', (req, res) {
          res.statusCode = 404;
          // O `res` do Node nao manda Content-Type sem que se peca; o do
          // dart:io manda text/plain por padrao.
          res.headers.removeAll(HttpHeaders.contentTypeHeader);
          res.write('No content type error');
          return res.close();
        });
        t.server.setRoute('/binary-content-type', (req, res) {
          res.statusCode = 404;
          res.headers.set('Content-type', 'image/bmp');
          res.write('Image content type error');
          return res.close();
        });
      });

      test('text content type', () async {
        final page = t.page;
        final res =
            await page.request.get('${t.server.PREFIX}/text-content-type');
        final error = await errorOf(expectResponse(res).toBeOK());
        expect('$error', contains('expect(response).toBeOK() failed'));
        expect(
            '$error', contains('→ GET ${t.server.PREFIX}/text-content-type'));
        expect('$error', contains('← 404 Not Found'));
        expect('$error', contains('Response text:\nText error'));
      });

      test('no content type', () async {
        final page = t.page;
        final res =
            await page.request.get('${t.server.PREFIX}/no-content-type');
        final error = await errorOf(expectResponse(res).toBeOK());
        expect('$error', contains('→ GET ${t.server.PREFIX}/no-content-type'));
        expect('$error', contains('← 404 Not Found'));
        expect('$error', isNot(contains('No content type error')));
      });

      test('image content type', () async {
        final page = t.page;
        final res =
            await page.request.get('${t.server.PREFIX}/image-content-type');
        final error = await errorOf(expectResponse(res).toBeOK());
        expect(
            '$error', contains('→ GET ${t.server.PREFIX}/image-content-type'));
        expect('$error', contains('← 404 Not Found'));
        expect('$error', isNot(contains('Image content type error')));
      });
    });

    group('toBeAttached', () {
      test('default', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeAttached();
      });

      test('with hidden element', () async {
        final page = t.page;
        await page.setContent('<button style="display:none">hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeAttached();
      });

      test('with not', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('input');
        await expectLocator(locator).not.toBeAttached();
      });

      test('with attached:true', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).toBeAttached(attached: true);
      });

      test('with attached:false', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('input');
        await expectLocator(locator).toBeAttached(attached: false);
      });

      test('with not and attached:false', () async {
        final page = t.page;
        await page.setContent('<button>hello</button>');
        final locator = page.locator('button');
        await expectLocator(locator).not.toBeAttached(attached: false);
      });

      test('eventually', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector(
                  'div', "(div) => div.innerHTML = '<span>Hello</span>'")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).toBeAttached();
      });

      test('eventually with not', () async {
        final page = t.page;
        await page.setContent('<div><span>Hello</span></div>');
        final locator = page.locator('span');
        unawaited(Future<void>.delayed(Duration.zero, () {
          return page
              .evalOnSelector('div', "(div) => div.textContent = ''")
              .then((_) {}, onError: (_) {});
        }));
        await expectLocator(locator).not.toBeAttached();
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<button>Hello</button>');
        final locator = page.locator('input');
        final error =
            await errorOf(expectLocator(locator).toBeAttached(timeout: _s1));
        expect('$error', isNot(contains('locator resolved to')));
      });

      test('fail with not', () async {
        final page = t.page;
        await page.setContent('<input></input>');
        final locator = page.locator('input');
        final error = await errorOf(
            expectLocator(locator).not.toBeAttached(timeout: _s3));
        expect('$error', contains('locator resolved to <input/>'));
      });

      test('with impossible timeout', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('#node')).toBeAttached(timeout: _ms1);
      });

      test('with impossible timeout .not', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        await expectLocator(page.locator('no-such-thing'))
            .not
            .toBeAttached(timeout: _ms1);
      });

      test('with frameLocator', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.frameLocator('iframe').locator('input');
        var done = false;
        final promise =
            expectLocator(locator).toBeAttached().then((_) => done = true);
        await page.waitForTimeout(_s1);
        expect(done, false);
        await page.setContent('<iframe srcdoc="<input>"></iframe>');
        await promise;
        expect(done, true);
      });

      test('over navigation', () async {
        final page = t.page;
        await page.goto(t.server.EMPTY_PAGE);
        var done = false;
        final promise = expectLocator(page.locator('input'))
            .toBeAttached()
            .then((_) => done = true);
        await page.waitForTimeout(_s1);
        expect(done, false);
        await page.goto('${t.server.PREFIX}/input/checkbox.html');
        await promise;
        expect(done, true);
      });
    });
  });
}
