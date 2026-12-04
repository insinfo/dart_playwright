// Porte de tests/page/locator-any-frame.spec.ts.
//
// O porte nao tem `page.frameLocator()` sem seletor (o `kAnyFrameSelector` do
// upstream), mas resolve o seletor que ele produz,
// `internal:control=any-frame`. Aqui `frameLocator()` e o helper `_anyFrame`,
// um `Locator` com esse seletor: `.locator()`, `.getByRole()`,
// `.frameLocator()` encadeiam a partir dele exatamente como no upstream. O que
// so existe no `FrameLocator` de verdade (o erro de `first/last/nth` e o
// `String()` do locator) fica pulado como `API:`.
//
// `expect(locator).toHaveText([...])` (lista) nao existe em
// package:playwright_test; vira um `expectPoll` de `allTextContents()`. A
// mensagem do `AssertionFailure` do porte nao traz a linha
// `Locator: frameLocator()...` do upstream; o teste confere so o motivo.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `frameLocator()` sem seletor do upstream, numa [Page] ou num [Frame].
Locator _anyFrame(Object owner) => owner is Page
    ? owner.locator('internal:control=any-frame')
    : (owner as Frame).locator('internal:control=any-frame');

Future<void> _routePage(Page page, String url, String body) =>
    page.route('**/$url', (route) {
      route.fulfill(body: body, contentType: 'text/html').catchError((_) {});
    });

Future<void> _waitForAllFrames(
    Page page, int frameCount, String selector) async {
  // Wait for all child frames to load their content, so that the search
  // deterministically sees elements in all of them.
  await expectPoll(() async => page.frames().length, frameCount);
  for (final frame in page.frames()) {
    if (frame != page.mainFrame()) {
      await frame.waitForSelector(selector,
          state: WaitForSelectorState.attached);
    }
  }
}

