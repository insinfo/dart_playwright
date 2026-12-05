// Porte de tests/page/expect-misc.spec.ts.
//
// Os `expect(locator).toX()` e `expect(page).toX()` do upstream sao os
// `expectLocator`/`expectPage` de package:playwright_test; o erro de uma
// assertion e o `ExpectError`, com a mensagem do upstream em `message`. O
// `expect.soft` vira o `expect` do package:test (o teste so continua para a
// segunda checagem, o que nao muda o que e verificado).
//
// Os testes de predicado do `toHaveURL` passam `timeout: 10s` ao
// `expectPage`: e o `expect.timeout` de tests/library/playwright.config.ts,
// que a mensagem do upstream mostra.
import 'dart:async';

import 'package:playwright/playwright.dart' show undefined;
import 'package:playwright_test/playwright_test.dart'
    show ExpectError, expectLocator, expectPage;
import 'package:test/test.dart';

import 'page_specs_server.dart';

String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;]*[A-Za-z]'), '');

Future<ExpectError> expectErrorOf(Future<void> future) async =>
    await errorOf(future) as ExpectError;

const ms1000 = Duration(milliseconds: 1000);
const ms200 = Duration(milliseconds: 200);

void main() {
  pageSpecs('expect-misc.spec.ts', (t) {
    group('toHaveCount', () {
      test('toHaveCount pass', () async {
        final page = t.page;
        await page.setContent('<select><option>One</option></select>');
        final locator = page.locator('option');
        var done = false;
        final promise =
            expectLocator(locator).toHaveCount(2).then((_) => done = true);
        await page.waitForTimeout(const Duration(milliseconds: 1000));
        expect(done, false);
        await page.setContent(
            '<select><option>One</option><option>Two</option></select>');
        await promise;
        expect(done, true);
      });

      test('pass zero', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('span');
        await expectLocator(locator).toHaveCount(0);
        await expectLocator(locator).not.toHaveCount(1);
      });

      test('eventually pass zero', () async {
        final page = t.page;
        await page.setContent('<div><span>hello</span></div>');
        final locator = page.locator('span');
        Timer(
            const Duration(milliseconds: 200),
            () => page
                .evaluate(
                    "() => document.querySelector('div').textContent = ''")
                .catchError((_) => null));
        await expectLocator(locator).toHaveCount(0);
        await expectLocator(locator).not.toHaveCount(1);
      });

      test('eventually pass non-zero', () async {
        final page = t.page;
        await page.setContent('<ul></ul>');
        Timer(const Duration(milliseconds: 500), () async {
          await page.setContent('<ul><li>one</li><li>two</li></ul>');
        });
        final locator = page.locator('li');
        await expectLocator(locator).toHaveCount(2);
      });

      test('eventually pass not non-zero', () async {
        final page = t.page;
        await page.setContent('<ul><li>one</li><li>two</li></ul>');
        Timer(const Duration(milliseconds: 500), () async {
          await page.setContent('<ul></ul>');
        });
        final locator = page.locator('li');
        await expectLocator(locator).not.toHaveCount(2);
      });

      test('fail zero', () async {
        final page = t.page;
        await page.setContent('<div><span></span></div>');
        final locator = page.locator('span');
        final error = await expectErrorOf(
            expectLocator(locator).toHaveCount(0, timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveCount(expected) failed

Locator:  locator('span')
Expected: 0
Received: 1
Timeout:  1000ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveCount" locator(\'span\') with timeout '
                '1000ms'));
      });

      test('fail zero 2', () async {
        final page = t.page;
        await page.setContent('<div><span></span></div>');
        final locator = page.locator('span');
        final error = await expectErrorOf(
            expectLocator(locator).not.toHaveCount(1, timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(locator).not.toHaveCount(expected) failed

Locator:  locator('span')
Expected: not 1
Received: 1
Timeout:  1000ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "not toHaveCount" locator(\'span\') with '
                'timeout 1000ms'));
      });
    });

    group('toHaveJSProperty', () {
      DateTime date(int ms) =>
          DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

      test('pass', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div',
            "e => e.foo = { a: 1, b: 'string', c: new Date(1627503992000) }");
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty(
            'foo', {'a': 1, 'b': 'string', 'c': date(1627503992000)});
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div',
            "e => e.foo = { a: 1, b: 'string', c: new Date(1627503992000) }");
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty(
                'foo', {'a': 1, 'b': 'string', 'c': date(1627503992001)},
                timeout: ms1000));
        expect(error.message, contains('-   "c"'));
      });

      test('pass string', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', "e => e.foo = 'string'");
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', 'string');
      });

      test('fail string', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', "e => e.foo = 'string'");
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty('foo', 'error', timeout: ms200));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveJSProperty(expected) failed

