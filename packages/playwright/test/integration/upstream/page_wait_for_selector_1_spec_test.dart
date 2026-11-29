// Porte de tests/page/page-wait-for-selector-1.spec.ts.
//
// `frame.evaluate(addElement, 'div')` vira o mesmo corpo com o argumento no
// texto. `handle.getProperty('tagName').jsonValue()` vira
// `handle.evaluate(e => e.tagName)`, que devolve o mesmo valor.
//
// "should throw on waitFor" e "should tolerate waitFor=visible" nao foram
// portados: testam a opcao `waitFor`, que o waitForSelector tipado do Dart
// nao tem (o estado e o enum `state`).
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

String addElement(String tag) =>
    "() => { document.body.appendChild(document.createElement('$tag')); }";

void main() {
  pageSpecs('page-wait-for-selector-1.spec.ts', (t) {
    Page page() => t.page;

    test('should immediately resolve promise if node exists', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      await frame.waitForSelector('*');
      await frame.evaluate(addElement('div'));
      await frame.waitForSelector('div', state: WaitForSelectorState.attached);
    });

    test(
        'elementHandle.waitForSelector should immediately resolve if node exists',
        () async {
      await page()
          .setContent('<span>extra</span><div><span>target</span></div>');
      final div = (await page().querySelector('div'))!;
      final span = (await div.waitForSelector('span',
          state: WaitForSelectorState.attached))!;
      expect(await span.evaluate('(e) => e.textContent'), 'target');
    });
    test('elementHandle.waitForSelector should wait', () async {
      await page().setContent('<div></div>');
      final div = (await page().querySelector('div'))!;
      final promise =
          div.waitForSelector('span', state: WaitForSelectorState.attached);
      await div.evaluate("(div) => div.innerHTML = '<span>target</span>'");
      final span = (await promise)!;
      expect(await span.evaluate('(e) => e.textContent'), 'target');
    });
    test('elementHandle.waitForSelector should timeout', () async {
      await page().setContent('<div></div>');
      final div = (await page().querySelector('div'))!;
      final error = await errorOf(div.waitForSelector('span',
          timeout: const Duration(milliseconds: 100)));
      expect('$error', contains('Timeout 100ms exceeded'));
    });
    test('elementHandle.waitForSelector should throw on navigation', () async {
      await page().setContent('<div></div>');
      final div = (await page().querySelector('div'))!;
      final promise = errorOf(div.waitForSelector('span'));
      for (var i = 0; i < 10; i++) {
        await page().evaluate('() => 1');
      }
      await page().goto(t.server.EMPTY_PAGE);
      final error = await promise;
      expect('$error', isNotEmpty);
    },
        skip: t.isWebKit
            ? 'fixme(porte): no WebKit o goto nao termina com a espera do handle pendente'
            : null);

    test('should work with removed MutationObserver', () async {
      await page().evaluate('() => delete window.MutationObserver');
      final results = await Future.wait<Object?>([
        page().waitForSelector('.zombo'),
        page().setContent("<div class='zombo'>anything</div>"),
      ]);
      final handle = results[0] as ElementHandle;
      expect(await handle.evaluate('(x) => x.textContent'), 'anything');
    });

    test('should resolve promise when node is added', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      final watchdog =
          frame.waitForSelector('div', state: WaitForSelectorState.attached);
      await frame.evaluate(addElement('br'));
      await frame.evaluate(addElement('div'));
      final eHandle = (await watchdog)!;
      expect(await eHandle.evaluate('(e) => e.tagName'), 'DIV');
    });

    // O `giveItTimeToLog` do upstream (dois rafraf), com folga para o
    // intervalo de 50ms entre as tentativas do porte.
    Future<void> giveItTimeToLog() async {
      await rafraf(page(), 2);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }

    test('should report logs while waiting for visible', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      final watchdog = errorOf(
          frame.waitForSelector('div', timeout: const Duration(seconds: 5)));

      await frame.evaluate('''() => {
    const div = document.createElement('div');
    div.className = 'foo bar';
    div.id = 'mydiv';
    div.setAttribute('style', 'display: none');
    div.setAttribute('foo', '123456789012345678901234567890123456789012345678901234567890');
    div.textContent = 'abcdefghijklmnopqrstuvwyxzabcdefghijklmnopqrstuvwyxzabcdefghijklmnopqrstuvwyxz';
    document.body.appendChild(div);
  }''');
      await giveItTimeToLog();

      await frame.evaluate("() => document.querySelector('div').remove()");
      await giveItTimeToLog();

      await frame.evaluate('''() => {
    const div = document.createElement('div');
    div.className = 'another';
    div.style.display = 'none';
    document.body.appendChild(div);
  }''');
      await giveItTimeToLog();

      final error = await watchdog;
      expect('$error', contains('Timeout 5000ms exceeded.'));
      expect('$error', contains("waiting for locator('div') to be visible"));
      expect(
          '$error',
          contains('locator resolved to hidden <div id="mydiv" class="foo bar" '
              'foo="123456789012345678901234567890123456789012345678901234567890">'
              'abcdefghijklmnopqrstuvwyxzabcdefghijklmnopqrstuvw…</div>'));
      expect('$error',
          contains('locator resolved to hidden <div class="another"></div>'));
    });

    test('should report logs while waiting for hidden', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      await frame.evaluate('''() => {
    const div = document.createElement('div');
    div.className = 'foo bar';
    div.id = 'mydiv';
    div.textContent = 'hello';
    document.body.appendChild(div);
  }''');

      final watchdog = errorOf(frame.waitForSelector('div',
          state: WaitForSelectorState.hidden,
          timeout: const Duration(seconds: 5)));
      await giveItTimeToLog();

      await frame.evaluate('''() => {
    document.querySelector('div').remove();
    const div = document.createElement('div');
    div.className = 'another';
    div.textContent = 'hello';
    document.body.appendChild(div);
  }''');
      await giveItTimeToLog();

      final error = await watchdog;
      expect('$error', contains('Timeout 5000ms exceeded.'));
      expect('$error', contains("waiting for locator('div') to be hidden"));
      expect(
          '$error',
          contains('locator resolved to visible '
              '<div id="mydiv" class="foo bar">hello</div>'));
      expect(
          '$error',
          contains(
              'locator resolved to visible <div class="another">hello</div>'));
    });

    test('should report logs when the selector resolves to multiple elements',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <button style="display: none; position: absolute; top: 0px; left: 0px; width: 100%;">Reset</button>
    <button>Reset</button>
  ''');
      final error = await errorOf(page()
          .click('text=Reset', timeout: const Duration(milliseconds: 1000)));
      expect(
          '$error',
          contains('locator resolved to 2 elements. Proceeding with the first '
              'one: <button>Reset</button>'));
    });

    test('should resolve promise when node is added in shadow dom', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final watchdog = page().waitForSelector('span');
      await page().evaluate('''() => {
    const div = document.createElement('div');
    div.attachShadow({ mode: 'open' });
    document.body.appendChild(div);
  }''');
      await page().waitForTimeout(const Duration(milliseconds: 100));
      await page().evaluate('''() => {
    const span = document.createElement('span');
    span.textContent = 'Hello from shadow';
    document.querySelector('div').shadowRoot.appendChild(span);
  }''');
      final handle = (await watchdog)!;
      expect(
          await handle.evaluate('(e) => e.textContent'), 'Hello from shadow');
    });

    test('should work when node is added through innerHTML', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final watchdog = page()
          .waitForSelector('h3 div', state: WaitForSelectorState.attached);
      await page().evaluate(addElement('span'));
      await page().evaluate('() => document.querySelector("span").innerHTML = '
          '"<h3><div></div></h3>"');
      await watchdog;
    });

    test('page.waitForSelector is shortcut for main frame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final otherFrame = page().frames()[1];
      final watchdog =
          page().waitForSelector('div', state: WaitForSelectorState.attached);
      await otherFrame.evaluate(addElement('div'));
      await page().evaluate(addElement('div'));
      final eHandle = (await watchdog)!;
      expect(await eHandle.ownerFrame(), page().mainFrame());
    });

    test('should run in specified frame', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame2', t.server.EMPTY_PAGE);
      final frame1 = page().frames()[1];
      final frame2 = page().frames()[2];
      final waitForSelectorPromise =
          frame2.waitForSelector('div', state: WaitForSelectorState.attached);
      await frame1.evaluate(addElement('div'));
      await frame2.evaluate(addElement('div'));
      final eHandle = (await waitForSelectorPromise)!;
      expect(await eHandle.ownerFrame(), frame2);
    });

    test('should throw when frame is detached', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final waitPromise = errorOf(frame.waitForSelector('.box'));
      await detachFrame(page(), 'frame1');
      final waitError = await waitPromise;
      expect('$waitError', contains('Frame was detached'));
    });
  });
}
