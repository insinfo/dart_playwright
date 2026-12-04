// Porte de tests/page/locator-wait-for-function.spec.ts.
//
// O porte nao tem `Locator.waitForFunction` (so `Page`/`Frame.waitForFunction`,
// sem o elemento como argumento); todos os testes ficam pulados, com o corpo
// mais proximo que compila e a chamada do upstream num comentario. Os dois
// testes de `signal` dependem de AbortSignal, que o Dart nao tem. O
// `window.builtins.setTimeout` do upstream e o `setTimeout` da pagina: o porte
// nao instala `builtins`.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noApi = 'API: Locator nao tem waitForFunction';
const _noSignal = 'API: Locator nao tem waitForFunction, e o Dart nao tem '
    'AbortSignal (opcao signal)';

void main() {
  pageSpecs('locator-wait-for-function.spec.ts', (t) {
    test('should wait for an attribute to appear', () async {
      await t.page.setContent('<button id=toggle>Menu</button>');
      await t.page.evaluate(
          "() => setTimeout(() => document.querySelector('#toggle').setAttribute('aria-expanded', 'true'), 1000)");
      // Upstream: page.locator('#toggle').waitForFunction(
      //   element => element.hasAttribute('aria-expanded')).
      await t.page.waitForFunction(
          "() => document.querySelector('#toggle').hasAttribute('aria-expanded')");
    }, skip: _noApi);

    test('should return immediately when already truthy', () async {
      await t.page.setContent('<div id=target>yes</div>');
      // Upstream: expect(await page.locator('#target').waitForFunction(
      //   element => element.textContent === 'yes')).toBe(undefined).
      await t.page.waitForFunction(
          "() => document.querySelector('#target').textContent === 'yes'");
    }, skip: _noApi);

    test('should accept ElementHandle arguments', () async {
      await t.page.setContent('<div id=a></div><div id=b>value</div>');
      final handle = await t.page.querySelector('#b');
      // Upstream: page.locator('#a').waitForFunction(
      //   (element, other) => other.textContent === 'value', handle).
      await t.page.waitForFunction("other => other.textContent === 'value'",
          arg: handle);
    }, skip: _noApi);

    test('should accept string expression', () async {
      await t.page.setContent('<div id=target>yes</div>');
      // Upstream: page.locator('#target').waitForFunction(
      //   `element => element.textContent === 'yes'`).
      await t.page.waitForFunction(
          "() => document.querySelector('#target').textContent === 'yes'");
    }, skip: _noApi);

    test('should resolve a promise returned by the predicate', () async {
      await t.page.setContent('<div id=target>yes</div>');
      // Upstream: page.locator('#target').waitForFunction(
      //   async element => element.textContent === 'yes').
      await t.page.waitForFunction(
          "async () => document.querySelector('#target').textContent === 'yes'");
    }, skip: _noApi);

    test('should wait for element to appear and survive rerender', () async {
      await t.page.setContent('<span>nothing here</span>');
      await t.page.evaluate('''() => {
        let count = 0;
        let prev = null;
        const tick = () => {
          ++count;
          const next = document.createElement('div');
          next.id = 'target';
          next.textContent = String(count);
          if (prev)
            prev.remove();
          document.body.appendChild(next);
          prev = next;
          if (count < 3)
            setTimeout(tick, 500);
        };
        setTimeout(tick, 500);
      }''');
      // Upstream: page.locator('#target').waitForFunction(
      //   element => element.textContent === '3').
      await t.page.waitForFunction(
          "() => document.querySelector('#target')?.textContent === '3'");
    }, skip: _noApi);

    test('should throw when predicate throws', () async {
      await t.page.setContent('<div id=target>no</div>');
      // Upstream: page.locator('#target').waitForFunction(
      //   () => { throw new Error('oh my'); }).
      final error = await errorOf(
          t.page.waitForFunction("() => { throw new Error('oh my'); }"));
      expect('$error', contains('oh my'));
    }, skip: _noApi);

    test('should throw on strict mode violation', () async {
      await t.page.setContent('<div class=x>1</div><div class=x>2</div>');
      // Upstream: page.locator('div.x').waitForFunction(() => true).
      final error =
          await errorOf(t.page.locator('div.x').evaluate('() => true'));
      expect('$error', contains('strict mode violation'));
    }, skip: _noApi);

    test('should abort via signal', () async {
      await t.page.setContent('<div id=target>no</div>');
      // Upstream: waitForFunction(element => element.textContent === 'yes',
      //   undefined, { timeout: 0, signal: controller.signal }); depois de
      //   100ms controller.abort(reason): error.name === 'AbortError' e
      //   error.cause === reason.
    }, skip: _noSignal);

    test('should abort via already-aborted signal', () async {
      await t.page.setContent('<div id=target>no</div>');
      // Upstream: controller.abort('already aborted') antes de
      //   waitForFunction(() => true, undefined, { signal }):
      //   error.name === 'AbortError' e error.cause === 'already aborted'.
    }, skip: _noSignal);
  });
}
