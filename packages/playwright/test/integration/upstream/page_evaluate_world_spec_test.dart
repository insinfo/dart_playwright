// Porte de tests/page/page-evaluate-world.spec.ts.
//
// O porte nao tem a opcao `world` ('main' | 'utility') de evaluate,
// Locator.evaluate/evaluateAll e $eval/$$eval (Page e ElementHandle). Todos
// os testes ficam pulados; o corpo mantem as chamadas no mundo principal e
// deixa as do mundo utilitario em comentario, com o valor esperado.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noWorld = "API: evaluate/\$eval/locator.evaluate sem a opcao world "
    "('main' | 'utility')";

const _children = '''
    <div id=parent>
      <div class=child data-value=1>one</div>
      <div class=child data-value=2>two</div>
    </div>
  ''';

void main() {
  pageSpecs('page-evaluate-world.spec.ts', (t) {
    Page page() => t.page;

    test('should evaluate in different worlds', () async {
      await page().evaluate("() => window.marker = 'main'");
      // page.evaluate(() => window.marker = 'utility', undefined,
      //     { world: 'utility' });
      expect(await page().evaluate('() => window.marker'), 'main');
      // { world: 'main' } -> 'main'; { world: 'utility' } -> 'utility'.
    }, skip: _noWorld);

    test('should share the dom between worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => document.querySelector('.child')"
          ".setAttribute('data-from-main', 'yes')");
      // O mesmo com 'data-from-utility' em { world: 'utility' }.
      // Para world em ['main', 'utility']:
      final attributes = await page().evaluate('''() => {
        const child = document.querySelector('.child');
        return {
          value: child.getAttribute('data-value'),
          fromMain: child.getAttribute('data-from-main'),
          fromUtility: child.getAttribute('data-from-utility'),
          text: child.textContent,
        };
      }''');
      expect(attributes, {
        'value': '1',
        'fromMain': 'yes',
        'fromUtility': 'yes',
        'text': 'one'
      });
    }, skip: _noWorld);

    test('should evaluate in different worlds in a frame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame =
          await attachFrame(page(), 'frame1', '${t.server.EMPTY_PAGE}?frame');
      await frame.evaluate("() => window.marker = 'main'");
      expect(await frame.evaluate('() => window.marker'), 'main');
      // { world: 'utility' } -> undefined.
      // Worlds are per-frame, so the main frame is not affected.
      expect(await page().evaluate('() => window.marker'), isNull);
      // frame.evaluate(() => location.search, undefined,
      //     { world: 'utility' }) -> '?frame'.
    }, skip: _noWorld);

    test('should evaluate locator in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final locator = page().locator('.child').first;
      expect(await locator.evaluate('e => window.marker'), 'main');
      // { world: 'utility' } -> undefined.
      // The element is the same in both worlds.
      expect(
          await locator.evaluate(
              "e => e.getAttribute('data-value') + '/' + e.textContent"),
          '1/one');
    }, skip: _noWorld);

    test('should evaluate all in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final locator = page().locator('.child');
      expect(await locator.evaluateAll('ee => window.marker'), 'main');
      // { world: 'utility' } -> undefined.
      // The elements are the same in both worlds.
      expect(
          await locator.evaluateAll("ee => ee.map(e => e.getAttribute("
              "'data-value') + '/' + e.textContent)"),
          ['1/one', '2/two']);
    }, skip: _noWorld);

    test('should eval on selector in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      expect(
          await page().evalOnSelector('.child', 'e => window.marker'), 'main');
      // { world: 'utility' } -> undefined.
      expect(await page().evalOnSelectorAll('.child', 'ee => window.marker'),
          'main');
      // { world: 'utility' } -> undefined.
      // Para world em ['main', 'utility']:
      expect(
          await page()
              .evalOnSelector('.child', "e => e.getAttribute('data-value')"),
          '1');
      expect(
          await page()
              .evalOnSelectorAll('.child', 'ee => ee.map(e => e.textContent)'),
          ['one', 'two']);
    }, skip: _noWorld);

    test('should eval on selector inside an element handle in different worlds',
        () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final parent = (await page().querySelector('#parent'))!;
      expect(
          await parent.evalOnSelector('.child', 'e => window.marker'), 'main');
      // { world: 'utility' } -> undefined.
      expect(await parent.evalOnSelectorAll('.child', 'ee => window.marker'),
          'main');
      // { world: 'utility' } -> undefined.
      // Para world em ['main', 'utility']:
      expect(
          await parent.evalOnSelector(
              '.child', "e => e.getAttribute('data-value')"),
          '1');
      expect(
          await parent.evalOnSelectorAll(
              '.child', 'ee => ee.map(e => e.textContent)'),
          ['one', 'two']);
    }, skip: _noWorld);

    test('should isolate the utility world from main world tampering',
        () async {
      await page().setContent(_children);
      await page().evaluate('''() => {
        Element.prototype.getAttribute = () => 'tampered';
      }''');
      final locator = page().locator('.child').first;
      expect(await locator.evaluate("e => e.getAttribute('data-value')"),
          'tampered');
      // { world: 'utility' } -> '1'.
    }, skip: _noWorld);
  });
}
