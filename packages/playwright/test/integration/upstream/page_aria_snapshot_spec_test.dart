// Porte de tests/page/page-aria-snapshot.spec.ts.
//
// O `checkAndMatchSnapshot` do upstream usa `expect.soft`; aqui as duas
// comparacoes sao duras, na mesma ordem. `unshift` e o de
// tests/config/utils.ts e `toContainYaml` e o matcher de tests/page/pageTest.ts,
// portados como helpers locais. O `codicon.css` (e a fonte) vem sem mudanca de
// tests/assets.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// tests/config/utils.ts#unshift.
String unshift(String snapshot) {
  final lines = snapshot.split('\n');
  var whitespacePrefixLength = 100;
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final match = RegExp(r'^(\s*)').firstMatch(line);
    if (match != null && match[1]!.length < whitespacePrefixLength) {
      whitespacePrefixLength = match[1]!.length;
    }
  }
  return lines
      .where((t) => t.trim().isNotEmpty)
      .map((line) => line.substring(whitespacePrefixLength))
      .join('\n');
}

/// O matcher `toContainYaml` de tests/page/pageTest.ts.
void expectContainYaml(String received, String expected) {
  final trimmed = expected.split('\n').where((a) => a.trim().isNotEmpty);
  final maxPrefixLength = trimmed
      .map((line) => RegExp(r'^\s*').firstMatch(line)![0]!.length)
      .reduce((a, b) => a < b ? a : b);
  final trimmedExpected =
      trimmed.map((line) => line.substring(maxPrefixLength)).join('\n');
  expect(received, contains(trimmedExpected));
}

Future<void> checkAndMatchSnapshot(Locator locator, String snapshot) async {
  expect(await locator.ariaSnapshot(), unshift(snapshot));
  await expectLocator(locator).toMatchAriaSnapshot(snapshot);
}

