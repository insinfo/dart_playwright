// Porte de tests/page/page-aria-snapshot-ai.spec.ts.
//
// O helper `snapshotForAI` do upstream e `page.ariaSnapshot({ mode: 'ai' })`;
// aqui e `page.ariaSnapshot(mode: AriaSnapshotMode.ai)`. `toContainYaml` e o
// matcher de tests/page/pageTest.ts e `unshift` o de tests/config/utils.ts,
// portados como helpers locais. As anotacoes de issue do upstream
// (`it.info().annotations`, `annotation:`) viram comentarios.
import 'dart:convert';
import 'dart:math' as math;

import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

Future<String> snapshotForAI(Page page, {int? depth, Duration? timeout}) => page
    .ariaSnapshot(mode: AriaSnapshotMode.ai, depth: depth, timeout: timeout);

/// tests/page/pageTest.ts#toContainYaml.
void expectContainYaml(String received, String expected) {
  final trimmed =
      expected.split('\n').where((a) => a.trim().isNotEmpty).toList();
  final maxPrefixLength = trimmed
      .map((line) => RegExp(r'^\s*').firstMatch(line)![0]!.length)
      .reduce(math.min);
  final trimmedExpected =
      trimmed.map((line) => line.substring(maxPrefixLength)).join('\n');
  expect(received, contains(trimmedExpected));
}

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

/// The message of the error [future] fails with, as upstream's
/// `.catch(e => e)` followed by `error.message`.
Future<String> errorMessage(Future<Object?> future) async {
  try {
    await future;
  } on PlaywrightException catch (error) {
    return error.message;
  } catch (error) {
    return '$error';
  }
  fail('expected an error');
}

