// Porte de tests/page/to-match-aria-snapshot.spec.ts.
//
// O `expect(page)` e o `expect(locator)` do upstream sao o `expectPage` e o
// `expectLocator` de package:playwright_test; o `{ timeout }` de cada chamada
// vira o `timeout:` deles. Sem `timeout`, o upstream herda o `expect.timeout`
// de tests/library/playwright.config.ts (10000ms), que aparece no call log das
// mensagens comparadas abaixo; aqui ele e passado explicitamente
// ([_kConfigTimeout]). Os templates com `${/regex/}` viram o texto que o JS
// produz (`/Issues \d+/`), e os escapes dos template literals ja aparecem
// resolvidos nas strings raw. O `expect.soft(...).toBe(...)` vira o `expect`
// do package:test.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart'
    show expectLocator, expectPage, PageAssertions;
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `stripAnsi` de tests/config/utils.ts.
String _stripAnsi(String s) =>
    s.replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '');

/// O `expect.timeout` de tests/library/playwright.config.ts.
const _kConfigTimeout = Duration(seconds: 10);

/// `expect(page)`, com o timeout padrao da configuracao do upstream ou o
/// `{ timeout: ms }` da chamada.
PageAssertions _expect(Page page, [int? timeoutMs]) => expectPage(page,
    timeout: timeoutMs == null
        ? _kConfigTimeout
        : Duration(milliseconds: timeoutMs));

