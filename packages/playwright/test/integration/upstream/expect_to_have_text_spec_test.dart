// Porte de tests/page/expect-to-have-text.spec.ts.
//
// Os `expect(locator).toX()` do upstream sao os `expectLocator` de
// package:playwright_test; o erro de uma assertion e o `ExpectError`, com a
// mensagem do upstream em `message`. O `stripAnsi` fica como no upstream,
// mesmo que a mensagem venha sem cores.
import 'dart:async';
import 'dart:io';

import 'package:playwright_test/playwright_test.dart'
    show ExpectError, expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;]*[A-Za-z]'), '');

Future<ExpectError> expectErrorOf(Future<void> future) async =>
    await errorOf(future) as ExpectError;

void main() {
  pageSpecs('expect-to-have-text.spec.ts', (t) {
    group('toHaveText with regex', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text   content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toHaveText(RegExp('Text'));

        // Should not normalize whitespace.
        await expectLocator(locator).toHaveText(RegExp('Text   content'));
        // Should respect ignoreCase.
        await expectLocator(locator)
            .toHaveText(RegExp('text   content'), ignoreCase: true);
        // Should override regex flag with ignoreCase.
        await expectLocator(locator).not.toHaveText(
            RegExp('text   content', caseSensitive: false),
            ignoreCase: false);
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        final error = await expectErrorOf(expectLocator(locator).toHaveText(
            RegExp('Text 2'),
            timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('#node')
Expected pattern: /Text 2/
Received string:  "Text content"
Timeout: 1000ms

Call log:
'''));
      });
    });

    group('toContainText with regex', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text   content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toContainText(RegExp('ex'));

        // Should not normalize whitespace.
        await expectLocator(locator).toContainText(RegExp('ext   cont'));
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        final error = await expectErrorOf(expectLocator(locator).toContainText(
            RegExp('ex2'),
            timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('Expected pattern: /ex2/'));
        expect(stripAnsi(error.message),
            contains('Received string:  "Text content"'));
      });
    });

    group('toContainText with string', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text   content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toContainText('content');
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        final error = await expectErrorOf(expectLocator(locator)
            .toContainText('foo', timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('''
expect(locator).toContainText(expected) failed

Locator: locator('#node')
Expected substring: "foo"
Received string:    "Text content"
Timeout: 1000ms

Call log:
'''));
      });
    });

    group('toHaveText with text', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent(
            '<div id=node><span></span>Text \ncontent&nbsp;    </div>');
        final locator = page.locator('#node');
        // Should normalize whitespace.
        await expectLocator(locator)
            .toHaveText('Text                        content');
        // Should normalize zero width whitespace.
        await expectLocator(locator).toHaveText('T​e​x​t content');
        // Should support ignoreCase.
        await expectLocator(locator)
            .toHaveText('text CONTENT', ignoreCase: true);
        // Should support falsy ignoreCase.
        await expectLocator(locator).not.toHaveText('TEXT', ignoreCase: false);
        // Should normalize soft hyphens.
        await expectLocator(locator).toHaveText('T­e­xt content');
      });

      test('pass contain', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).toContainText('Text');
        // Should normalize whitespace.
        await expectLocator(locator).toContainText('   ext        cont\n  ');
        // Should support ignoreCase.
        await expectLocator(locator).toContainText('EXT', ignoreCase: true);
        // Should support falsy ignoreCase.
        await expectLocator(locator)
            .not
            .toContainText('TEXT', ignoreCase: false);
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        final error = await expectErrorOf(expectLocator(locator)
            .toHaveText('Text', timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('Expected: "Text"'));
        expect(stripAnsi(error.message), contains('Received: "Text content"'));
      });

      test('pass eventually', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        await Future.wait([
          expectLocator(locator).toHaveText(RegExp('Text 2')),
          page.waitForTimeout(const Duration(milliseconds: 1000)).then((_) =>
              locator.evaluate(
                  "element => element.textContent = 'Text 2 content'")),
        ]);
      });

      test('with userInnerText', () async {
        final page = t.page;
        await page.setContent(
            '<div id=node>Text <span hidden>garbage</span> content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator)
            .toHaveText('Text content', useInnerText: true);
      });

      test('in shadow dom', () async {
        final page = t.page;
        await page.setContent('''
      <div></div>
      <script>
        const div = document.querySelector('div');
        const span = document.createElement('span');
        span.textContent = 'some text';
        div.attachShadow({ mode: 'open' }).appendChild(span);
      </script>
    ''');
        await expectLocator(page.locator('span')).toHaveText('some text');
        await expectLocator(page.locator('span')).toContainText('text');
        await expectLocator(page.locator('div')).toHaveText('some text');
        await expectLocator(page.locator('div')).toContainText('text');
        await expectLocator(page.locator('span'))
            .toHaveText('some text', useInnerText: true);
        await expectLocator(page.locator('span'))
            .toContainText('text', useInnerText: true);
        // Playwright intentionally does not perform innerText piercing on
        // shadow dom.
        await expectLocator(page.locator('div'))
            .not
            .toHaveText('some text', useInnerText: true);
        await expectLocator(page.locator('div'))
            .not
            .toContainText('text', useInnerText: true);
      });

      test('fail with impossible timeout', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final error = await expectErrorOf(expectLocator(page.locator('#node'))
            .toHaveText('Text', timeout: const Duration(milliseconds: 1)));
        expect(stripAnsi(error.message), contains('Expected: "Text"'));
        expect(stripAnsi(error.message), contains('Received: "Text content"'));
      });

      test(
          'do not show "element(s) not found" when the real failure is a '
          'string mismatch', () async {
        final page = t.page;
        await page.setContent('''
      <div>Initial</div>
      <script>
        const field = document.querySelector('div');
        setTimeout(() => {
          field.id = 'field';
          field.textContent = 'Final value';
        }, 1000);
      </script>
    ''');

        final cell = page.locator('#field');
        final error = await expectErrorOf(expectLocator(cell).toHaveText(
            'Something',
            timeout: const Duration(milliseconds: 3000)));
        expect(stripAnsi(error.message), contains('Expected: "Something"'));
        expect(stripAnsi(error.message), contains('Received: "Final value"'));
      },
          skip: Platform.environment['PW_CLOCK'] == 'frozen'
              ? 'The element is attached after 1 second.'
              : false);
    });

    group('not.toHaveText', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        await expectLocator(locator).not.toHaveText('Text2');
        // Should be case-sensitive by default.
        await expectLocator(locator).not.toHaveText('TEXT');
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div id=node>Text content</div>');
        final locator = page.locator('#node');
        final error = await expectErrorOf(expectLocator(locator).not.toHaveText(
            'Text content',
            timeout: const Duration(milliseconds: 1000)));
        expect(
            stripAnsi(error.message), contains('Expected: not "Text content"'));
        expect(stripAnsi(error.message), contains('Received: "Text content'));
      });

      test('should work when selector does not match', () async {
        final page = t.page;
        await page.setContent('<div>hello</div>');
        final error = await expectErrorOf(expectLocator(page.locator('span'))
            .not
            .toHaveText('hello', timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('Expected: not "hello"'));
        expect(
            stripAnsi(error.message), contains('Error: element(s) not found'));
        expect(
            stripAnsi(error.message), contains("waiting for locator('span')"));
      });
    });

    group('toHaveText with array', () {
      test('pass', () async {
        final page = t.page;
        await page.setContent('<div>Text    \n1</div><div>Text   2a</div>');
        final locator = page.locator('div');
        // Should only normalize whitespace in the first item.
        await expectLocator(locator)
            .toHaveText(['Text  1', RegExp(r'Text   \d+a')]);
        // Should support ignoreCase.
        await expectLocator(locator)
            .toHaveText(['tEXT 1', 'TExt 2A'], ignoreCase: true);
      });

      test('pass lazy', () async {
        final page = t.page;
        await page.setContent('<div id=div></div>');
        final locator = page.locator('p');
        Timer(const Duration(milliseconds: 500), () {
          page.evaluate('''() => {
            document.querySelector('div').innerHTML = '<p>Text 1</p><p>Text 2</p>';
          }''').catchError((_) => null);
        });
        await expectLocator(locator).toHaveText(['Text 1', 'Text 2']);
      });

      test('pass empty', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('p');
        await expectLocator(locator).toHaveText(<Pattern>[]);
      });

      test('pass not empty', () async {
        final page = t.page;
        await page.setContent('<div><p>Test</p></div>');
        final locator = page.locator('p');
        await expectLocator(locator).not.toHaveText(<Pattern>[]);
      });

      test('pass on empty', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('p');
        await expectLocator(locator).not.toHaveText(['Test']);
      });

      test('fail on not+empty', () async {
        final page = t.page;
        await page.setContent('<div></div>');
        final locator = page.locator('p');
        final error = await expectErrorOf(expectLocator(locator).not.toHaveText(
            <Pattern>[],
            timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message),
            contains('expect(locator).not.toHaveText(expected)'));
        expect(stripAnsi(error.message), contains('Timeout:  1000ms'));
        expect(
            stripAnsi(error.message),
            contains('- Expect "not toHaveText" locator(\'p\') with timeout '
                '1000ms'));
      });

      test('pass eventually empty', () async {
        final page = t.page;
        await page.setContent('<div id=div><p>Text</p></div>');
        final locator = page.locator('p');
        Timer(const Duration(milliseconds: 500), () {
          page
              .evaluate("() => document.querySelector('div').innerHTML = ''")
              .catchError((_) => null);
        });
        await expectLocator(locator).not.toHaveText(<Pattern>[]);
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div>Text 1</div><div>Text 3</div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator).toHaveText(
            ['Text 1', RegExp(r'Text \d'), 'Extra'],
            timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('div')
Timeout: 1000ms
- Expected  - 1
+ Received  + 0

  Array [
    "Text 1",
    "Text 3",
-   "Extra",
  ]

Call log:
  - Expect "toHaveText" locator('div') with timeout 1000ms
  - waiting for locator('div')
'''));
        expect(stripAnsi(error.message),
            contains('locator resolved to 2 elements'));
      });

      test('fail on repeating array matchers', () async {
        final page = t.page;
        await page.setContent('<div>KekFoo</div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator).toContainText(
            ['KekFoo', 'KekFoo', 'KekFoo'],
            timeout: const Duration(milliseconds: 1000)));
        expect(error.message, contains('locator resolved to 1 element'));
      });
    });

    group('toContainText with array', () {
      test('pass', () async {
        final page = t.page;
        await page
            .setContent('<div>Text \n1</div><div>Text2</div><div>Text3</div>');
        final locator = page.locator('div');
        await expectLocator(locator)
            .toContainText(['ext     1', RegExp('ext3')]);
        // Should support ignoreCase.
        await expectLocator(locator)
            .toContainText(['EXT 1', 'eXt3'], ignoreCase: true);
      });

      test('fail', () async {
        final page = t.page;
        await page.setContent('<div>Text 1</div><div>Text 3</div>');
        final locator = page.locator('div');
        final error = await expectErrorOf(expectLocator(locator).toContainText(
            ['Text 2'],
            timeout: const Duration(milliseconds: 1000)));
        expect(stripAnsi(error.message), contains('-   "Text 2"'));
      });
    });
  });
}