Locator:  locator('div')
Expected: "error"
Received: "string"
Timeout:  200ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveJSProperty" locator(\'div\') with '
                'timeout 200ms'));
      });

      test('pass number', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = 2021');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', 2021);
      });

      test('fail number', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = 2021');
        final locator = page.locator('div');
        final error = await expectErrorOf(
            expectLocator(locator).toHaveJSProperty('foo', 1, timeout: ms200));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveJSProperty(expected) failed

Locator:  locator('div')
Expected: 1
Received: 2021
Timeout:  200ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveJSProperty" locator(\'div\') with '
                'timeout 200ms'));
      });

      test('pass boolean', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = true');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', true);
      });

      test('fail boolean', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = false');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty('foo', true, timeout: ms200));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveJSProperty(expected) failed

Locator:  locator('div')
Expected: true
Received: false
Timeout:  200ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveJSProperty" locator(\'div\') with '
                'timeout 200ms'));
      });

      test('pass boolean 2', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = false');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', false);
      });

      test('fail boolean 2', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = false');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty('foo', true, timeout: ms200));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveJSProperty(expected) failed

Locator:  locator('div')
Expected: true
Received: false
Timeout:  200ms'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveJSProperty" locator(\'div\') with '
                'timeout 200ms'));
      });

      test('pass undefined', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', undefined);
      });

      test('pass null', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector('div', 'e => e.foo = null');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty('foo', null);
      });

      test('pass nested', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector(
            'div',
            "e => e.foo = { nested: { a: 1, b: 'string', "
                'c: new Date(1627503992000) } }');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveJSProperty(
            'foo.nested', {'a': 1, 'b': 'string', 'c': date(1627503992000)});
        await expectLocator(locator).toHaveJSProperty('foo.nested.a', 1);
        await expectLocator(locator).toHaveJSProperty('foo.nested.b', 'string');
        await expectLocator(locator)
            .toHaveJSProperty('foo.nested.c', date(1627503992000));
      });

      test('fail nested', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        await page.evalOnSelector(
            'div',
            "e => e.foo = { nested: { a: 1, b: 'string', "
                'c: new Date(1627503992000) } }');
        final locator = page.locator('div');
        final error1 = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty(
                'foo.bar', {'a': 1, 'b': 'string', 'c': date(1627503992001)},
                timeout: ms1000));
        expect(stripAnsi(error1.message), contains('Received: undefined'));
        final error2 = await expectErrorOf(expectLocator(locator)
            .toHaveJSProperty('foo.nested.a', 2, timeout: ms1000));
        expect(stripAnsi(error2.message), contains('Received: 1'));
      });
    });

    group('toHaveClass', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div class="foo bar baz"></div>');
        final locator = page.locator('div');
        await expectLocator(locator).toHaveClass('foo bar baz');
      });

      test('pass with SVGs', () async {
        final page = t.page;
        await page.setContent(
            '<svg class="c1 c2" role="img" xmlns="http://www.w3.org/2000/svg" '
            'viewBox="0 0 512 512"></svg>');
        await expectLocator(page.locator('svg')).toHaveClass(RegExp('c1'));
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div class="bar baz"></div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(
            expectLocator(locator).toHaveClass('foo bar baz', timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveClass(expected) failed

Locator:  locator('div')
Expected: "foo bar baz"
Received: "bar baz"
Timeout:  1000ms

Call log:
'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveClass" locator(\'div\') with timeout '
                '1000ms'));
      });

      test('pass with array', () async {
        final page = t.page;
        await page.setContent(
            '<div class="foo"></div><div class="bar"></div><div class="baz"></div>');
        final locator = page.locator('div');
        await expectLocator(locator)
            .toHaveClass(['foo', 'bar', RegExp('[a-z]az')]);
      });

      test('fail with array', () async {
        final page = t.page;
        await page.setContent(
            '<div class="foo"></div><div class="bar"></div><div class="bar"></div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveClass(['foo', 'bar', RegExp('[a-z]az')], timeout: ms1000));
        expect(stripAnsi(error.message),
            contains('expect(locator).toHaveClass(expected) failed'));
        expect(stripAnsi(error.message), contains('Timeout: 1000ms'));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toHaveClass" locator(\'div\') with timeout '
                '1000ms'));
      });
    });

    group('toContainClass', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div class="foo bar baz"></div>');
        final locator = page.locator('div');
        await expectLocator(locator).toContainClass('');
        await expectLocator(locator).toContainClass('bar');
        await expectLocator(locator).toContainClass('baz bar');
        await expectLocator(locator).toContainClass('  bar   foo ');
        // Strip whitespace and match individual classes
        await expectLocator(locator)
            .not
            .toContainClass('  baz   not-matching ');
        expect(
            () => expectLocator(locator).toContainClass(RegExp('foo|bar')),
            throwsA(predicate((e) =>
                RegExp(r'"expected\" argument in toContainClass cannot be a '
                        r'RegExp value')
                    .hasMatch('$e'))));
      });

      test('pass with SVGs', () async {
        final page = t.page;
        await page.setContent(
            '<svg class="c1 c2" role="img" xmlns="http://www.w3.org/2000/svg" '
            'viewBox="0 0 512 512"></svg>');
        await expectLocator(page.locator('svg')).toContainClass('c1');
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div class="bar baz"></div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toContainClass('does-not-exist', timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(locator).toContainClass(expected) failed

Locator:  locator('div')
Expected: "does-not-exist"
Received: "bar baz"
Timeout:  1000ms

Call log:
'''));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toContainClass" locator(\'div\') with timeout '
                '1000ms'));
      });

      test('pass with array', () async {
        final page = t.page;
        await page.setContent(
            '<div class="foo"></div><div class="hello bar"></div><div class="baz"></div>');
        final locator = page.locator('div');
        await expectLocator(locator).toContainClass(['foo', 'hello', 'baz']);
        expect(
            () => expectLocator(locator)
                .toContainClass(['foo', 'hello', RegExp('baz')]),
            throwsA(predicate((e) =>
                RegExp(r'"expected" argument in toContainClass cannot contain '
                        r'RegExp values')
                    .hasMatch('$e'))));
        // Class not there
        await expectLocator(locator)
            .not
            .toHaveClass(['not-there', 'hello', 'baz']);
        // Length mismatch
        await expectLocator(locator).not.toHaveClass(['foo', 'hello']);
      });

      test('fail with array', () async {
        final page = t.page;
        await page.setContent(
            '<div class="foo"></div><div class="bar"></div><div class="bar"></div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator)
            .toContainClass(['foo', 'bar', 'baz'], timeout: ms1000));
        expect(stripAnsi(error.message),
            contains('expect(locator).toContainClass(expected) failed'));
        expect(stripAnsi(error.message), contains('Timeout: 1000ms'));
        expect(
            stripAnsi(error.message),
            contains('- Expect "toContainClass" locator(\'div\') with timeout '
                '1000ms'));
      });
    });

    group('toHaveTitle', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<title>  Hello     world</title>');
        await expectPage(page).toHaveTitle('Hello  world');
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<title>Bye</title>');
        final error = await expectErrorOf(
            expectPage(page).toHaveTitle('Hello', timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(page).toHaveTitle(expected) failed

Expected: "Hello"
Received: "Bye"
Timeout:  1000ms

Call log:
'''));
        expect(stripAnsi(error.message),
            contains('- Expect "toHaveTitle" with timeout 1000ms'));
      });
    });

    group('toHaveURL', () {
      const tenSeconds = Duration(seconds: 10);

      test('pass', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        await expectPage(page).toHaveURL('data:text/html,<div>A</div>');
      });

      test('fail string', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        final error = await expectErrorOf(
            expectPage(page).toHaveURL('wrong', timeout: ms1000));
        expect(stripAnsi(error.message), contains('''
expect(page).toHaveURL(expected) failed

Expected: "wrong"
Received: "data:text/html,<div>A</div>"
Timeout:  1000ms

Call log:
'''));
      });

      test('fail with invalid argument', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        final error =
            await expectErrorOf(expectPage(page).toHaveURL(<String, Object>{}));
        expect(stripAnsi(error.message), contains('''
expect(page).toHaveURL(expected) failed

Error: expected value must be a string or regular expression
Expected has type:  object
Expected has value: {}
'''));
      });

      test('fail with positive predicate', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        final error = await expectErrorOf(expectPage(page, timeout: tenSeconds)
            .toHaveURL((Uri url) => false));
        expect(stripAnsi(error.message), contains('''
expect(page).toHaveURL(expected) failed

Expected: predicate to succeed
Received: "data:text/html,<div>A</div>"
Timeout:  10000ms
'''));
      });

      test('fail with negative predicate', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        final error = await expectErrorOf(expectPage(page, timeout: tenSeconds)
            .not
            .toHaveURL((Uri url) => true));
        expect(stripAnsi(error.message), contains('''
expect(page).not.toHaveURL(expected) failed

Expected: predicate to fail
Received: "data:text/html,<div>A</div>"
Timeout:  10000ms
'''));
      });

      test('resolve predicate on initial call', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        await expectPage(page).toHaveURL(
            (Uri url) => url == Uri.parse('data:text/html,<div>A</div>'),
            timeout: ms1000);
      });

      test('resolve predicate after retries', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        final expectPromise = expectPage(page).toHaveURL(
            (Uri url) => url == Uri.parse('data:text/html,<div>B</div>'),
            timeout: ms1000);
        Timer(const Duration(milliseconds: 500),
            () => page.goto('data:text/html,<div>B</div>'));
        await expectPromise;
      });

      test('support ignoreCase', () async {
        final page = t.page;
        await page.goto('data:text/html,<div>A</div>');
        await expectPage(page)
            .toHaveURL('DATA:teXT/HTml,<div>a</div>', ignoreCase: true);
      });

      // Dart nao tem URLPattern: a condicao do skip do upstream vale sempre.
      test('support URLPattern', () async {},
          skip: 'URLPattern is not supported in this environment');
    });

    group('toHaveAttribute', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveAttribute('id', 'node');
      });

      test('should not match missing attribute', () async {
        final page = t.page;
        await page.setContent('<div checked id=node>Text content</div>');
        final locator = page.locator('#node');
        {
          final error = await expectErrorOf(expectLocator(locator)
              .toHaveAttribute('disabled', '', timeout: ms1000));
          expect(stripAnsi(error.message), contains('''
expect(locator).toHaveAttribute(expected) failed

Locator:  locator('#node')
Expected: ""
Received: serializes to the same string
Timeout:  1000ms

Call log:
'''));
          expect(
              stripAnsi(error.message),
              contains('- Expect "toHaveAttribute" locator(\'#node\') with '
                  'timeout 1000ms'));
        }
        {
          final error = await expectErrorOf(expectLocator(locator)
              .toHaveAttribute('disabled', RegExp('.*'), timeout: ms1000));
          expect(stripAnsi(error.message), contains('''
expect(locator).toHaveAttribute(expected) failed

Locator: locator('#node')
Expected pattern: /.*/
Received string:  ""
Timeout: 1000ms

Call log:
'''));
          expect(
              stripAnsi(error.message),
              contains('- Expect "toHaveAttribute" locator(\'#node\') with '
                  'timeout 1000ms'));
        }
        await expectLocator(locator).not.toHaveAttribute('disabled', '');
        await expectLocator(locator)
            .not
            .toHaveAttribute('disabled', RegExp('.*'));
      });

      test('should match boolean attribute', () async {
        final page = t.page;
        await page.setContent('<div checked id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveAttribute('checked', '');
        await expectLocator(locator).toHaveAttribute('checked', RegExp('.*'));
        {
          final error = await expectErrorOf(expectLocator(locator)
              .not
              .toHaveAttribute('checked', '', timeout: ms1000));
          expect(stripAnsi(error.message), contains('''
expect(locator).not.toHaveAttribute(expected) failed

Locator:  locator('#node')
Expected: not ""
Received: ""
Timeout:  1000ms

Call log:
'''));
          expect(
              stripAnsi(error.message),
              contains('- Expect "not toHaveAttribute" locator(\'#node\') '
                  'with timeout 1000ms'));
        }
        {
          final error = await expectErrorOf(expectLocator(locator)
              .not
              .toHaveAttribute('checked', RegExp('.*'), timeout: ms1000));
          expect(stripAnsi(error.message), contains('''
expect(locator).not.toHaveAttribute(expected) failed

Locator: locator('#node')
Expected pattern: not /.*/
Received string: ""
Timeout: 1000ms'''));
          expect(
              stripAnsi(error.message),
              contains('- Expect "not toHaveAttribute" locator(\'#node\') '
                  'with timeout 1000ms'));
        }
      });

      test('should match attribute without value', () async {
        final page = t.page;
        await page.setContent('<div checked id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveAttribute('id', null);
        await expectLocator(locator).toHaveAttribute('checked', null);
        await expectLocator(locator).not.toHaveAttribute('open', null);
      });

      test('should support boolean attribute with options', () async {
        final page = t.page;
        await page.setContent('<div checked id=node>Text content</div>');
        final locator = page.locator('#node');
        const timeout = Duration(milliseconds: 5000);
        await expectLocator(locator)
            .toHaveAttribute('id', null, timeout: timeout);
        await expectLocator(locator)
            .toHaveAttribute('checked', null, timeout: timeout);
        await expectLocator(locator)
            .not
            .toHaveAttribute('open', null, timeout: timeout);
      });

      test('support ignoreCase', () async {
        final page = t.page;
        await page.setContent('<div id=NoDe>Text content</div>');
        final locator = page.locator('#NoDe');
        await expectLocator(locator)
            .toHaveAttribute('id', 'node', ignoreCase: true);
        await expectLocator(locator).not.toHaveAttribute('id', 'node');
      });
    });

    group('toHaveCSS', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent(
            '<div id=node style="color: rgb(255, 0, 0)">Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveCSS('color', 'rgb(255, 0, 0)');
      });

      test('should support pseudo element', () async {
        final page = t.page;
        await page.setContent('''
      <style>
        #node::before {
          color: rgb(255, 0, 0);
          content: "Text content";
        }
      </style>
      <div id=node></div>
    ''');
        final locator = page.locator('#node');
        await expectLocator(locator)
            .toHaveCSS('color', 'rgb(255, 0, 0)', pseudo: 'before');
      });

      test('custom css properties', () async {
        final page = t.page;
        await page.setContent(
            '<div id=node style="--custom-color-property:#FF00FF;">Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator)
            .toHaveCSS('--custom-color-property', '#FF00FF');
      });
    });

    group('toHaveId', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveId('node');
      });
    });

    group('toBeInViewport', () {
      test('should work', () async {
        final page = t.page;
        await page.setContent('''
      <div id=big style="height: 10000px;"></div>
      <div id=small>foo</div>
    ''');
        await expectLocator(page.locator('#big')).toBeInViewport();
        await expectLocator(page.locator('#small')).not.toBeInViewport();
        await page.locator('#small').scrollIntoViewIfNeeded();
        await expectLocator(page.locator('#small')).toBeInViewport();
        await expectLocator(page.locator('#small')).toBeInViewport(ratio: 1);
      });

      test('should respect ratio option', () async {
        final page = t.page;
        await page.setContent('''
      <style>body, div, html { padding: 0; margin: 0; }</style>
      <div id=big style="height: 400vh;"></div>
    ''');
        await expectLocator(page.locator('div')).toBeInViewport();
        await expectLocator(page.locator('div')).toBeInViewport(ratio: 0.1);
        await expectLocator(page.locator('div')).toBeInViewport(ratio: 0.2);

        await expectLocator(page.locator('div')).toBeInViewport(ratio: 0.24);
        // In this test, element's ratio is 0.25.
        await expectLocator(page.locator('div')).toBeInViewport(ratio: 0.25);
        await expectLocator(page.locator('div'))
            .not
            .toBeInViewport(ratio: 0.26);

        await expectLocator(page.locator('div')).not.toBeInViewport(ratio: 0.3);
        await expectLocator(page.locator('div')).not.toBeInViewport(ratio: 0.7);
        await expectLocator(page.locator('div')).not.toBeInViewport(ratio: 0.8);
      });

      // O upstream filtra a pilha do erro ate sobrar so a linha do teste. A
      // pilha de um erro assincrono em Dart traz tambem os frames do
      // package:playwright_test; o que se verifica aqui e que a mensagem tem
      // a linha do call log e que a pilha chega ao arquivo do teste.
      test('should have good stack', () async {
        final page = t.page;
        Object? error;
        StackTrace? stack;
        try {
          await expectLocator(page.locator('body'))
              .not
              .toBeInViewport(timeout: const Duration(milliseconds: 3000));
        } catch (e, s) {
          error = e;
          stack = s;
        }
        expect(error, isNotNull);
        expect(
            RegExp(r'unexpected value "viewport ratio \d+')
                .hasMatch((error as ExpectError).message),
            true);
        expect(stack.toString(), contains('expect_misc_spec_test.dart'));
      });

      test('should report intersection even if fully covered by other element',
          () async {
        final page = t.page;
        await page.setContent('''
      <h1>hello</h1>
      <div style="position: relative; height: 10000px; top: -5000px;></div>
    ''');
        await expectLocator(page.locator('h1')).toBeInViewport();
      });
    });

    test('toHaveCount should not produce logs twice', () async {
      final page = t.page;
      await page.setContent('<select><option>One</option></select>');
      final error = await expectErrorOf(expectLocator(page.locator('option'))
          .toHaveCount(2, timeout: const Duration(milliseconds: 2000)));
      const waitingForMessage = "waiting for locator('option')";
      expect(error.message, contains(waitingForMessage));
      expect(error.message, contains('locator resolved to 1 element'));
      expect(error.message, contains('unexpected value "1"'));
      expect(error.message.replaceFirst(waitingForMessage, '<redacted>'),
          isNot(contains(waitingForMessage)));
    });

    test('toHaveText should not produce logs twice', () async {
      final page = t.page;
      await page.setContent('<div>hello</div>');
      final error = await expectErrorOf(expectLocator(page.locator('div'))
          .toHaveText('world', timeout: const Duration(milliseconds: 2000)));
      const waitingForMessage = "waiting for locator('div')";
      expect(error.message, contains(waitingForMessage));
      expect(error.message, contains('locator resolved to <div>hello</div>'));
      expect(error.message, contains('unexpected value "hello"'));
      expect(error.message.replaceFirst(waitingForMessage, '<redacted>'),
          isNot(contains(waitingForMessage)));
    });

    test('toHaveText that does not match should not produce logs twice',
        () async {
      final page = t.page;
      await page.setContent('<div>hello</div>');
      final error = await expectErrorOf(expectLocator(page.locator('span'))
          .toHaveText('world', timeout: const Duration(milliseconds: 2000)));
      const waitingForMessage = "waiting for locator('span')";
      expect(error.message, contains(waitingForMessage));
      expect(error.message, isNot(contains('locator resolved to')));
      expect(error.message.replaceFirst(waitingForMessage, '<redacted>'),
          isNot(contains(waitingForMessage)));
    });

    test('strict mode violation error format', () async {
      final page = t.page;
      await page.setContent('<div>a</div><div>b</div>');
      final error = await expectErrorOf(
          expectLocator(page.locator('div')).toHaveText('foo'));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('div')
Expected: "foo"
Error: strict mode violation: locator('div') resolved to 2 elements:
    1) <div>a</div> aka getByText('a')
    2) <div>b</div> aka getByText('b')

Call log:
'''));
    });

    test('invalid selector error format', () async {
      final page = t.page;
      await page.setContent('<div>a</div><div>b</div>');
      final error =
          await expectErrorOf(expectLocator(page.locator('##')).toBeVisible());
      expect(stripAnsi(error.message), contains('''
expect(locator).toBeVisible() failed

Locator: ##
Expected: visible
Error: Unexpected token "#" while parsing css selector "##". Did you mean to CSS.escape it?

Call log:
'''));
    });

    test('should report expect error details when page closes during expect',
        () async {
      final page = t.page;
      await page.setContent('<div>hello</div>');
      final promise = errorOf(expectLocator(page.locator('div'))
          .toHaveText('world', timeout: const Duration(milliseconds: 10000)));
      await page.waitForTimeout(const Duration(milliseconds: 1000));
      await page.close();
      final error = await promise as ExpectError;
      expect(stripAnsi(error.message),
          contains('expect(locator).toHaveText(expected) failed'));
      expect(stripAnsi(error.message), contains('Expected: "world"'));
      expect(stripAnsi(error.message), contains('Received: "hello"'));
    });
  });
}
