// Porte de tests/page/page-dispatchevent.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-dispatchevent.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();

    test('should dispatch click event @smoke', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    });

    test('should dispatch click event properties', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      expect(await page().evaluate('bubbles'), isTrue);
      expect(await page().evaluate('cancelable'), isTrue);
      expect(await page().evaluate('composed'), isTrue);
    });

    test('should dispatch click svg', () async {
      await page().setContent('''
    <svg height="100" width="100">
      <circle onclick="javascript:window.__CLICKED=42" cx="50" cy="50" r="40" stroke="black" stroke-width="3" fill="red" />
    </svg>
  ''');
      await main().dispatchEvent('circle', 'click');
      expect(await page().evaluate('() => window["__CLICKED"]'), 42);
    });

    test('should dispatch click on a span with an inline element inside',
        () async {
      await page().setContent('''
    <style>
    span::before {
      content: 'q';
    }
    </style>
    <span onclick='javascript:window.CLICKED=42'></span>
  ''');
      await main().dispatchEvent('span', 'click');
      expect(await page().evaluate('() => window["CLICKED"]'), 42);
    });

    test('should dispatch click after navigation ', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    });

    test('should dispatch click after a cross origin navigation ', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/input/button.html');
      await main().dispatchEvent('button', 'click');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should not fail when element is blocked on hover', () async {
      await page().setContent('''<style>
    container { display: block; position: relative; width: 200px; height: 50px; }
    div, button { position: absolute; left: 0; top: 0; bottom: 0; right: 0; }
    div { pointer-events: none; }
    container:hover div { pointer-events: auto; background: red; }
  </style>
  <container>
    <button onclick="window.clicked=true">Click me</button>
    <div></div>
  </container>''');
      await main().dispatchEvent('button', 'click');
      expect(await page().evaluate('() => window["clicked"]'), isTrue);
    });

    test('should dispatch click when node is added in shadow dom', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final watchdog = main().dispatchEvent('span', 'click');
      await page().evaluate('''() => {
    const div = document.createElement('div');
    div.attachShadow({ mode: 'open' });
    document.body.appendChild(div);
  }''');
      await page().waitForTimeout(const Duration(milliseconds: 100));
      await page().evaluate('''() => {
    const span = document.createElement('span');
    span.textContent = 'Hello from shadow';
    span.addEventListener('click', () => window['clicked'] = true);
    document.querySelector('div').shadowRoot.appendChild(span);
  }''');
      await watchdog;
      expect(await page().evaluate('() => window["clicked"]'), true);
    });

    test('should be atomic', () async {
      // Os motores valem para o processo, como no upstream; o spec roda uma
      // vez por navegador no mesmo processo, entao o segundo registro sobra.
      try {
        await t.playwright.selectors.register('dispatchEvent', '''({
    query(root, selector) {
      const result = root.querySelector(selector);
      if (result)
        void Promise.resolve().then(() => result.onclick = '');
      return result;
    },
    queryAll(root, selector) {
      const result = Array.from(root.querySelectorAll(selector));
      for (const e of result)
        void Promise.resolve().then(() => e.onclick = null);
      return result;
    }
  })''');
      } on ArgumentError catch (error) {
        if (!'${error.message}'.contains('already registered')) rethrow;
      }
      await page().goto(
          'data:text/html,<div onclick="window._clicked=true">Hello</div>');
      await main().dispatchEvent('dispatchEvent=div', 'click');
      expect(await page().evaluate('() => window["_clicked"]'), true);
    });

    test('should dispatch drag drop events', () async {
      await page().goto('${t.server.PREFIX}/drag-n-drop.html');
      final dataTransfer =
          await page().evaluateHandle('() => new DataTransfer()');
      await page().dispatchEvent('#source', 'dragstart',
          eventInit: {'dataTransfer': dataTransfer});
      await page().dispatchEvent('#target', 'drop',
          eventInit: {'dataTransfer': dataTransfer});
      final source = await page().querySelector('#source');
      final target = await page().querySelector('#target');
      expect(
          await page().evaluate(
              '({ source, target }) => source.parentElement === target',
              arg: {'source': source, 'target': target}),
          true);
    });

    test('should dispatch drag drop events via ElementHandles', () async {
      await page().goto('${t.server.PREFIX}/drag-n-drop.html');
      final dataTransfer =
          await page().evaluateHandle('() => new DataTransfer()');
      final source = (await page().querySelector('#source'))!;
      await source.dispatchEvent('dragstart',
          eventInit: {'dataTransfer': dataTransfer});
      final target = (await page().querySelector('#target'))!;
      await target
          .dispatchEvent('drop', eventInit: {'dataTransfer': dataTransfer});
      expect(
          await page().evaluate(
              '({ source, target }) => source.parentElement === target',
              arg: {'source': source, 'target': target}),
          true);
    });
    test('should dispatch click event via ElementHandles', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      final button = (await page().querySelector('button'))!;
      await button.dispatchEvent('click');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    });

    test('should dispatch wheel event', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      final eventsHandle =
          await page().locator('body').evaluateHandle('''(e) => {
    const events = [];
    e.addEventListener('wheel', event => {
      events.push(event);
      console.log(event);
    });
    return events;
  }''');
      await page()
          .locator('body')
          .dispatchEvent('wheel', eventInit: {'deltaX': 100, 'deltaY': 200});
      expect(await eventsHandle.evaluate('(e) => e.length'), 1);
      expect(await eventsHandle.evaluate('(e) => e[0] instanceof WheelEvent'),
          isTrue);
      expect(
          await eventsHandle.evaluate(
              '(e) => ({ deltaX: e[0].deltaX, deltaY: e[0].deltaY })'),
          {'deltaX': 100, 'deltaY': 200});
    });

    test('should dispatch device orientation event', () async {
      await page().goto('${t.server.PREFIX}/device-orientation.html');
      await page().locator('html').dispatchEvent('deviceorientation',
          eventInit: {'alpha': 10, 'beta': 20, 'gamma': 30});
      expect(await page().evaluate('result'), 'Oriented');
      expect(await page().evaluate('alpha'), 10);
      expect(await page().evaluate('beta'), 20);
      expect(await page().evaluate('gamma'), 30);
      // toBeFalsy: o WebKit deixa `absolute` como null.
      expect(await page().evaluate('absolute'), anyOf(isNull, isFalse));
    });

    test('should dispatch absolute device orientation event', () async {
      await page().goto('${t.server.PREFIX}/device-orientation.html');
      await page().locator('html').dispatchEvent('deviceorientationabsolute',
          eventInit: {'alpha': 10, 'beta': 20, 'gamma': 30, 'absolute': true});
      expect(await page().evaluate('result'), 'Oriented');
      expect(await page().evaluate('alpha'), 10);
      expect(await page().evaluate('beta'), 20);
      expect(await page().evaluate('gamma'), 30);
      expect(await page().evaluate('absolute'), isTrue);
    });

    test('should dispatch device motion event', () async {
      await page().goto('${t.server.PREFIX}/device-motion.html');
      await page().locator('html').dispatchEvent('devicemotion', eventInit: {
        'acceleration': {'x': 10, 'y': 20, 'z': 30},
        'accelerationIncludingGravity': {'x': 15, 'y': 25, 'z': 35},
        'rotationRate': {'alpha': 5, 'beta': 10, 'gamma': 15},
        'interval': 16,
      });
      expect(await page().evaluate('result'), 'Moved');
      expect(await page().evaluate('acceleration.x'), 10);
      expect(await page().evaluate('acceleration.y'), 20);
      expect(await page().evaluate('acceleration.z'), 30);
      expect(await page().evaluate('accelerationIncludingGravity.x'), 15);
      expect(await page().evaluate('accelerationIncludingGravity.y'), 25);
      expect(await page().evaluate('accelerationIncludingGravity.z'), 35);
      expect(await page().evaluate('rotationRate.alpha'), 5);
      expect(await page().evaluate('rotationRate.beta'), 10);
      expect(await page().evaluate('rotationRate.gamma'), 15);
      expect(await page().evaluate('interval'), 16);
    });

    test('should throw if argument is from different frame', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      {
        final dataTransfer =
            await page().frames()[1].evaluateHandle('() => new DataTransfer()');
        await page()
            .frameLocator('iframe')
            .locator('div')
            .dispatchEvent('drop', eventInit: {'dataTransfer': dataTransfer});
      }
      {
        final dataTransfer =
            await page().evaluateHandle('() => new DataTransfer()');
        final error = await errorOf(page()
            .frameLocator('iframe')
            .locator('div')
            .dispatchEvent('drop', eventInit: {'dataTransfer': dataTransfer}));
        expect(
            '$error',
            contains(
                'JSHandles can be evaluated only in the context they were created!'));
      }
    });
  });
}
