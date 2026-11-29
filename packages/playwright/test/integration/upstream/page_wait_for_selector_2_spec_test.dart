// Porte de tests/page/page-wait-for-selector-2.spec.ts.
//
// `page.evaluate(x => x.textContent, handle)` vira `handle.evaluate(...)`
// (o porte nao passa handles como argumento), e `getProperty(...).jsonValue()`
// vira `evaluate(e => e.tagName)`. `page.textContent(sel)` e o do frame
// principal. O `__testHookBeforeAdoptNode` vai pela zona de
// `runWithActionTestHooks`.
//
// "should throw for unknown/true/false state option" e "should throw for
// visibility option" nao foram portados: o `state` e um enum e nao ha opcao
// `visibility`, entao o que eles recusam nem compila.

import 'package:playwright/playwright.dart';
import 'package:playwright/src/action_test_hooks.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

String addElement(String tag) =>
    "() => { document.body.appendChild(document.createElement('$tag')); }";

void main() {
  pageSpecs('page-wait-for-selector-2.spec.ts', (t) {
    Page page() => t.page;

    test('should survive cross-process navigation', () async {
      var boxFound = false;
      final waitForSelector =
          page().waitForSelector('.box').then((_) => boxFound = true);
      await page().goto(t.server.EMPTY_PAGE);
      expect(boxFound, false);
      await page().reload();
      expect(boxFound, false);
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/grid.html');
      await waitForSelector;
      expect(boxFound, true);
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should wait for visible', () async {
      var divFound = false;
      final waitForSelector =
          page().waitForSelector('div').then((_) => divFound = true);
      await page().setContent(
          "<div style='display: none; visibility: hidden;'>1</div>");
      expect(divFound, false);
      await page().evaluate(
          '() => document.querySelector("div").style.removeProperty("display")');
      expect(divFound, false);
      await page().evaluate('() => document.querySelector("div")'
          '.style.removeProperty("visibility")');
      expect(await waitForSelector, true);
      expect(divFound, true);
    });

    test('should not consider visible when zero-sized', () async {
      await page().setContent("<div style='width: 0; height: 0;'>1</div>");
      var error = await errorOf(
          page().waitForSelector('div', timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
      await page()
          .evaluate('() => document.querySelector("div").style.width = "10px"');
      error = await errorOf(
          page().waitForSelector('div', timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
      await page().evaluate(
          '() => document.querySelector("div").style.height = "10px"');
      expect(
          await page()
              .waitForSelector('div', timeout: const Duration(seconds: 1)),
          isNotNull);
    });

    test('should wait for visible recursively', () async {
      var divVisible = false;
      final waitForSelector =
          page().waitForSelector('div#inner').then((_) => divVisible = true);
      await page().setContent("<div style='display: none; visibility: hidden;'>"
          '<div id="inner">hi</div></div>');
      expect(divVisible, false);
      await page().evaluate(
          '() => document.querySelector("div").style.removeProperty("display")');
      expect(divVisible, false);
      await page().evaluate('() => document.querySelector("div")'
          '.style.removeProperty("visibility")');
      expect(await waitForSelector, true);
      expect(divVisible, true);
    });

    test('should consider outside of viewport visible', () async {
      await page().setContent('''
    <style>
      .cover {
        position: fixed;
        left: 0;
        top: 0;
        width: 100px;
        height: 100px;
        background-color: red;
        transform: translateX(-200px);
      }
    </style>
    <div class="cover">cover</div>
  ''');
      final cover = page().locator('.cover');
      await cover.waitFor(state: WaitForSelectorState.visible);
      await expectPoll(() => cover.isVisible(), true);
    });

    for (final (name, change) in [
      (
        'hidden should wait for hidden',
        '() => document.querySelector("div").style.setProperty("visibility", "hidden")'
      ),
      (
        'hidden should wait for display: none',
        '() => document.querySelector("div").style.setProperty("display", "none")'
      ),
    ]) {
      test(name, () async {
        var divHidden = false;
        await page().setContent("<div style='display: block;'>content</div>");
        final waitForSelector = page()
            .waitForSelector('div', state: WaitForSelectorState.hidden)
            .then((_) => divHidden = true);
        await page().waitForSelector('div');
        expect(divHidden, false);
        await page().evaluate(change);
        expect(await waitForSelector, true);
        expect(divHidden, true);
      });
    }

    test('hidden should wait for removal', () async {
      await page().setContent('<div>content</div>');
      var divRemoved = false;
      final waitForSelector = page()
          .waitForSelector('div', state: WaitForSelectorState.hidden)
          .then((_) => divRemoved = true);
      await page().waitForSelector('div');
      expect(divRemoved, false);
      await page().evaluate('() => document.querySelector("div").remove()');
      expect(await waitForSelector, true);
      expect(divRemoved, true);
    });

    test('should return null if waiting to hide non-existing element',
        () async {
      final handle = await page()
          .waitForSelector('non-existing', state: WaitForSelectorState.hidden);
      expect(handle, isNull);
    });

    test('should respect timeout', () async {
      final error = await errorOf(page().waitForSelector('div',
          timeout: const Duration(seconds: 3),
          state: WaitForSelectorState.attached));
      expect('$error', contains('Timeout 3000ms exceeded'));
      expect(error, isA<TimeoutException>());
    });

    test(
        'should have an error message specifically for awaiting an element to be hidden',
        () async {
      await page().setContent('<div>content</div>');
      final error = await errorOf(page().waitForSelector('div',
          state: WaitForSelectorState.hidden,
          timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
    });

    test('should respond to node attribute mutation', () async {
      var divFound = false;
      final waitForSelector = page()
          .waitForSelector('.zombo', state: WaitForSelectorState.attached)
          .then((_) => divFound = true);
      await page().setContent("<div class='notZombo'></div>");
      expect(divFound, false);
      await page()
          .evaluate('() => document.querySelector("div").className = "zombo"');
      expect(await waitForSelector, true);
    });

    test('should return the element handle', () async {
      final waitForSelector = page().waitForSelector('.zombo');
      await page().setContent("<div class='zombo'>anything</div>");
      expect(await (await waitForSelector)!.evaluate('(x) => x.textContent'),
          'anything');
    });

    test('should have correct stack trace for timeout', () async {
      StackTrace? stack;
      try {
        await page().waitForSelector('.zombo',
            timeout: const Duration(milliseconds: 10));
      } catch (_, s) {
        stack = s;
      }
      // O stack assincrono da VM passa pelo teste que esperou.
      expect('$stack', contains('wait_for_selector'));
    });

    test('should support >> selector syntax', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      final watchdog = frame.waitForSelector('css=div >> css=span',
          state: WaitForSelectorState.attached);
      await frame.evaluate(addElement('br'));
      await frame.evaluate(addElement('div'));
      await frame.evaluate('() => { document.querySelector("div")'
          '.appendChild(document.createElement("span")); }');
      final eHandle = (await watchdog)!;
      expect(await eHandle.evaluate('(e) => e.tagName'), 'SPAN');
    });

    test('should wait for detached if already detached', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      expect(
          await page()
              .waitForSelector('css=div', state: WaitForSelectorState.detached),
          isNull);
    });

    test('should wait for detached', () async {
      await page()
          .setContent('<section id="testAttribute"><div>43543</div></section>');
      var done = false;
      final waitFor = page()
          .waitForSelector('css=div', state: WaitForSelectorState.detached)
          .then((_) => done = true);
      expect(done, false);
      await page().waitForSelector('css=section');
      expect(done, false);
      await page().mainFrame().evalOnSelector('div', '(div) => div.remove()');
      expect(await waitFor, true);
      expect(done, true);
    });

    test('should support some fancy xpath', () async {
      await page().setContent('<p>red herring</p><p>hello  world  </p>');
      final waitForXPath =
          page().waitForSelector('//p[normalize-space(.)="hello world"]');
      expect(await (await waitForXPath)!.evaluate('(x) => x.textContent'),
          'hello  world  ');
    });

    test('should respect timeout xpath', () async {
      final error = await errorOf(page().waitForSelector('//div',
          state: WaitForSelectorState.attached,
          timeout: const Duration(seconds: 3)));
      expect('$error', contains('Timeout 3000ms exceeded'));
      expect(error, isA<TimeoutException>());
    });

    test('should run in specified frame xpath', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame2', t.server.EMPTY_PAGE);
      final frame1 = page().frames()[1];
      final frame2 = page().frames()[2];
      final waitForXPathPromise =
          frame2.waitForSelector('//div', state: WaitForSelectorState.attached);
      await frame1.evaluate(addElement('div'));
      await frame2.evaluate(addElement('div'));
      final eHandle = (await waitForXPathPromise)!;
      expect(await eHandle.ownerFrame(), frame2);
    });

    test('should throw when frame is detached xpath', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final waitPromise = errorOf(frame.waitForSelector('//*[@class="box"]'));
      await detachFrame(page(), 'frame1');
      expect('${await waitPromise}', contains('Frame was detached'));
    });

    test('should return the element handle xpath', () async {
      final waitForXPath = page().waitForSelector('//*[@class="zombo"]');
      await page().setContent("<div class='zombo'>anything</div>");
      expect(await (await waitForXPath)!.evaluate('(x) => x.textContent'),
          'anything');
    });

    test('should allow you to select an element with single slash xpath',
        () async {
      await page().setContent('<div>some text</div>');
      final waitForXPath = page().waitForSelector('//html/body/div');
      expect(await (await waitForXPath)!.evaluate('(x) => x.textContent'),
          'some text');
    });

    test('should correctly handle hidden shadow host', () async {
      await page().setContent('''
    <x-host hidden></x-host>
    <script>
      const host = document.querySelector('x-host');
      const root = host.attachShadow({ mode: 'open' });
      const style = document.createElement('style');
      style.textContent = ':host([hidden]) { display: none; }';
      root.appendChild(style);
      const child = document.createElement('div');
      child.textContent = 'Find me';
      root.appendChild(child);
    </script>
  ''');
      expect(await page().mainFrame().textContent('div'), 'Find me');
      await page().waitForSelector('div', state: WaitForSelectorState.hidden);
    });

    test('should work when navigating before node adoption', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<div>Hello</div>');

      var navigatedOnce = false;
      Future<void> beforeAdoptNode() async {
        if (!navigatedOnce) {
          navigatedOnce = true;
          await page().goto('${t.server.PREFIX}/one-style.html');
        }
      }

      final div = await runWithActionTestHooks(
          ActionTestHooks(beforeAdoptNode: beforeAdoptNode),
          () => page().waitForSelector('div'));

      // This text is coming from /one-style.html
      expect(await div!.textContent(), 'hello, world!');
    });

    test('should fail when navigating while on handle', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<div>Hello</div>');

      var navigatedOnce = false;
      Future<void> beforeAdoptNode() async {
        if (!navigatedOnce) {
          navigatedOnce = true;
          await page().goto('${t.server.PREFIX}/one-style.html');
        }
      }

      final body = (await page().waitForSelector('body'))!;
      final error = await errorOf(runWithActionTestHooks(
          ActionTestHooks(beforeAdoptNode: beforeAdoptNode),
          () => body.waitForSelector('div')));
      expect('$error', contains("waiting for locator('div') to be visible"));
    });
    test('should fail if element handle was detached while waiting', () async {
      await page().setContent('<button>hello</button>');
      final button = (await page().querySelector('button'))!;
      final promise = errorOf(button.waitForSelector('something'));
      await page().waitForTimeout(const Duration(milliseconds: 100));
      await page().evaluate("() => document.body.innerText = ''");
      expect(
          '${await promise}', contains('Element is not attached to the DOM'));
    });
    test(
        'should succeed if element handle was detached while waiting for hidden',
        () async {
      await page().setContent('<button>hello</button>');
      final button = (await page().querySelector('button'))!;
      final promise = button.waitForSelector('something',
          state: WaitForSelectorState.hidden);
      await page().waitForTimeout(const Duration(seconds: 1));
      await page().evaluate("() => document.body.innerText = ''");
      await promise;
    });
    test(
        'should succeed if element handle was detached while waiting for detached',
        () async {
      await page().setContent('<button>hello</button>');
      final button = (await page().querySelector('button'))!;
      final promise = button.waitForSelector('something',
          state: WaitForSelectorState.detached);
      await page().waitForTimeout(const Duration(seconds: 1));
      await page().evaluate("() => document.body.innerText = ''");
      await promise;
    });
  });
}