void main() {
  pageSpecs('to-match-aria-snapshot.spec.ts', (t) {
    test('should match page', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');
      await _expect(page).toMatchAriaSnapshot('''
    - heading "title"
  ''');
    });

    test('should match page complex', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Microsoft</h1>
    <div>Open source projects and samples from Microsoft</div>
    <ul>
      <li>
        <a href="about:blank">Playwright</a>
      </li>
    </ul>''');

      await _expect(page).toMatchAriaSnapshot('''
    - heading "Microsoft"
    - text: Open source projects and samples from Microsoft
    - list:
      - listitem:
        - link "Playwright"
  ''');
    });

    test('should match page with not', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');
      await _expect(page).not.toMatchAriaSnapshot('''
    - heading "wrong"
  ''');
    });

    test('should fail page with timeout', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');
      final e = await errorOf(_expect(page, 2000).toMatchAriaSnapshot('''
    - heading "wrong"
  '''));
      expect(_stripAnsi('$e'),
          contains('expect(page).toMatchAriaSnapshot(expected) failed'));
      expect(_stripAnsi('$e'), contains('Timeout:  2000ms'));
      expect(_stripAnsi('$e'), isNot(contains('Locator')));
    });

    test('should match', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');
      await _expect(page).toMatchAriaSnapshot('''
    - heading "title"
  ''');
    });

    test('should match in list', () async {
      final page = t.page;
      await page.setContent('''
    <h1>title</h1>
    <h1>title 2</h1>
  ''');
      await _expect(page).toMatchAriaSnapshot('''
    - heading "title"
  ''');
    });

    test('should match list with accessible name', () async {
      final page = t.page;
      await page.setContent('''
    <ul aria-label="my list">
      <li>one</li>
      <li>two</li>
    </ul>
  ''');
      await _expect(page).toMatchAriaSnapshot('''
    - list "my list":
      - listitem: "one"
      - listitem: "two"
  ''');
    });

    test('should match deep item', () async {
      final page = t.page;
      await page.setContent('''
    <div>
      <h1>title</h1>
      <h1>title 2</h1>
    </div>
  ''');
      await _expect(page).toMatchAriaSnapshot('''
    - heading "title"
  ''');
    });

    test('should match complex', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>
        <a href='about:blank'>link</a>
      </li>
    </ul>
  ''');
      await _expect(page).toMatchAriaSnapshot('''
    - list:
      - listitem:
        - link "link"
  ''');
    });

    test('should match regex', () async {
      final page = t.page;
      {
        await page.setContent('<h1>Issues 12</h1>');
        await _expect(page).toMatchAriaSnapshot(r'''
      - heading /Issues \d+/
    ''');
      }
      {
        await page.setContent('<h1>Issues 1/2</h1>');
        await _expect(page).toMatchAriaSnapshot(r'''
      - heading /Issues 1[/]2/
    ''');
      }
      {
        await page.setContent('<h1>Issues 1[</h1>');
        await _expect(page).toMatchAriaSnapshot(r'''
      - heading /Issues 1\[/
    ''');
      }
      {
        await page.setContent('<h1>Issues 1]]2</h1>');
        await _expect(page).toMatchAriaSnapshot(r'''
      - heading /Issues 1[\]]]2/
    ''');
      }
    });

    test('should allow text nodes', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Microsoft</h1>
    <div>Open source projects and samples from Microsoft</div>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - heading "Microsoft"
    - text: "Open source projects and samples from Microsoft"
  ''');
    });

    test('details visibility', () async {
      final page = t.page;
      await page.setContent('''
    <details>
      <summary>Summary</summary>
      <div>Details</div>
    </details>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - group: "Summary"
  ''');
    });

    test('checked attribute', () async {
      final page = t.page;
      await page.setContent('''
    <input type='checkbox' checked />
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - checkbox
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - checkbox [checked]
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - checkbox [checked=true]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - checkbox [checked=false]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - checkbox [checked=mixed]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - checkbox [checked=5]
    '''));
        expect(_stripAnsi('$e'),
            contains(' attribute must be a boolean or "mixed"'));
      }
    });

    test('disabled attribute', () async {
      final page = t.page;
      await page.setContent('''
    <button disabled>Click me</button>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [disabled]
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [disabled=true]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [disabled=false]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [disabled=invalid]
    '''));
        expect(_stripAnsi('$e'), contains(' attribute must be a boolean'));
      }
    });

    test('expanded attribute', () async {
      final page = t.page;
      await page.setContent('''
    <button aria-expanded="true">Toggle</button>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [expanded]
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [expanded=true]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [expanded=false]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [expanded=invalid]
    '''));
        expect(_stripAnsi('$e'), contains(' attribute must be a boolean'));
      }
    });

    test('level attribute', () async {
      final page = t.page;
      await page.setContent('''
    <h2>Section Title</h2>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - heading
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - heading [level=2]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - heading [level=3]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - heading [level=two]
    '''));
        expect(_stripAnsi('$e'), contains(' attribute must be a number'));
      }
    });

    test('pressed attribute', () async {
      final page = t.page;
      await page.setContent('''
    <button aria-pressed="true">Like</button>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [pressed]
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [pressed=true]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [pressed=false]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      // Test for 'mixed' state
      await page.setContent('''
    <button aria-pressed="mixed">Like</button>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - button [pressed=mixed]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [pressed=true]
    '''));
        expect(_stripAnsi('$e'),
            contains('expect(page).toMatchAriaSnapshot(expected) failed'));
        expect(_stripAnsi('$e'), contains('Timeout:  1000ms'));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - button [pressed=5]
    '''));
        expect(_stripAnsi('$e'),
            contains(' attribute must be a boolean or "mixed"'));
      }
    });

    test('selected attribute', () async {
      final page = t.page;
      await page.setContent('''
    <table>
      <tr aria-selected="true">
        <td>Row</td>
      </tr>
      <tr>
        <td>Row 2</td>
      </tr>
    </table>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - row
    - row
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - row [selected]
    - row
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - row [selected=true]
    - row [selected=false]
  ''');

      await expectLocator(page.locator('table'), timeout: _kConfigTimeout)
          .toMatchAriaSnapshot('''
    - table:
      - rowgroup:
        - row [selected=true]
        - row [selected=false]
  ''');

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - row [selected=false]
      - row [selected=false]
    '''));
        expect(_stripAnsi('$e'),
            contains('''expect(page).toMatchAriaSnapshot(expected) failed

Timeout: 1000ms
- Expected  - 2
+ Received  + 6

- - row [selected=false]
- - row [selected=false]
+ - table:
+   - rowgroup:
+     - row "Row" [selected]:
+       - cell "Row"
+     - row "Row 2":
+       - cell "Row 2"

Call log:
'''));
      }

      {
        final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
      - row [selected=invalid]
    '''));
        expect(_stripAnsi('$e'), contains(' attribute must be a boolean'));
      }
    });

    test('integration test', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Microsoft</h1>
    <div>Open source projects and samples from Microsoft</div>
    <ul>
      <li>
        <details>
          <summary>
            Verified
          </summary>
          <div>
            <div>
              <p>
                We've verified that the organization <strong>microsoft</strong> controls the domain:
              </p>
              <ul>
                <li class="mb-1">
                  <strong>opensource.microsoft.com</strong>
                </li>
              </ul>
              <div>
                <a href="about: blank">Learn more about verified organizations</a>
              </div>
            </div>
          </div>
        </details>
      </li>
      <li>
        <a href="about:blank">
          <summary title="Label: GitHub Sponsor">Sponsor</summary>
        </a>
      </li>
    </ul>''');

      await _expect(page).toMatchAriaSnapshot('''
    - heading "Microsoft"
    - text: Open source projects and samples from Microsoft
    - list:
      - listitem:
        - group: Verified
      - listitem:
        - link "Sponsor"
  ''');
    });

    test('integration test 2', () async {
      final page = t.page;
      await page.setContent('''
    <div>
      <header>
        <h1>todos</h1>
        <input placeholder="What needs to be done?">
      </header>
    </div>''');
      await _expect(page).toMatchAriaSnapshot('''
    - heading "todos"
    - textbox "What needs to be done?"
  ''');
    });

    test('expected formatter', () async {
      final page = t.page;
      await page.setContent('''
    <div>
      <header>
        <h1>todos</h1>
        <input placeholder="What needs to be done?">
        <button>Time 15:30</button>
      </header>
    </div>''');
      final error = await errorOf(_expect(page, 1).toMatchAriaSnapshot('''
    - heading "todos"
    - textbox "Wrong text"
  '''));

      // Note that error message should not contain any regular expressions,
      // unlike the baseline generated by --update-snapshots.
      expect(_stripAnsi('$error'),
          contains('''expect(page).toMatchAriaSnapshot(expected) failed

Timeout: 1ms
- Expected  - 2
+ Received  + 4

- - heading "todos"
- - textbox "Wrong text"
+ - banner:
+   - heading "todos" [level=1]
+   - textbox "What needs to be done?"
+   - button "Time 15:30"

Call log:
'''));
    });

    test('should unpack escaped names', () async {
      final page = t.page;
      {
        await page.setContent('''
      <button>Click: me</button>
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - 'button "Click: me"'
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - 'button /Click: me/'
    ''');
      }

      {
        await page.setContent('''
      <button>Click / me</button>
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - button "Click / me"
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - button /Click \/ me/
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - 'button /Click \/ me/'
    ''');
      }

      {
        await page.setContent('''
      <button>Click " me</button>
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - button "Click \" me"
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - button /Click " me/
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - button /Click \" me/
    ''');
      }

      {
        await page.setContent(r'''
      <button>Click \ me</button>
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - button "Click \\ me"
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - button /Click \\ me/
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - 'button /Click \\ me/'
    ''');
      }

      {
        await page.setContent('''
      <button>Click ' me</button>
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - 'button "Click '' me"'
    ''');
      }

      {
        await page.setContent('''
      <h1>heading "name" [level=1]</h1>
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - heading "heading \"name\" [level=1]" [level=1]
    ''');
      }

      {
        await page.setContent(r'''
      <h1>heading \" [level=2]</h1>
    ''');
        await _expect(page).toMatchAriaSnapshot(r'''
      - |
          heading    "heading \\\" [level=2]" [
             level  =   1   ]
    ''');
      }
    });

    test('should report error in YAML', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      heading "title"
    '''));
        expect(_stripAnsi('$error'),
            r'''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "heading \"title\""
Error: Aria snapshot must be a YAML sequence, elements starting with " -"

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading: a:
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading: a:"
Error: Nested mappings are not allowed in compact mappings at line 1, column 12:

- heading: a:
           ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }
    });

    test('should report error in YAML keys', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading "title
    '''));
        expect(_stripAnsi('$error'),
            r'''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading \"title"
Error: Unterminated string:

heading "title
              ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading /title
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading /title"
Error: Unterminated regex:

heading /title
              ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading [level=a]
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading [level=a]"
Error: Value of "level" attribute must be a number:

heading [level=a]
               ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading [expanded=FALSE]
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading [expanded=FALSE]"
Error: Value of "expanded" attribute must be a boolean:

heading [expanded=FALSE]
                  ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading [checked=foo]
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading [checked=foo]"
Error: Value of "checked" attribute must be a boolean or "mixed":

heading [checked=foo]
                 ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading [level=]
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading [level=]"
Error: Value of "level" attribute must be a number:

heading [level=]
               ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading [bogus]
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading [bogus]"
Error: Unsupported attribute [bogus]:

heading [bogus]
         ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }

      {
        final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
      - heading invalid
    '''));
        expect(_stripAnsi('$error'),
            '''expect(page).toMatchAriaSnapshot(expected) failed

Expected: "- heading invalid"
Error: Unexpected input:

heading invalid
        ^

Call log:
  - Expect "toMatchAriaSnapshot" with timeout 10000ms
''');
      }
    });

    test('call log should contain actual snapshot', () async {
      final page = t.page;
      await page.setContent('<h1>todos</h1>');
      final error = await errorOf(_expect(page, 3000).toMatchAriaSnapshot('''
    - heading "wrong"
  '''));

      expect(_stripAnsi('$error'),
          contains('unexpected value "- heading "todos" [level=1]"'));
    });

    test('should parse attributes', () async {
      final page = t.page;
      {
        await page.setContent('''
      <button aria-pressed="mixed">hello world</button>
    ''');
        await _expect(page).toMatchAriaSnapshot('''
      - button [pressed=mixed ]
    ''');
      }

      {
        await page.setContent('''
      <h2>hello world</h2>
    ''');
        await expectLocator(page.locator('body'), timeout: _kConfigTimeout)
            .not
            .toMatchAriaSnapshot('''
      - heading [level =  -3 ]
    ''');
      }
    });

    test('should not unshift actual template text', () async {
      final page = t.page;
      await page.setContent('''
    <h1>title</h1>
    <h1>title 2</h1>
  ''');
      final error = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
        - heading "title" [level=1]
    - heading "title 2" [level=1]
  '''));
      expect(_stripAnsi('$error'), contains('''
    - heading "title" [level=1]
- heading "title 2" [level=1]'''));
    });

    test('should not match what is not matched', () async {
      final page = t.page;
      await page.setContent('<p>Text</p>');
      final error = await errorOf(_expect(page).toMatchAriaSnapshot('''
    - paragraph:
      - button "bogus"
  '''));
      expect(_stripAnsi('$error'), contains('''
- - paragraph:
-   - button "bogus"
+ - paragraph: Text'''));
    });

    test('should match url', () async {
      final page = t.page;
      await page.setContent('''
    <a href='https://example.com'>Link</a>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - link:
      - /url: /.*example.com/
  ''');
    });

    test('should detect unexpected children: equal', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>One</li>
      <li>Two</li>
      <li>Three</li>
    </ul>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - list:
      - listitem: "One"
      - listitem: "Three"
  ''');

      final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
    - list:
      - /children: equal
      - listitem: "One"
      - listitem: "Three"
  '''));

      expect(_stripAnsi('$e'),
          contains('expect(page).toMatchAriaSnapshot(expected) failed'));
      expect(_stripAnsi('$e'), contains('+   - listitem: Two'));
    });

    test('should detect unexpected children: deep-equal', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>
        <ul>
          <li>1.1</li>
          <li>1.2</li>
        </ul>
      </li>
    </ul>
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - list:
      - listitem:
        - list:
          - listitem: 1.1
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - list:
      - /children: equal
      - listitem:
        - list:
          - listitem: 1.1
  ''');

      final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
    - list:
      - /children: deep-equal
      - listitem:
        - list:
          - listitem: 1.1
  '''));

      expect(_stripAnsi('$e'),
          contains('expect(page).toMatchAriaSnapshot(expected) failed'));
      expect(_stripAnsi('$e'), contains('+       - listitem: "1.2"'));
    });

    test('should allow restoring contain mode inside deep-equal', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>
        <ul>
          <li>1.1</li>
          <li>1.2</li>
        </ul>
      </li>
    </ul>
  ''');

      final e = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
    - list:
      - /children: deep-equal
      - listitem:
        - list:
          - listitem: 1.1
  '''));

      expect(_stripAnsi('$e'),
          contains('expect(page).toMatchAriaSnapshot(expected) failed'));
      expect(_stripAnsi('$e'), contains('+       - listitem: "1.2"'));

      await _expect(page).toMatchAriaSnapshot('''
    - list:
      - /children: deep-equal
      - listitem:
        - list:
          - /children: contain
          - listitem: 1.1
  ''');
    });

    // https://github.com/microsoft/playwright/issues/36456
    test('top-level deep-equal', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>
        <ul>
          <li>1.1</li>
          <li>1.2</li>
        </ul>
      </li>
    </ul>
  ''');

      final error = await errorOf(_expect(page, 1000).toMatchAriaSnapshot('''
    - /children: deep-equal
    - list
  '''));

      expect(
          _stripAnsi('$error'),
          contains('''
- - /children: deep-equal
- - list
+ - list:
+   - listitem:
+     - list:
+       - listitem: "1.1"
+       - listitem: "1.2"
  '''
              .trim()));
    });

    // https://github.com/microsoft/playwright/issues/40079
    test(
        'generated snapshot includes text children when name is longer than text',
        () async {
      final page = t.page;
      await page.setContent('''
    <section>
      <div role="progressbar" aria-label="Alpha Beta" aria-valuenow="7" aria-valuemin="0" aria-valuemax="10">
        <span>Alpha</span>
        <span>7</span>
      </div>
    </section>
  ''');
      await expectLocator(page.locator('section'), timeout: _kConfigTimeout)
          .toMatchAriaSnapshot('''
    - /children: deep-equal
    - progressbar "Alpha Beta": Alpha 7
  ''');
    });

    test('treat bad regex as a string', () async {
      final page = t.page;
      await page.setContent('<a href="/foo">Log in</a>');
      final error = await errorOf(_expect(page, 1).toMatchAriaSnapshot('''
    - link "Log in":
      - /url: /[a/
  '''));
      expect(_stripAnsi('$error'),
          contains('expect(page).toMatchAriaSnapshot(expected) failed'));
      expect(_stripAnsi('$error'), contains('-   - /url: /[a/'));
      expect(_stripAnsi('$error'), contains('+   - /url: /foo'));
    });

    // https://github.com/microsoft/playwright/issues/34839
    test('invalid attribute', () async {
      final page = t.page;
      await page.setContent('''
    <input type="text" aria-label="Email" aria-invalid="true" value="not-an-email">
    <input type="text" aria-label="Name" value="Alice">
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - textbox "Email" [invalid]: not-an-email
    - textbox "Name": Alice
  ''');

      await _expect(page).toMatchAriaSnapshot('''
    - textbox "Email" [invalid=true]: not-an-email
    - textbox "Name" [invalid=false]: Alice
  ''');

      // `aria-invalid="grammar"` and `aria-invalid="spelling"` surface their underlying value.
      await page.setContent('''
    <input type="text" aria-label="Bio" aria-invalid="grammar">
    <input type="text" aria-label="Note" aria-invalid="spelling">
  ''');
      await _expect(page).toMatchAriaSnapshot('''
    - textbox "Bio" [invalid=grammar]
    - textbox "Note" [invalid=spelling]
  ''');

      // A `grammar` value is distinct from a plain `true` invalid state.
      final error = await errorOf(_expect(page, 1).toMatchAriaSnapshot('''
    - textbox "Bio" [invalid]
  '''));
      expect(_stripAnsi('$error'), contains('[invalid=grammar]'));

      // Any other non-false value falls back to `true`.
      await page.setContent(
          '<input type="text" aria-label="Zip" aria-invalid="garbage">');
      await _expect(page).toMatchAriaSnapshot('''
    - textbox "Zip" [invalid]
  ''');
    });
  });
}