void main() {
  pageSpecs('page-aria-snapshot.spec.ts', (t) {
    test('should snapshot', () async {
      final page = t.page;
      await page.setContent('<h1>title</h1>');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - heading "title" [level=1]
  ''');
    });

    test('should snapshot list', () async {
      final page = t.page;
      await page.setContent('''
    <h1>title</h1>
    <h1>title 2</h1>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - heading "title" [level=1]
    - heading "title 2" [level=1]
  ''');
    });

    test('should snapshot list with accessible name', () async {
      final page = t.page;
      await page.setContent('''
    <ul aria-label="my list">
      <li>one</li>
      <li>two</li>
    </ul>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - list "my list":
      - listitem: one
      - listitem: two
  ''');
    });

    test('should snapshot complex', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>
        <a href='about:blank'>link</a>
      </li>
    </ul>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - list:
      - listitem:
        - link "link":
          - /url: about:blank
  ''');
    });

    test('should allow text nodes', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Microsoft</h1>
    <div>Open source projects and samples from Microsoft</div>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - heading "Microsoft" [level=1]
    - text: Open source projects and samples from Microsoft
  ''');
    });

    test('should snapshot details visibility', () async {
      final page = t.page;
      await page.setContent('''
    <details>
      <summary>Summary</summary>
      <div>Details</div>
    </details>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - group: Summary
  ''');
    });

    test('should snapshot integration', () async {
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

      await checkAndMatchSnapshot(page.locator('body'), '''
    - heading "Microsoft" [level=1]
    - text: Open source projects and samples from Microsoft
    - list:
      - listitem:
        - group: Verified
      - listitem:
        - link "Sponsor":
          - /url: about:blank
  ''');
    });

    test('should support multiline text', () async {
      final page = t.page;
      await page.setContent('''
    <p>
      Line 1
      Line 2
      Line 3
    </p>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - paragraph: Line 1 Line 2 Line 3
  ''');
      await expectLocator(page.locator('body')).toMatchAriaSnapshot('''
    - paragraph: |
          Line 1
          Line 2
          Line 3
  ''');
    });

    test('should concatenate span text', () async {
      final page = t.page;
      await page.setContent('''
    <span>One</span> <span>Two</span> <span>Three</span>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - text: One Two Three
  ''');
    });

    test('should concatenate span text 2', () async {
      final page = t.page;
      await page.setContent('''
    <span>One </span><span>Two </span><span>Three</span>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - text: One Two Three
  ''');
    });

    test('should concatenate div text with spaces', () async {
      final page = t.page;
      await page.setContent('''
    <div>One</div><div>Two</div><div>Three</div>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - text: One Two Three
  ''');
    });

    test('should include pseudo in text', () async {
      final page = t.page;
      await page.setContent('''
    <style>
      span:before {
        content: 'world';
      }
      div:after {
        content: 'bye';
      }
    </style>
    <a href="about:blank">
      <span>hello</span>
      <div>hello</div>
    </a>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "worldhello hellobye":
      - /url: about:blank
  ''');
    });

    test('should not include hidden pseudo in text', () async {
      final page = t.page;
      await page.setContent('''
    <style>
      span:before {
        content: 'world';
        display: none;
      }
      div:after {
        content: 'bye';
        visibility: hidden;
      }
    </style>
    <a href="about:blank">
      <span>hello</span>
      <div>hello</div>
    </a>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "hello hello":
      - /url: about:blank
  ''');
    });

    test('should include new line for block pseudo', () async {
      final page = t.page;
      await page.setContent('''
    <style>
      span:before {
        content: 'world';
        display: block;
      }
      div:after {
        content: 'bye';
        display: block;
      }
    </style>
    <a href="about:blank">
      <span>hello</span>
      <div>hello</div>
    </a>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "world hello hello bye":
      - /url: about:blank
  ''');
    });

    test('should work with slots', () async {
      final page = t.page;
      // Text "foo" is assigned to the slot, should not be used twice.
      await page.setContent('''
    <button><div>foo</div></button>
    <script>
      (() => {
        const container = document.querySelector('div');
        const shadow = container.attachShadow({ mode: 'open' });
        const slot = document.createElement('slot');
        shadow.appendChild(slot);
      })();
    </script>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - button "foo"
  ''');

      // Text "foo" is assigned to the slot, should be used instead of slot content.
      await page.setContent('''
    <div>foo</div>
    <script>
      (() => {
        const container = document.querySelector('div');
        const shadow = container.attachShadow({ mode: 'open' });
        const button = document.createElement('button');
        shadow.appendChild(button);
        const slot = document.createElement('slot');
        button.appendChild(slot);
        const span = document.createElement('span');
        span.textContent = 'pre';
        slot.appendChild(span);
      })();
    </script>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - button "foo"
  ''');

      // Nothing is assigned to the slot, should use slot content.
      await page.setContent('''
    <div></div>
    <script>
      (() => {
        const container = document.querySelector('div');
        const shadow = container.attachShadow({ mode: 'open' });
        const button = document.createElement('button');
        shadow.appendChild(button);
        const slot = document.createElement('slot');
        button.appendChild(slot);
        const span = document.createElement('span');
        span.textContent = 'pre';
        slot.appendChild(span);
      })();
    </script>
  ''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - button "pre"
  ''');
    });

    test('should snapshot inner text', () async {
      final page = t.page;
      await page.setContent('''
    <div role="listitem">
      <div>
        <div>
          <span title="a.test.ts">a.test.ts</span>
        </div>
        <div>
          <button title="Run"></button>
          <button title="Show source"></button>
          <button title="Watch"></button>
        </div>
      </div>
    </div>
    <div role="listitem">
      <div>
        <div>
          <span title="snapshot">snapshot</span>
        </div>
        <div class="ui-mode-list-item-time">30ms</div>
        <div>
          <button title="Run"></button>
          <button title="Show source"></button>
          <button title="Watch"></button>
        </div>
      </div>
    </div>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - listitem:
      - text: a.test.ts
      - button "Run"
      - button "Show source"
      - button "Watch"
    - listitem:
      - text: snapshot 30ms
      - button "Run"
      - button "Show source"
      - button "Watch"
  ''');
    });

    test('should include pseudo codepoints', () async {
      final page = t.page;
      await page.goto(t.server.EMPTY_PAGE);
      await page.setContent('''
    <link href="codicon.css" rel="stylesheet" />
    <p class='codicon codicon-check'>hello</p>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - paragraph: hello
  ''');
    });

    test('check aria-hidden text', () async {
      final page = t.page;
      await page.setContent('''
    <p>
      <span>hello</span>
      <span aria-hidden="true">world</span>
    </p>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - paragraph: hello
  ''');
    });

    test('should ignore presentation and none roles', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li role='presentation'>hello</li>
      <li role='none'>world</li>
    </ul>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - list: hello world
  ''');
    });

    test(
        'should treat input value as text in templates, but not for checkbox/radio/file',
        () async {
      final page = t.page;
      await page.setContent('''
    <input value='hello world'>
    <input type=file>
    <input type=checkbox checked>
    <input type=radio checked>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - textbox: hello world
    - button "Choose File"
    - checkbox [checked]
    - radio [checked]
  ''');
    });

    test('should not use on as checkbox value', () async {
      final page = t.page;
      await page.setContent('''
    <input type='checkbox'>
    <input type='radio'>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - checkbox
    - radio
  ''');
    });

    test('should respect aria-owns', () async {
      final page = t.page;
      await page.setContent('''
    <a href='about:blank' aria-owns='input p'>
      <div role='region'>Link 1</div>
    </a>
    <a href='about:blank' aria-owns='input p'>
      <div role='region'>Link 2</div>
    </a>
    <input id='input' value='Value'>
    <p id='p'>Paragraph</p>
  ''');

      // - Different from Chrome DevTools which attributes ownership to the last element.
      // - CDT also does not include non-owned children in accessible name.
      // - Disregarding these as aria-owns can't suggest multiple parts by spec.
      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "Link 1 Value Paragraph":
      - /url: about:blank
      - region: Link 1
      - textbox: Value
      - paragraph: Paragraph
    - link "Link 2 Value Paragraph":
      - /url: about:blank
      - region: Link 2
  ''');
    });

    test('should be ok with circular ownership', () async {
      final page = t.page;
      await page.setContent('''
    <a href='about:blank' id='parent'>
      <div role='region' aria-owns='parent'>Hello</div>
    </a>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "Hello":
      - /url: about:blank
      - region: Hello
  ''');
    });

    test('should escape yaml text in text nodes', () async {
      final page = t.page;
      await page.setContent(r'''
    <details>
      <summary>one: <a href="#">link1</a> "two <a href="#">link2</a> 'three <a href="#">link3</a> `four</summary>
    </details>
    <ul>
      <a href="#">one</a>,<a href="#">two</a>
      (<a href="#">three</a>)
      {<a href="#">four</a>}
      [<a href="#">five</a>]
    </ul>
    <div>[Select all]</div>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), r'''
    - group:
      - text: "one:"
      - link "link1":
        - /url: "#"
      - text: "\"two"
      - link "link2":
        - /url: "#"
      - text: "'three"
      - link "link3":
        - /url: "#"
      - text: "`four"
    - list:
      - link "one":
        - /url: "#"
      - text: ","
      - link "two":
        - /url: "#"
      - text: (
      - link "three":
        - /url: "#"
      - text: ") {"
      - link "four":
        - /url: "#"
      - text: "} ["
      - link "five":
        - /url: "#"
      - text: "]"
    - text: "[Select all]"
  ''');
    });

    test('should normalize whitespace', () async {
      final page = t.page;
      await page.setContent('''
    <details>
      <summary> one  \n two <a href="#"> link &nbsp;\n  1 </a> </summary>
    </details>
    <input value='  hello   &nbsp; world '>
    <button>hello­​world</button>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - group:
      - text: one two
      - link "link 1":
        - /url: "#"
    - textbox: hello world
    - button "helloworld"
  ''');

      // Weird whitespace in the template should be normalized.
      await expectLocator(page.locator('body')).toMatchAriaSnapshot('''
    - group:
      - text: |
          one
          two
      - link "  link     1 ":
        - /url: "#"
    - textbox:        hello  world
    - button "he­lloworld​"
  ''');
    });

    test('should handle long strings', () async {
      final page = t.page;
      final s = 'a' * 10000;
      await page.setContent('''
    <a href='about:blank'>
      <div role='region'>$s</div>
    </a>
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link:
      - /url: about:blank
      - region: $s
  ''');
    });

    test('should escape special yaml characters', () async {
      final page = t.page;
      await page.setContent('''
    <a href="#">@hello</a>@hello
    <a href="#">]hello</a>]hello
    <a href="#">hello\n</a>
    hello\n<a href="#">\n hello</a>\n hello
    <a href="#">#hello</a>#hello
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "@hello":
      - /url: "#"
    - text: "@hello"
    - link "]hello":
      - /url: "#"
    - text: "]hello"
    - link "hello":
      - /url: "#"
    - text: hello
    - link "hello":
      - /url: "#"
    - text: hello
    - link "#hello":
      - /url: "#"
    - text: "#hello"
  ''');
    });

    test('should escape special yaml values', () async {
      final page = t.page;
      await page.setContent('''
    <a href="#">true</a>False
    <a href="#">NO</a>yes
    <a href="#">y</a>N
    <a href="#">on</a>Off
    <a href="#">null</a>NULL
    <a href="#">123</a>123
    <a href="#">-1.2</a>-1.2
    <a href="#">-</a>-
    <input type=text value="555">
  ''');

      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "true":
      - /url: "#"
    - text: "False"
    - link "NO":
      - /url: "#"
    - text: "yes"
    - link "y":
      - /url: "#"
    - text: "N"
    - link "on":
      - /url: "#"
    - text: "Off"
    - link "null":
      - /url: "#"
    - text: "NULL"
    - link "123":
      - /url: "#"
    - text: "123"
    - link "-1.2":
      - /url: "#"
    - text: "-1.2"
    - link "-":
      - /url: "#"
    - text: "-"
    - textbox: "555"
  ''');
    });

    test('should not report textarea textContent', () async {
      final page = t.page;
      await page.setContent('<textarea>Before</textarea>');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - textbox: Before
  ''');
      await page.evaluate('''() => {
    document.querySelector('textarea').value = 'After';
  }''');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - textbox: After
  ''');
    });

    test('should not show visible children of hidden elements', () async {
      final page = t.page;
      await page.setContent('''
    <div style="visibility: hidden;">
      <div style="visibility: visible;">
        <button>Button</button>
      </div>
    </div>
  ''');

      expect(await page.locator('body').ariaSnapshot(), '');
    });

    test('should not show unhidden children of aria-hidden elements', () async {
      final page = t.page;
      await page.setContent('''
    <div aria-hidden="true">
      <div aria-hidden="false">
        <button>Button</button>
      </div>
    </div>
  ''');

      expect(await page.locator('body').ariaSnapshot(), '');
    });

    test('should snapshot placeholder when different from the name', () async {
      final page = t.page;
      await page.setContent('''
    <input placeholder="Placeholder">
  ''');
      expectContainYaml(await page.locator('body').ariaSnapshot(), '''
    - textbox "Placeholder"
  ''');

      await page.setContent('''
    <input placeholder="Placeholder" aria-label="Label">
  ''');
      expectContainYaml(await page.locator('body').ariaSnapshot(), '''
    - textbox "Label":
      - /placeholder: Placeholder
  ''');
    });

    test('match values both against regex and string', () async {
      final page = t.page;
      await page.setContent('<a href="/auth?r=/">Log in</a>');
      await checkAndMatchSnapshot(page.locator('body'), '''
    - link "Log in":
      - /url: /auth?r=/
  ''');
    });

    test('auto-waits the locator and does not include iframes', () async {
      final page = t.page;
      await page.setContent('''
    <div>Hello</div>
  ''');

      final snapshotPromise = page.locator('#target').ariaSnapshot();
      await page.waitForTimeout(const Duration(milliseconds: 2000));
      await page.setContent('''
    <div id=target>
      Hello
      <iframe srcdoc="<ul><li>Item 1</li><li>Item 2</li></ul>"></iframe>
    </div>
  ''');
      expectContainYaml(await snapshotPromise, '''
    - text: Hello
  ''');
    });

    test('should limit depth', () async {
      final page = t.page;
      await page.setContent('''
    <ul id=target>
      <li>item2</li>
      <li>
        <ul>
          <li>item3</li>
        </ul>
      </li>
    </ul>
  ''');

      final snapshot = await page.locator('#target').ariaSnapshot(depth: 1);
      expectContainYaml(snapshot, '''
    - list:
      - listitem: item2
      - listitem
  ''');
    });

    test('should snapshot a locator inside an iframe', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Main Page</h1>
    <iframe srcdoc="<ul><li>Item 1</li><li>Item 2</li></ul>"></iframe>
  ''');

      final list = page.frames()[1].locator('ul');
      final snapshot = await list.ariaSnapshot();
      expectContainYaml(snapshot, '''
    - list:
      - listitem: Item 1
      - listitem: Item 2
  ''');
    });

    test('should include frames on frameset pages', () async {
      final page = t.page;
      t.server.setRoute('/frameset.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write(
            '<frameset cols="50%,50%"><frame src="/frames/frame.html"><frame src="/frames/frame.html"></frameset>');
        await res.close();
      });
      await page.goto('${t.server.PREFIX}/frameset.html');
      // Like iframes, frames are listed in the snapshot, but their content is not included.
      expect(
          await page.ariaSnapshot(timeout: const Duration(milliseconds: 3000)),
          unshift('''
    - iframe
    - iframe
  '''));
    });

    test('should snapshot a locator inside a frameset frame', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/frameset.html');
      await checkAndMatchSnapshot(
          page.frameLocator('frame').first.locator('body'), '''
    - text: Hi, I'm frame
  ''');
    });

    test('should snapshot with box from page', () async {
      final page = t.page;
      await page.setContent('''
    <button style="position:absolute;left:100px;top:50px;width:80px;height:40px;margin:0;padding:0;border:0;">click</button>
  ''');

      final snapshot = await page.ariaSnapshot(boxes: true);
      expect(snapshot, '- button "click" [box=100,50,80,40]');
    });

    test('should snapshot with box from locator', () async {
      final page = t.page;
      await page.setContent('''
    <div style="position:absolute;left:10px;top:20px;width:200px;height:100px;">
      <button style="position:absolute;left:5px;top:5px;width:60px;height:30px;margin:0;padding:0;border:0;">ok</button>
    </div>
  ''');

      final snapshot = await page.locator('div').ariaSnapshot(boxes: true);
      expect(snapshot, '- button "ok" [box=15,25,60,30]');
    });

    test('should not include box when option is omitted', () async {
      final page = t.page;
      await page.setContent('<button>click</button>');
      final snapshot = await page.ariaSnapshot();
      expect(snapshot, isNot(matches(RegExp(r'\[box='))));
    });
  });
}