void main() {
  pageSpecs('page-aria-snapshot-ai.spec.ts', (t) {
    test('should generate refs', () async {
      final page = t.page;
      await page.setContent('''
    <button>One</button>
    <button>Two</button>
    <button>Three</button>
  ''');

      final snapshot1 = await snapshotForAI(page);
      expectContainYaml(snapshot1, '''
    - generic [active] [ref=e1]:
      - button "One" [ref=e2]
      - button "Two" [ref=e3]
      - button "Three" [ref=e4]
  ''');
      await expectLocator(page.locator('aria-ref=e2')).toHaveText('One');
      await expectLocator(page.locator('aria-ref=e3')).toHaveText('Two');
      await expectLocator(page.locator('aria-ref=e4')).toHaveText('Three');

      await page.locator('aria-ref=e3').evaluate('''(e) => {
        e.textContent = 'Not Two';
      }''');

      final snapshot2 = await snapshotForAI(page);
      expectContainYaml(snapshot2, '''
    - generic [active] [ref=e1]:
      - button "One" [ref=e2]
      - button "Not Two" [ref=e5]
      - button "Three" [ref=e4]
  ''');
    });

    test('should list iframes', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Hello</h1>
    <iframe name="foo" src="data:text/html,<h1>World</h1>">
  ''');

      final snapshot1 = await snapshotForAI(page);
      expect(snapshot1, contains('- iframe'));

      final frameSnapshot =
          await page.frameLocator('iframe').locator('body').ariaSnapshot();
      expect(frameSnapshot, '- heading "World" [level=1]');
    });

    test('should snapshot a locator inside an iframe', () async {
      final page = t.page;
      await page.setContent('''
    <h1>Main Page</h1>
    <iframe srcdoc="<ul><li>Item 1</li><li>Item 2</li></ul>"></iframe>
  ''');

      final list = page.frames()[1].locator('ul');
      final snapshot = await list.ariaSnapshot(mode: AriaSnapshotMode.ai);
      expectContainYaml(snapshot, '''
    - list [ref=f1e1]:
      - listitem [ref=f1e2]: Item 1
      - listitem [ref=f1e3]: Item 2
  ''');
    });

    test('should limit depth across iframe boundary', () async {
      final page = t.page;
      await page.setContent('''
    <nav>
      <iframe srcdoc="<ul><li><button>Deep</button></li></ul>"></iframe>
    </nav>
  ''');

      final snapshot = await snapshotForAI(page, depth: 3);
      expectContainYaml(snapshot, '''
    - navigation [ref=e2]:
      - iframe [ref=e3]:
        - list [ref=f1e2]:
          - listitem [ref=f1e3]
  ''');
      expect(snapshot, isNot(contains('button')));
    });

    test('should stitch all frame snapshots', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/nested-frames.html');
      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - iframe [ref=e2]:
        - generic [ref=f1e1]:
          - iframe [ref=f1e2]:
            - generic [ref=f3e1]: Hi, I'm frame
          - iframe [ref=f1e3]:
            - generic [ref=f4e1]: Hi, I'm frame
      - iframe [ref=e3]:
        - generic [ref=f2e1]: Hi, I'm frame
  ''');

      final href = await page
          .locator('aria-ref=e1')
          .evaluate('e => e.ownerDocument.defaultView.location.href');
      expect(href, '${t.server.PREFIX}/frames/nested-frames.html');

      final href2 = await page
          .locator('aria-ref=f1e2')
          .evaluate('e => e.ownerDocument.defaultView.location.href');
      expect(href2, '${t.server.PREFIX}/frames/two-frames.html');

      final href3 = await page
          .locator('aria-ref=f4e2')
          .evaluate('e => e.ownerDocument.defaultView.location.href');
      expect(href3, '${t.server.PREFIX}/frames/frame.html');

      {
        final resolved = await page.locator('aria-ref=e1').normalize();
        expect(resolved.toString(), "locator('body')");
      }
      {
        final resolved = await page.locator('aria-ref=f4e2').normalize();
        expect(resolved.toString(),
            r"""locator('iframe[name="2frames"]').contentFrame().locator('iframe[name="dos"]').contentFrame().getByText('Hi, I\'m frame')""");
      }
      {
        // Should tolerate .describe().
        final resolved =
            await page.locator('aria-ref=f3e2').describe('foo bar').normalize();
        expect(resolved.toString(),
            r"""locator('iframe[name="2frames"]').contentFrame().locator('iframe[name="uno"]').contentFrame().getByText('Hi, I\'m frame')""");
      }
      {
        final error =
            await errorMessage(page.locator('aria-ref=e1000').normalize());
        expect(error, contains('No element matching aria-ref=e1000'));
      }
    });

    test(
        'should re-number refs across navigations but not same-document navigations',
        () async {
      final page = t.page;
      t.server.setRoute('/one.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('<button>One</button>');
        await res.close();
      });
      t.server.setRoute('/two.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('<button>Two</button>');
        await res.close();
      });

      // The first committed document keeps the base seq, so the main frame has no prefix.
      await page.goto('${t.server.PREFIX}/one.html');
      final oneRef = RegExp(r'button "One" \[ref=(e\d+)\]')
          .firstMatch(await snapshotForAI(page))![1]!;
      await expectLocator(page.locator('aria-ref=$oneRef')).toHaveText('One');

      // Cross-document navigation re-numbers the main frame, so its refs gain a frame prefix.
      await page.goto('${t.server.PREFIX}/two.html');
      final twoRef = RegExp(r'button "Two" \[ref=(f\d+e\d+)\]')
          .firstMatch(await snapshotForAI(page))![1]!;
      await expectLocator(page.locator('aria-ref=$twoRef')).toHaveText('Two');

      // The stale ref from the previous document must not resolve against the new one.
      final error =
          await errorMessage(page.locator('aria-ref=$oneRef').normalize());
      expect(error, contains('No element matching aria-ref=$oneRef'));

      // Same-document navigation keeps refs intact.
      await page.evaluate("() => history.pushState({}, '', '/pushed.html')");
      expect(await snapshotForAI(page), contains('button "Two" [ref=$twoRef]'));
      await expectLocator(page.locator('aria-ref=$twoRef')).toHaveText('Two');
    });

    test('should persist iframe references', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li><iframe srcdoc="<button>button1</button>"></iframe></li>
      <li><iframe srcdoc="<button>button2</button>"></iframe></li>
    </ul>
  ''');
      expectContainYaml(await snapshotForAI(page), '''
    - list [ref=e2]:
      - listitem [ref=e3]:
        - iframe [ref=e4]:
          - button "button1" [ref=f1e2]
      - listitem [ref=e5]:
        - iframe [ref=e6]:
          - button "button2" [ref=f2e2]
  ''');

      await page.evaluate("() => document.querySelector('iframe').remove()");
      expectContainYaml(await snapshotForAI(page), '''
    - list [ref=e2]:
      - listitem [ref=e3]
      - listitem [ref=e5]:
        - iframe [ref=e6]:
          - button "button2" [ref=f2e2]
  ''');
      await expectLocator(page.locator('aria-ref=f2e2')).toHaveText('button2');

      await page.evaluate('''() => {
        const frame = document.createElement('iframe');
        frame.setAttribute('srcdoc', '<button>button1</button>');
        document.querySelector('li').appendChild(frame);
      }''');
      expectContainYaml(await snapshotForAI(page), '''
    - list [ref=e2]:
      - listitem [ref=e3]:
        - iframe [ref=e7]:
          - button "button1" [ref=f3e2]
      - listitem [ref=e5]:
        - iframe [ref=e6]:
          - button "button2" [ref=f2e2]
  ''');
      await expectLocator(page.locator('aria-ref=f3e2')).toHaveText('button1');
      await expectLocator(page.locator('aria-ref=f2e2')).toHaveText('button2');
    });

    test('should not generate refs for elements with pointer-events:none',
        () async {
      final page = t.page;
      await page.setContent('''
    <button style="pointer-events: none">no-ref</button>
    <div style="pointer-events: none">
      <button style="pointer-events: auto">with-ref</button>
    </div>
    <div style="pointer-events: none">
      <div style="pointer-events: initial">
        <button>with-ref</button>
      </div>
    </div>
    <div style="pointer-events: none">
      <div style="pointer-events: auto">
        <button>with-ref</button>
      </div>
    </div>
    <div style="pointer-events: auto">
      <div style="pointer-events: none">
        <button>no-ref</button>
      </div>
    </div>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - button "no-ref"
      - button "with-ref" [ref=e2]
      - button "with-ref" [ref=e4]
      - button "with-ref" [ref=e6]
      - generic [ref=e7]:
        - generic:
          - button "no-ref"
  ''');
    });

    test('emit generic roles for nodes w/o roles', () async {
      final page = t.page;
      await page.setContent('''
    <style>
    input {
      width: 0;
      height: 0;
      opacity: 0;
    }
    </style>
    <div>
      <label>
        <span>
          <input type="radio" value="Apple" checked="">
        </span>
        <span>Apple</span>
      </label>
      <label>
        <span>
          <input type="radio" value="Pear">
        </span>
        <span>Pear</span>
      </label>
      <label>
        <span>
          <input type="radio" value="Orange">
        </span>
        <span>Orange</span>
      </label>
    </div>
  ''');

      final snapshot = await snapshotForAI(page);

      expectContainYaml(snapshot, '''
    - generic [ref=e2]:
      - generic [ref=e3]:
        - generic [ref=e4]:
          - radio "Apple" [checked]
        - text: Apple
      - generic [ref=e5]:
        - generic [ref=e6]:
          - radio "Pear"
        - text: Pear
      - generic [ref=e7]:
        - generic [ref=e8]:
          - radio "Orange"
        - text: Orange
  ''');
    });

    test('should collapse generic nodes', () async {
      final page = t.page;
      await page.setContent('''
    <div>
      <div>
        <div>
          <button>Button</button>
        </div>
      </div>
    </div>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - button "Button" [ref=e5]
  ''');
    });

    test('should include cursor pointer hint', () async {
      final page = t.page;
      await page.setContent('''
    <button style="cursor: pointer">Button</button>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - button "Button" [ref=e2] [cursor=pointer]
  ''');
    });

    test('should not nest cursor pointer hints', () async {
      final page = t.page;
      await page.setContent('''
    <a style="cursor: pointer" href="about:blank">
      Link with a button
      <button style="cursor: pointer">Button</button>
    </a>
  ''');

      final snapshot = await snapshotForAI(page);
      // The link's name is redundant - "Link with a button" prints as text and "Button" as the button -
      // so it is dropped even though the node is clickable.
      expectContainYaml(snapshot, '''
    - link [ref=e2] [cursor=pointer]:
      - /url: about:blank
      - text: Link with a button
      - button "Button" [ref=e3]
  ''');
    });

    test('should omit names that just repeat printed descendant nodes',
        () async {
      final page = t.page;
      await page.setContent('''
    <h3><a style="cursor: pointer" href="/issues/1">Clipboard API</a></h3>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - heading [level=3] [ref=e2]:
      - link "Clipboard API" [ref=e3] [cursor=pointer]:
        - /url: /issues/1
  ''');
    });

    test('should omit redundant name when a contributing wrapper is collapsed',
        () async {
      final page = t.page;
      // The flex span contributes to the heading's name, but is then removed from the tree as a
      // single-child generic wrapper. Its contribution is fully represented by the link, so the
      // heading's name is still redundant.
      await page.setContent('''
    <h3><span style="display: flex"><a style="cursor: pointer" href="/issues/1">Clipboard API</a></span></h3>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - heading [level=3] [ref=e2]:
      - link "Clipboard API" [ref=e4] [cursor=pointer]:
        - /url: /issues/1
  ''');
    });

    test(
        'should omit redundant name when a contributor is a skipped leaf generic',
        () async {
      final page = t.page;
      // The outer span is not collapsed (its child is an element, not text), so it becomes a leaf
      // generic node that contributes to both names. The link's rendered name covers it, which in turn
      // makes the heading's name redundant.
      await page.setContent('''
    <h3><a style="cursor: pointer" href="/issues/1"><span><span>Clipboard API</span></span></a></h3>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - heading [level=3] [ref=e2]:
      - link "Clipboard API" [ref=e3] [cursor=pointer]:
        - /url: /issues/1
  ''');
    });

    test(
        'should keep the name when the contributing wrapper collapses into repeating text',
        () async {
      // Issue: https://github.com/microsoft/playwright/issues/41985
      final page = t.page;
      // The outer span is marked as represented while it still wraps the icon. Once the nameless
      // image is dropped, the span collapses into a lone text repeating the button's name and removes
      // itself, so the button must keep the name derived from it.
      await page.setContent('''
    <button>
      <span>
        <span>
          <svg focusable="false" tabindex="-1" aria-hidden="true" viewBox="0 0 448 512">
            <path d="M416 208H272V64c0-17.67-14.33-32-32-32h-32c-17.67 0-32 14.33-32 32v144H32c-17.67 0-32 14.33-32 32v32c0 17.67 14.33 32 32 32h144v144c0 17.67 14.33 32 32 32h32c17.67 0 32-14.33 32-32V304h144c17.67 0 32-14.33 32-32v-32c0-17.67-14.33-32-32-32z"/>
          </svg>
        </span>
        <span>Add New Item</span>
      </span>
    </button>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - button "Add New Item" [ref=e2]
  ''');
    });

    test('should keep names not derived from printed nodes', () async {
      final page = t.page;
      await page.setContent('''
    <h3 aria-label="Clipboard API issue"><a style="cursor: pointer" href="/issues/1">Clipboard API</a></h3>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - heading "Clipboard API issue" [level=3] [ref=e2]:
      - link "Clipboard API" [ref=e3] [cursor=pointer]:
        - /url: /issues/1
  ''');
    });

    test('should omit images without an accessible name', () async {
      final page = t.page;
      await page.setContent('''
    <img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA=">
    <img alt="A cat" src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA=">
    <img style="cursor: pointer" src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA=">
  ''');

      final snapshot = await snapshotForAI(page);
      // A nameless image that cannot be clicked carries no information and is omitted.
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - img "A cat" [ref=e3]
      - img [ref=e4] [cursor=pointer]
  ''');
      expect(snapshot, isNot(contains('[ref=e2]')));
    });

    test('should omit a nameless image nested inside a link', () async {
      final page = t.page;
      // The decorative image has no name, so it is dropped even though it sits inside a clickable link.
      await page.setContent('''
    <a style="cursor: pointer" href="/issue/1">Open issue <img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA="></a>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - link "Open issue" [ref=e2] [cursor=pointer]:
      - /url: /issue/1
  ''');
      expect(snapshot, isNot(contains('img')));
    });

    test('should keep icon-only clickable elements', () async {
      // Issue: https://github.com/microsoft/playwright/issues/42013
      final page = t.page;
      const icon =
          '<svg viewBox="0 0 1024 1024"><use xlink:href="#icon"></use></svg>';
      await page.setContent('''
    <div style="cursor: pointer" aria-haspopup="true"><i>$icon</i></div>
    <img style="cursor: pointer" src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA=">
    <a style="cursor: pointer" href="/target">$icon</a>
    <div onclick="void 0">$icon</div>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - generic [ref=e2] [cursor=pointer]
      - img [ref=e5] [cursor=pointer]
      - link [ref=e6] [cursor=pointer]:
        - /url: /target
  ''');
    });

    test('should omit leaf generic whose text is already in an ancestor name',
        () async {
      final page = t.page;
      // The inner element is block so it survives as its own generic node (an inline single-text span
      // would be collapsed into the link instead). It inherits the link's pointer cursor.
      await page.setContent('''
    <a style="cursor: pointer" href="/issues/15860"><div>[Feature] a dedicated clipboard API</div></a>
  ''');

      final snapshot = await snapshotForAI(page);
      // The link keeps its name, and the inner leaf generic that the name was computed from is dropped
      // because its text is already shown by the name.
      expectContainYaml(snapshot, '''
    - link "[Feature] a dedicated clipboard API" [ref=e2] [cursor=pointer]:
      - /url: /issues/15860
  ''');
      expect(snapshot, isNot(contains('[ref=e3]')));
    });

    test('should omit name-repeating generic behind a wrapper', () async {
      final page = t.page;
      // The leaf generic that repeats the link's name sits inside a nameless wrapper. Its text is
      // first inlined into the wrapper, which then faces the link and removes itself.
      await page.setContent('''
    <a style="cursor: pointer" href="/labels"><span style="display: inline-block"><span style="display: inline-block"><span>P3-collecting-feedback</span></span></span></a>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - link "P3-collecting-feedback" [ref=e2] [cursor=pointer]:
      - /url: /labels
  ''');
      expect(snapshot.split('P3-collecting-feedback'), hasLength(2));
    });

    test('should resolve refs of distilled-away nodes', () async {
      final page = t.page;
      await page.setContent('''
    <a style="cursor: pointer" href="/issues/15860"><div>[Feature] a dedicated clipboard API</div></a>
  ''');

      final snapshot = await snapshotForAI(page);
      // The inner leaf generic is distilled away, but its ref still resolves to the element.
      expect(snapshot, isNot(contains('[ref=e3]')));
      await expectLocator(page.locator('aria-ref=e3'))
          .toHaveText('[Feature] a dedicated clipboard API');
    });

    test('should not distill snapshots outside of ai mode', () async {
      final page = t.page;
      await page.setContent('''
    <h3><a href="/issues/1">Clipboard API</a></h3>
  ''');

      // The heading name would be dropped as redundant in ai mode; matching mode keeps it.
      await expectLocator(page.locator('body')).toMatchAriaSnapshot('''
    - heading "Clipboard API" [level=3]:
      - link "Clipboard API":
        - /url: /issues/1
  ''');
    });

    test('should truncate data url in link', () async {
      final page = t.page;
      final base64 = base64Encode(utf8.encode('<p>hello</p>'));
      await page
          .setContent('<a href="data:text/html;base64,$base64">a link</a>');
      final snapshot = await snapshotForAI(page);
      expect(snapshot, contains('/url: data:text/html;base64,…'));
      expect(snapshot, isNot(contains(base64)));
    });

    test('should gracefully fallback when child frame cant be captured',
        () async {
      final page = t.page;
      await page.setContent('''
    <p>Test</p>
    <iframe src="${t.server.PREFIX}/redirectloop1.html#depth=100000"></iframe>
  ''', waitUntil: WaitUntilState.domcontentloaded);
      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - paragraph [ref=e2]: Test
      - iframe [ref=e3]
  ''');
    });

    test('should auto-wait for navigation', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/frame.html');
      final results = await Future.wait([
        page.evaluate('() => window.location.reload()'),
        snapshotForAI(page),
      ]);
      final snapshot = results[1] as String;
      // The snapshot races the reload, which may re-number the main frame, so accept any ref.
      expect(
          snapshot,
          matches(RegExp(
              r"- generic \[active\] \[ref=(?:f\d+)?e\d+\]: Hi, I'm frame")));
    });

    test('should auto-wait for blocking CSS', () async {
      final page = t.page;
      t.server.setRoute('/css', (req, res) async {
        res.headers.set('Content-Type', 'text/css');
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        res.write('body { monospace }');
        await res.close();
      });
      await page.setContent('''
    <script src="${t.server.PREFIX}/css"></script>
    <p>Hello World</p>
  ''', waitUntil: WaitUntilState.commit);
      expectContainYaml(await snapshotForAI(page), 'Hello World');
    });

    test('should show visible children of hidden elements', () async {
      // Issue: https://github.com/microsoft/playwright/issues/36296
      final page = t.page;
      await page.setContent('''
    <div style="visibility: hidden">
      <div style="visibility: visible">
        <button>Visible</button>
      </div>
      <div style="visibility: hidden">
        <button style="visibility: visible">Visible</button>
      </div>
      <div>
        <div style="visibility: visible">
          <button style="visibility: hidden">Hidden</button>
        </div>
        <button>Hidden</button>
      </div>
    </div>
  ''');

      expect(await snapshotForAI(page), unshift('''
    - generic [active] [ref=e1]:
      - button "Visible" [ref=e3]
      - button "Visible" [ref=e4]
  '''));
    });

    test('should include active element information', () async {
      final page = t.page;
      await page.setContent('''
    <button id="btn1">Button 1</button>
    <button id="btn2" autofocus>Button 2</button>
    <div>Not focusable</div>
  ''');

      // Wait for autofocus to take effect
      await page.waitForFunction("() => document.activeElement?.id === 'btn2'");

      final snapshot = await snapshotForAI(page);

      expectContainYaml(snapshot, '''
    - generic [ref=e1]:
      - button "Button 1" [ref=e2]
      - button "Button 2" [active] [ref=e3]
      - generic [ref=e4]: Not focusable
  ''');
    });

    test('should update active element on focus', () async {
      final page = t.page;
      await page.setContent('''
    <input id="input1" placeholder="First input">
    <input id="input2" placeholder="Second input">
  ''');

      // Initially there shouldn't be an active element on the inputs
      final initialSnapshot = await snapshotForAI(page);
      expectContainYaml(initialSnapshot, '''
    - generic [active] [ref=e1]:
      - textbox "First input" [ref=e2]
      - textbox "Second input" [ref=e3]
  ''');

      // Focus the second input
      await page.locator('#input2').focus();

      // After focus, the second input should be active
      final afterFocusSnapshot = await snapshotForAI(page);

      expectContainYaml(afterFocusSnapshot, '''
    - generic [ref=e1]:
      - textbox "First input" [ref=e2]
      - textbox "Second input" [active] [ref=e3]
  ''');
    });

    test('should mark iframe as active when it contains focused element',
        () async {
      final page = t.page;
      // Create a simple HTML file for the iframe
      await page.setContent('''
    <input id="regular-input" placeholder="Regular input">
    <iframe src="data:text/html,<input id='iframe-input' placeholder='Input in iframe'>" tabindex="0"></iframe>
  ''');

      // Test 1: Focus the input inside the iframe
      await page.frameLocator('iframe').locator('#iframe-input').focus();
      final inputInIframeFocusedSnapshot = await snapshotForAI(page);

      // The iframe should be marked as active when it contains a focused element
      expectContainYaml(inputInIframeFocusedSnapshot, '''
    - generic [ref=e1]:
      - textbox "Regular input" [ref=e2]
      - iframe [active] [ref=e3]:
        - textbox "Input in iframe" [active] [ref=f1e2]
  ''');
    });

    test('return empty snapshot when iframe is not loaded', () async {
      // Issue: https://github.com/microsoft/playwright/pull/36710
      final page = t.page;
      await page.setContent('''
    <div style="height: 5000px;">Test</div>
    <iframe loading="lazy" src="${t.server.PREFIX}/frame.html"></iframe>
  ''');

      // Wait for the iframe to load
      await page.waitForSelector('iframe');

      // Get the snapshot of the page
      final snapshot = await snapshotForAI(page,
          timeout: const Duration(milliseconds: 3000));

      // The iframe should be present but empty
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - generic [ref=e2]: Test
      - iframe [ref=e3]
  ''');
    });

    test('should support many properties on iframes', () async {
      final page = t.page;
      await page.setContent('''
    <input id="regular-input" placeholder="Regular input">
    <iframe style='cursor: pointer' src="data:text/html,<input id='iframe-input' placeholder='Input in iframe'/>" tabindex="0"></iframe>
  ''');

      // Test 1: Focus the input inside the iframe
      await page.frameLocator('iframe').locator('#iframe-input').focus();
      final inputInIframeFocusedSnapshot = await snapshotForAI(page);

      expectContainYaml(inputInIframeFocusedSnapshot, '''
    - generic [ref=e1]:
      - textbox "Regular input" [ref=e2]
      - iframe [active] [ref=e3] [cursor=pointer]:
        - textbox "Input in iframe" [active] [ref=f1e2]
  ''');
    });

    test('should snapshot frameset pages', () async {
      // Issue: https://github.com/microsoft/playwright/issues/41784
      final page = t.page;
      t.server.setRoute('/frameset.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write(
            '<frameset rows="50%,50%"><frameset cols="50%,50%"><frame src="/frame-one.html"><frame src="/frame-two.html"></frameset><frame src="/frame-three.html"></frameset>');
        await res.close();
      });
      for (final name in ['one', 'two', 'three']) {
        t.server.setRoute('/frame-$name.html', (req, res) async {
          res.headers.set('Content-Type', 'text/html');
          res.write('<button>Button $name</button>');
          await res.close();
        });
      }
      await page.goto('${t.server.PREFIX}/frameset.html');

      final snapshot = await snapshotForAI(page,
          timeout: const Duration(milliseconds: 3000));
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - generic [ref=e2]:
        - iframe [ref=e3]:
          - button "Button one" [ref=f1e2]
        - iframe [ref=e4]:
          - button "Button two" [ref=f2e2]
      - iframe [ref=e5]:
        - button "Button three" [ref=f3e2]
  ''');
      await expectLocator(page.locator('aria-ref=f2e2'))
          .toHaveText('Button two');
    });

    test('should snapshot a locator inside a frameset frame', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/frameset.html');

      final snapshot = await page
          .frames()[1]
          .locator('body')
          .ariaSnapshot(mode: AriaSnapshotMode.ai);
      expectContainYaml(snapshot, '''
    - generic [ref=f1e1]: Hi, I'm frame
  ''');

      await expectLocator(page.locator('aria-ref=f1e1'))
          .toHaveText("Hi, I'm frame");
      final resolved = await page.locator('aria-ref=f1e1').normalize();
      expect(resolved.toString(),
          "locator('frame').first().contentFrame().locator('body')");
    });

    test('should stitch iframes inside a frameset frame', () async {
      final page = t.page;
      t.server.setRoute('/frameset-with-iframe.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('<frameset><frame src="/frame-with-iframe.html"></frameset>');
        await res.close();
      });
      t.server.setRoute('/frame-with-iframe.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write(
            '<button>In frame</button><iframe srcdoc="<button>In iframe</button>"></iframe>');
        await res.close();
      });
      await page.goto('${t.server.PREFIX}/frameset-with-iframe.html');

      expectContainYaml(await snapshotForAI(page), '''
    - iframe [ref=e2]:
      - generic [ref=f1e1]:
        - button "In frame" [ref=f1e2]
        - iframe [ref=f1e3]:
          - button "In iframe" [ref=f2e2]
  ''');
      await expectLocator(page.locator('aria-ref=f1e2')).toHaveText('In frame');
      await expectLocator(page.locator('aria-ref=f2e2'))
          .toHaveText('In iframe');

      final resolved = await page.locator('aria-ref=f2e2').normalize();
      expect(resolved.toString(),
          "locator('frame').contentFrame().locator('iframe').contentFrame().getByRole('button', { name: 'In iframe' })");
    });

    test('should stitch nested frameset documents', () async {
      final page = t.page;
      t.server.setRoute('/outer-frameset.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('<frameset><frame src="/inner-frameset.html"></frameset>');
        await res.close();
      });
      t.server.setRoute('/inner-frameset.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write(
            '<frameset><frameset><frame src="/leaf.html"></frameset></frameset>');
        await res.close();
      });
      t.server.setRoute('/leaf.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('<button>Leaf button</button>');
        await res.close();
      });
      await page.goto('${t.server.PREFIX}/outer-frameset.html');

      expectContainYaml(await snapshotForAI(page), '''
    - iframe [ref=e2]:
      - iframe [ref=f1e3]:
        - button "Leaf button" [ref=f2e2]
  ''');
      await expectLocator(page.locator('aria-ref=f2e2'))
          .toHaveText('Leaf button');
    });

    test('should collapse inline generic nodes', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li><b>3</b> <abbr>bds</abbr></li>
      <li><b>2</b> <abbr>ba</abbr></li>
      <li><b>1,200</b> <abbr>sqft</abbr></li>
    </ul>
    <ul>
      <li><div>3</div></li>
      <li><div>2</div></li>
      <li><div>1,200</div></li>
    </ul>''');

      final snapshot1 = await snapshotForAI(page);
      expectContainYaml(snapshot1, '''
    - generic [active] [ref=e1]:
      - list [ref=e2]:
        - listitem [ref=e3]: 3 bds
        - listitem [ref=e4]: 2 ba
        - listitem [ref=e5]: 1,200 sqft
      - list [ref=e6]:
        - listitem [ref=e7]:
          - generic [ref=e8]: "3"
        - listitem [ref=e9]:
          - generic [ref=e10]: "2"
        - listitem [ref=e11]:
          - generic [ref=e12]: 1,200
  ''');
    });

    test('should inline single leaf generic child into parent generic',
        () async {
      final page = t.page;
      // The nameless images are distilled away, so each wrapper is left with a single leaf generic
      // child, whose text is inlined into the wrapper - recursively for the second one.
      await page.setContent('''
    <div><img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA="><div>Status: Open.</div></div>
    <div><img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA="><div><img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA="><div>Nested twice.</div></div></div>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]:
      - generic [ref=e2]: "Status: Open."
      - generic [ref=e5]: Nested twice.
  ''');
    });

    test('should inline a deeply nested generic', () async {
      final page = t.page;
      // Every wrapper contains a nameless image (distilled away) plus a single generic child, so the
      // text bubbles up the whole chain - all the way into the body.
      const img =
          '<img src="data:image/gif;base64,R0lGODlhAQABAAAAACwAAAAAAQABAAA=">';
      await page.setContent('''
    <div>$img<div>$img<div>$img<div>$img<div>Deeply nested.</div></div></div></div></div>
  ''');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic [active] [ref=e1]: Deeply nested.
  ''');
      expect(snapshot, isNot(contains('img')));
    });

    test('should not remove generic nodes with title', () async {
      final page = t.page;
      await page.setContent('<div title="Element title">Element content</div>');

      final snapshot = await snapshotForAI(page);
      expectContainYaml(snapshot, '''
    - generic "Element title" [ref=e2]
  ''');
    });

    test('should limit depth', () async {
      final page = t.page;
      await page.setContent('''
    <ul>
      <li>item1</li>
      <a href="about:blank" style="cursor:pointer">link</a>
      <li>
        <ul id=target>
          <li>item2</li>
          <li>
            <ul>
              <li>item3</li>
            </ul>
          </li>
        </ul>
      </li>
    </ul>
  ''');

      final snapshot1 = await snapshotForAI(page, depth: 1);
      expectContainYaml(snapshot1, '''
    - list [ref=e2]:
      - listitem [ref=e3]: item1
      - link "link" [ref=e4] [cursor=pointer]:
        - /url: about:blank
      - listitem [ref=e5]
  ''');

      final snapshot2 = await snapshotForAI(page, depth: 3);
      expectContainYaml(snapshot2, '''
    - list [ref=e2]:
      - listitem [ref=e3]: item1
      - link "link" [ref=e4] [cursor=pointer]:
        - /url: about:blank
      - listitem [ref=e5]:
        - list [ref=e6]:
          - listitem [ref=e7]: item2
          - listitem [ref=e8]
  ''');

      final snapshot3 = await snapshotForAI(page, depth: 100);
      expectContainYaml(snapshot3, '''
    - list [ref=e2]:
      - listitem [ref=e3]: item1
      - link "link" [ref=e4] [cursor=pointer]:
        - /url: about:blank
      - listitem [ref=e5]:
        - list [ref=e6]:
          - listitem [ref=e7]: item2
          - listitem [ref=e8]:
            - list [ref=e9]:
              - listitem [ref=e10]: item3
  ''');

      final snapshot4 = await page
          .locator('#target')
          .ariaSnapshot(mode: AriaSnapshotMode.ai, depth: 1);
      expectContainYaml(snapshot4, '''
    - list [ref=e6]:
      - listitem [ref=e7]: item2
      - listitem [ref=e8]
  ''');
    });

    test('should annotate aria-hidden elements', () async {
      // Issue: https://github.com/microsoft/playwright/issues/42223
      final page = t.page;
      await page.setContent('''
    <h2>Visible heading</h2>
    <div aria-hidden="true">
      <h1>Hidden heading</h1>
      <p>Hidden content</p>
    </div>
    <h2>After hidden</h2>
  ''');

      expectContainYaml(await snapshotForAI(page), '''
    - generic [active] [ref=e1]:
      - heading "Visible heading" [level=2] [ref=e2]
      - generic [aria-hidden] [ref=e3]:
        - heading [level=1] [ref=e4]: Hidden heading
        - paragraph [ref=e5]: Hidden content
      - heading "After hidden" [level=2] [ref=e6]
  ''');

      // Default snapshot excludes aria-hidden elements entirely.
      final defaultSnapshot = await page.locator('body').ariaSnapshot();
      expect(defaultSnapshot, isNot(contains('Hidden content')));
    });

    test('should only annotate the top element in a hidden subtree', () async {
      // Issue: https://github.com/microsoft/playwright/issues/42223
      final page = t.page;
      await page.setContent('''
    <div aria-hidden="true">
      <h1>Heading</h1>
      <p>Paragraph</p>
    </div>
  ''');

      // Only the element with aria-hidden="true" gets the annotation, not its descendants.
      expectContainYaml(await snapshotForAI(page), '''
    - generic [aria-hidden] [ref=e2]:
      - heading [level=1] [ref=e3]: Heading
      - paragraph [ref=e4]: Paragraph
  ''');
    });
  });
}