void main() {
  pageSpecs('locator-any-frame.spec.ts', (t) {
    Page page() => t.page;

    test('should click a button inside an iframe', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<button onclick="window.__clicked = true">Click me</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _anyFrame(page()).getByRole('button', name: 'Click me').click();
      expect(await page().frames()[1].evaluate('() => window.__clicked'), true);
    });

    test('should click a button in the main frame', () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><button onclick="window.__clicked = true">Click me</button>');
      await _routePage(page(), 'a.html', '<div>No buttons here</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _anyFrame(page()).locator('button').click();
      expect(await page().evaluate('() => window.__clicked'), true);
    });

    test('should fail click when elements match in multiple frames', () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<button>one</button>');
      await _routePage(page(), 'b.html', '<button>two</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'button');
      final error = await errorOf(_anyFrame(page())
          .locator('button')
          .click(timeout: const Duration(seconds: 3)));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
      expect(
          '$error', contains("waiting for frameLocator().locator('button')"));
    });

    test('should fail click upon strict mode violation inside a single frame',
        () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<button>one</button><button>two</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'button');
      final error = await errorOf(_anyFrame(page())
          .locator('button')
          .click(timeout: const Duration(seconds: 3)));
      expect('$error', contains('strict mode violation'));
      expect(
          '$error', contains("waiting for frameLocator().locator('button')"));
    });

    test('should time out on click when there are no matches', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>Nothing here</div>');
      await page().goto(t.server.EMPTY_PAGE);
      final error = await errorOf(_anyFrame(page())
          .locator('button')
          .click(timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
      expect(
          '$error', contains("waiting for frameLocator().locator('button')"));
    });

    test('should count elements in a single frame', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<div>1</div><div>2</div><div>3</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'div');
      expect(await _anyFrame(page()).locator('div').count(), 3);
      expect(await _anyFrame(page()).locator('button').count(), 0);
    });

    test('should fail count when elements match in multiple frames', () async {
      await _routePage(page(), 'empty.html',
          '<div>main</div><iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>child</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'div');
      final error = await errorOf(_anyFrame(page()).locator('div').count());
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should support toHaveCount', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span><span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page()).locator('span')).toHaveCount(2);
      await expectLocator(_anyFrame(page()).locator('button')).toHaveCount(0);
    });

    test('should wait for a frame to appear with toHaveCount', () async {
      await _routePage(page(), 'empty.html', '<div>No frames yet</div>');
      await _routePage(page(), 'a.html', '<span>one</span><span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        setTimeout(() => {
          const iframe = document.createElement('iframe');
          iframe.src = 'a.html';
          document.body.appendChild(iframe);
        }, 500);
      }''');
      await expectLocator(_anyFrame(page()).locator('span')).toHaveCount(2);
    });

    test('should fail toHaveCount when elements match in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span>');
      await _routePage(page(), 'b.html', '<span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'span');
      final error = await errorOf(expectLocator(
              _anyFrame(page()).locator('span'),
              timeout: const Duration(seconds: 3))
          .toHaveCount(2));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
      // Upstream tambem confere "Locator: frameLocator().locator('span')".
    });

    test('should support toHaveText', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>Hello iframe</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page()).locator('div'))
          .toHaveText('Hello iframe');
    });

    test('should support toHaveText with an array', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span><span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      // Upstream: toHaveText(['one', 'two']).
      await expectPoll(
          () async => _anyFrame(page())
              .locator('span')
              .allTextContents()
              .catchError((Object _) => <String>[]),
          ['one', 'two']);
    });

    test('should fail toHaveText when elements match in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>one</div>');
      await _routePage(page(), 'b.html', '<div>two</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'div');
      final error = await errorOf(expectLocator(
              _anyFrame(page()).locator('div'),
              timeout: const Duration(seconds: 3))
          .toHaveText('one'));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
      // Upstream tambem confere "Locator: frameLocator().locator('div')".
    });

    test(
        'should fail toHaveText with an array when elements match in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span>');
      await _routePage(page(), 'b.html', '<span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'span');
      // Upstream: toHaveText(['one', 'two'], { timeout: 3000 }).
      final error =
          await errorOf(_anyFrame(page()).locator('span').allTextContents());
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test(
        'should fail toHaveText upon strict mode violation inside a single frame',
        () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>one</div><div>two</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'div');
      final error = await errorOf(expectLocator(
              _anyFrame(page()).locator('div'),
              timeout: const Duration(seconds: 3))
          .toHaveText('one'));
      expect('$error', contains('strict mode violation'));
      // Upstream tambem confere "Locator: frameLocator().locator('div')".
    });

    test('should support evaluate', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div data-foo="bar">Hello</div>');
      await page().goto(t.server.EMPTY_PAGE);
      expect(
          await _anyFrame(page())
              .locator('div')
              .evaluate("e => e.getAttribute('data-foo')"),
          'bar');
    });

    test('should fail evaluate when elements match in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>one</div>');
      await _routePage(page(), 'b.html', '<div>two</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'div');
      final error = await errorOf(_anyFrame(page())
          .locator('div')
          .evaluate('e => e.textContent', timeout: const Duration(seconds: 3)));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should time out on evaluate when there are no matches', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>Nothing here</div>');
      await page().goto(t.server.EMPTY_PAGE);
      final error = await errorOf(_anyFrame(page())
          .locator('button')
          .evaluate('e => e.textContent', timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
      expect(
          '$error', contains("waiting for frameLocator().locator('button')"));
    });

    test('should support evaluateAll', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span><span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'span');
      expect(
          await _anyFrame(page())
              .locator('span')
              .evaluateAll('els => els.map(e => e.textContent)'),
          ['one', 'two']);
      expect(
          await _anyFrame(page())
              .locator('button')
              .evaluateAll('els => els.length'),
          0);
    });

    test('should fail evaluateAll when elements match in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<span>one</span>');
      await _routePage(page(), 'b.html', '<span>two</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 3, 'span');
      final error = await errorOf(
          _anyFrame(page()).locator('span').evaluateAll('els => els.length'));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should support hasText filter', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>foo</div><div>bar</div>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page()).locator('div', hasText: 'bar'))
          .toHaveText('bar');
    });

    test('should support first/last/nth', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<span>one</span><span>two</span><span>three</span>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'span');
      await expectLocator(_anyFrame(page()).locator('span').first)
          .toHaveText('one');
      await expectLocator(_anyFrame(page()).locator('span').last)
          .toHaveText('three');
      await expectLocator(_anyFrame(page()).locator('span').nth(1))
          .toHaveText('two');
    });

    test('should support nth in the middle of the chain', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<div><span>one</span></div><div><span>two</span></div>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(
              _anyFrame(page()).locator('div').nth(1).locator('span'))
          .toHaveText('two');
    });

    test('should support composite locators', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<div><span>foo</span></div><div><i>bar</i></div>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(
              _anyFrame(page()).locator('div', has: page().locator('span')))
          .toHaveText('foo');
    });

    test('should support capture', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<div id="target"><span>hello</span></div>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page()).locator('*css=div >> span'))
          .toHaveAttribute('id', 'target');
    });

    test('should find a frame inside the scope', () async {
      await _routePage(page(), 'empty.html',
          '<section><iframe src="a.html"></iframe></section><button>outside</button>');
      await _routePage(page(), 'a.html', '<button>inside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'button');
      final scope = (await page().querySelector('section'))!;
      final buttons =
          await scope.querySelectorAll('internal:control=any-frame >> button');
      expect(buttons.length, 1);
      expect(await buttons[0].textContent(), 'inside');
    });

    test('should find a nested frame inside the scope', () async {
      await _routePage(page(), 'empty.html',
          '<section><iframe src="a.html"></iframe></section><iframe src="b.html"></iframe>');
      await _routePage(page(), 'a.html', '<iframe src="c.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>outside</button>');
      await _routePage(page(), 'c.html', '<button>deep</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 4);
      for (final frame in page().frames()) {
        if (frame.url().contains('b.html') || frame.url().contains('c.html')) {
          await frame.waitForSelector('button',
              state: WaitForSelectorState.attached);
        }
      }
      final scope = (await page().querySelector('section'))!;
      final buttons =
          await scope.querySelectorAll('internal:control=any-frame >> button');
      expect(buttons.length, 1);
      expect(await buttons[0].textContent(), 'deep');
    });

    test('should find a frame inside the scope while another iframe is stalled',
        () async {
      await _routePage(page(), 'empty.html',
          '<section><iframe src="a.html"></iframe><iframe src="stall.html"></iframe></section>');
      await _routePage(page(), 'a.html', '<button>inside</button>');
      await page().route('**/stall.html', (_) {});
      await page().goto(t.server.EMPTY_PAGE,
          waitUntil: WaitUntilState.domcontentloaded);
      await expectPoll(() async => page().frames().length, 3);
      final scope = (await page().querySelector('section'))!;
      final buttons =
          await scope.querySelectorAll('internal:control=any-frame >> button');
      expect(buttons.length, 1);
      expect(await buttons[0].textContent(), 'inside');
    });

    test('should respect the scope without a frame inside the scope', () async {
      await _routePage(page(), 'empty.html',
          '<section><button>target</button></section><iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<button>in-frame</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'button');
      final scope = (await page().querySelector('section'))!;
      final buttons =
          await scope.querySelectorAll('internal:control=any-frame >> button');
      expect(buttons.length, 1);
      expect(await buttons[0].textContent(), 'target');
    });

    test('should not match a chain across a frame boundary', () async {
      await _routePage(page(), 'empty.html',
          '<section><iframe src="a.html"></iframe></section>');
      await _routePage(page(), 'a.html', '<iframe src="b.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>deep</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 3);
      final deepFrame =
          page().frames().firstWhere((f) => f.url().contains('b.html'));
      await deepFrame.waitForSelector('button',
          state: WaitForSelectorState.attached);
      // "section" lives in the main frame, while the button is two frames below it.
      await expectLocator(
              _anyFrame(page()).locator('section').locator('button'))
          .toHaveCount(0);
      await expectLocator(_anyFrame(page()).locator('button'))
          .toHaveText('deep');
    });

    test('should only search frames inside the starting frame', () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><button>main</button>');
      await _routePage(page(), 'a.html', '<iframe src="b.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>deep</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 3);
      final deepFrame =
          page().frames().firstWhere((f) => f.url().contains('b.html'));
      await deepFrame.waitForSelector('button',
          state: WaitForSelectorState.attached);
      final middleFrame =
          page().frames().firstWhere((f) => f.url().contains('a.html'));
      await expectLocator(_anyFrame(middleFrame).locator('button'))
          .toHaveText('deep');
    });

    test('should enter a frame found in a nested frame', () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><button>main</button>');
      await _routePage(page(), 'a.html',
          '<iframe id="target" src="b.html"></iframe><button>decoy</button>');
      await _routePage(page(), 'b.html', '<button>inside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(
              _anyFrame(page()).frameLocator('#target').locator('button'))
          .toHaveText('inside');
    });

    test('should click inside an entered frame', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<iframe id="target" src="b.html"></iframe><button>Click me</button>');
      await _routePage(page(), 'b.html',
          '<button onclick="window.__clicked = true">Click me</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _anyFrame(page())
          .frameLocator('#target')
          .getByRole('button', name: 'Click me')
          .click();
      final frame =
          page().frames().firstWhere((f) => f.url().contains('b.html'));
      expect(await frame.evaluate('() => window.__clicked'), true);
    });

    test('should not search nested frames after entering a frame', () async {
      await _routePage(page(), 'empty.html',
          '<iframe id="target" src="a.html"></iframe><button>main</button>');
      await _routePage(page(), 'a.html', '<iframe src="b.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>deep</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 3);
      // The entered frame itself has no button, and we do not look inside its nested frames.
      await expectLocator(
              _anyFrame(page()).frameLocator('#target').locator('button'))
          .toHaveCount(0);
    });

    test('should support two frameLocators', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<iframe id="x" src="b.html"></iframe>');
      await _routePage(page(), 'b.html',
          '<iframe id="y" src="c.html"></iframe><button>decoy</button>');
      await _routePage(page(), 'c.html', '<button>bottom</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page())
              .frameLocator('#x')
              .frameLocator('#y')
              .locator('button'))
          .toHaveText('bottom');
    });

    test('should support locator before frameLocator', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<section><iframe src="b.html"></iframe></section><iframe src="c.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>in-section</button>');
      await _routePage(page(), 'c.html', '<button>outside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page())
              .locator('section')
              .frameLocator('iframe')
              .locator('button'))
          .toHaveText('in-section');
    });

    test('should support owner of a frameLocator', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<iframe id="target" src="b.html"></iframe>');
      await _routePage(page(), 'b.html', '<button>inside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      expect(
          await _anyFrame(page())
              .frameLocator('#target')
              .owner
              .getAttribute('id'),
          'target');
    });

    test('should wait for the frame to enter to appear', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<div>Nothing yet</div>');
      await _routePage(page(), 'b.html', '<button>late</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 2);
      await page().frames()[1].evaluate('''() => {
        setTimeout(() => {
          const iframe = document.createElement('iframe');
          iframe.id = 'late';
          iframe.src = 'b.html';
          document.body.appendChild(iframe);
        }, 3000);
      }''');
      await expectLocator(
              _anyFrame(page()).frameLocator('#late').locator('button'))
          .toHaveText('late');
    });

    test('should fail when the frame to enter matches in multiple frames',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<iframe class="inner" src="c.html"></iframe>');
      await _routePage(
          page(), 'b.html', '<iframe class="inner" src="c.html"></iframe>');
      await _routePage(page(), 'c.html', '<button>Click me</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 5);
      for (final frame in page().frames()) {
        if (frame.url().contains('c.html')) {
          await frame.waitForSelector('button',
              state: WaitForSelectorState.attached);
        }
      }
      final error = await errorOf(_anyFrame(page())
          .frameLocator('.inner')
          .locator('button')
          .click(timeout: const Duration(seconds: 3)));
      expect('$error',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should support contentFrame', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<iframe id="target" src="b.html"></iframe><button>decoy</button>');
      await _routePage(page(), 'b.html', '<button>inside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectLocator(_anyFrame(page())
              .locator('#target')
              .contentFrame()
              .locator('button'))
          .toHaveText('inside');
    });

    test('should render frameLocator() in the locator description', () async {
      expect('${_anyFrame(page()).frameLocator('#x').locator('button')}',
          "frameLocator().locator('#x').contentFrame().locator('button')");
      expect(
          '${_anyFrame(page()).locator('section').frameLocator('iframe').getByText('foo')}',
          "frameLocator().locator('section').locator('iframe').contentFrame().getByText('foo')");
    }, skip: 'API: Page.frameLocator() sem seletor');

    test('should not allow frameLocator() inside a composite locator',
        () async {
      await _routePage(page(), 'empty.html',
          '<button>main</button><iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<a href="#">link</a>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'a');

      final error = await errorOf(
          page().locator('button').or(_anyFrame(page()).locator('a')).count());
      expect(
          '$error',
          contains('frameLocator() is not allowed inside composite locators, '
              "while querying \"locator('button').or(frameLocator().locator('a'))\""));

      final error2 = await errorOf(page()
          .locator('button')
          .filter(has: _anyFrame(page()).locator('a'))
          .count());
      expect('$error2',
          contains('frameLocator() is not allowed inside composite locators'));

      // Repeating frameLocator() in the operand is not allowed either, even though the outer locator has it.
      final error3 = await errorOf(_anyFrame(page())
          .locator('button')
          .or(_anyFrame(page()).locator('a'))
          .count());
      expect(
          '$error3',
          contains('frameLocator() is not allowed inside composite locators, '
              "while querying \"frameLocator().locator('button').or(frameLocator().locator('a'))\""));

      // Repeating frameLocator() is not allowed even when the rest of the frame chain matches.
      final error4 = await errorOf(_anyFrame(page())
          .frameLocator('#f')
          .locator('a')
          .or(_anyFrame(page()).frameLocator('#f').locator('button'))
          .count());
      expect('$error4',
          contains('frameLocator() is not allowed inside composite locators'));

      // With frameLocator() first, the token applies to the whole locator, so both operands are searched in every frame.
      final error5 = await errorOf(
          _anyFrame(page()).locator('a').or(page().locator('button')).count());
      expect('$error5',
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should support a composite locator under frameLocator()', () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<div class="classname">first</div><button>second</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'button');
      // Upstream: toHaveText(['first', 'second']).
      final locator = _anyFrame(page())
          .locator('.classname')
          .or(page().getByRole('button'));
      await expectPoll(
          () async =>
              locator.allTextContents().catchError((Object _) => <String>[]),
          ['first', 'second']);
    });

    test(
        'should support a composite locator under frameLocator() and a frame locator',
        () async {
      await _routePage(page(), 'empty.html', '<iframe src="a.html"></iframe>');
      await _routePage(
          page(), 'a.html', '<iframe id="f" src="b.html"></iframe>');
      await _routePage(page(), 'b.html',
          '<div class="classname">first</div><button>second</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await expectPoll(() async => page().frames().length, 3);
      // Upstream: toHaveText(['first', 'second']).
      final locator = _anyFrame(page())
          .frameLocator('#f')
          .locator('.classname')
          .or(page().frameLocator('#f').getByRole('button'));
      await expectPoll(
          () async =>
              locator.allTextContents().catchError((Object _) => <String>[]),
          ['first', 'second']);
    });

    test('should not allow first/last/nth on frameLocator()', () async {
      // Upstream: page.frameLocator().first()/last()/nth(1) lancam
      // 'Selecting the nth frame is not allowed on frameLocator()'.
      expect(
          () => _anyFrame(page()).first,
          throwsA(predicate((e) => '$e'.contains(
              'Selecting the nth frame is not allowed on frameLocator()'))));
    }, skip: 'API: Page.frameLocator() sem seletor');

    test('should not allow owner on frameLocator()', () async {
      // O `owner()` do `frameLocator()` do upstream e o proprio seletor
      // `internal:control=any-frame`.
      final error = await errorOf(_anyFrame(page()).count());
      expect(
          '$error', contains('Selector cannot be empty after frameLocator()'));
    });

    test('should resolve aria-ref selectors', () async {
      await _routePage(page(), 'empty.html',
          '<button>main</button><iframe src="a.html"></iframe>');
      await _routePage(page(), 'a.html', '<button>inside</button>');
      await page().goto(t.server.EMPTY_PAGE);
      await _waitForAllFrames(page(), 2, 'button');
      // Upstream: page.ariaSnapshot({ mode: 'ai' }).
      final snapshot = await page().ariaSnapshot();
      // Refs are unique across frames, so every starting frame resolves them to the same element.
      final insideMatch =
          RegExp(r'button "inside" \[ref=(.*?)\]').firstMatch(snapshot);
      expect(insideMatch!.group(1), matches(RegExp(r'^f\d+e\d+$')));
      await expectLocator(
              _anyFrame(page()).locator('aria-ref=${insideMatch.group(1)}'))
          .toHaveText('inside');
    }, skip: "API: Page.ariaSnapshot nao tem a opcao mode ('ai')");

    test('should click while another iframe is stalled', () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="stall.html"></iframe>');
      await _routePage(page(), 'a.html',
          '<button onclick="window.__clicked = true">Click me</button>');
      await page().route('**/stall.html', (_) {});
      await page().goto(t.server.EMPTY_PAGE,
          waitUntil: WaitUntilState.domcontentloaded);
      await expectPoll(() async => page().frames().length, 3);
      await _anyFrame(page()).locator('button').click();
      final frame =
          page().frames().firstWhere((f) => f.url().contains('a.html'));
      expect(await frame.evaluate('() => window.__clicked'), true);
    });

    test('should support toBeVisible while another iframe is stalled',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="stall.html"></iframe>');
      await _routePage(page(), 'a.html', '<button>Click me</button>');
      await page().route('**/stall.html', (_) {});
      await page().goto(t.server.EMPTY_PAGE,
          waitUntil: WaitUntilState.domcontentloaded);
      await expectPoll(() async => page().frames().length, 3);
      await expectLocator(_anyFrame(page()).locator('button')).toBeVisible();
    });

    test('should support toHaveCount while another iframe is stalled',
        () async {
      await _routePage(page(), 'empty.html',
          '<iframe src="a.html"></iframe><iframe src="stall.html"></iframe>');
      await _routePage(page(), 'a.html', '<button>Click me</button>');
      await page().route('**/stall.html', (_) {});
      await page().goto(t.server.EMPTY_PAGE,
          waitUntil: WaitUntilState.domcontentloaded);
      await expectPoll(() async => page().frames().length, 3);
      await expectLocator(_anyFrame(page()).locator('button')).toHaveCount(1);
    });
  });
}
