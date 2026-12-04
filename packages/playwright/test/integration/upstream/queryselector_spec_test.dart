// Porte de tests/page/queryselector.spec.ts.
//
// O `page.$`/`page.$$` do upstream e `page.querySelector`/
// `page.querySelectorAll` no porte. 'should throw for non-string selector'
// fica pulado: o seletor e `String` nao nulo em Dart, e `null` nem compila.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('queryselector.spec.ts', (t) {
    Page page() => t.page;

    test('should throw for non-string selector', () async {
      // const error = await page.$(null).catch(e => e);
      // expect(error.message).toContain('selector: expected string, got object');
    },
        skip: 'o seletor e String nao nulo em Dart; o upstream confere o erro '
            'de validacao de page.\$(null)');

    test('should query existing element with css selector @smoke', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('css=section');
      expect(element, isNotNull);
    });

    test('should query existing element with text selector', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('text="test"');
      expect(element, isNotNull);
    });

    test('should query existing element with xpath selector', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('xpath=/html/body/section');
      expect(element, isNotNull);
    });

    test('should return null for non-existing element', () async {
      final element = await page().querySelector('non-existing-element');
      expect(element, isNull);
    });

    test('should auto-detect xpath selector', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('//html/body/section');
      expect(element, isNotNull);
    });

    test('should auto-detect xpath selector with starting parenthesis',
        () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('(//section)[1]');
      expect(element, isNotNull);
    });

    test('should auto-detect xpath selector starting with ..', () async {
      await page()
          .setContent('<div><section>test</section><span></span></div>');
      final span = (await page().querySelector('"test" >> ../span'))!;
      expect(await span.evaluate('e => e.nodeName'), 'SPAN');
      final div = (await page().querySelector('"test" >> ..'))!;
      expect(await div.evaluate('e => e.nodeName'), 'DIV');
    });

    test('should auto-detect text selector', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('"test"');
      expect(element, isNotNull);
    });

    test('should auto-detect css selector', () async {
      await page().setContent('<section>test</section>');
      final element = await page().querySelector('section');
      expect(element, isNotNull);
    });

    test('should support >> syntax', () async {
      await page().setContent('<section><div>test</div></section>');
      final element = await page().querySelector('css=section >> css=div');
      expect(element, isNotNull);
    });

    test('should query existing elements', () async {
      await page().setContent('<div>A</div><br/><div>B</div>');
      final elements = await page().querySelectorAll('div');
      expect(elements.length, 2);
      final promises = elements.map(
          (element) => page().evaluate('e => e.textContent', arg: element));
      expect(await Future.wait(promises), ['A', 'B']);
    });

    test('should return empty array if nothing is found', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final elements = await page().querySelectorAll('div');
      expect(elements.length, 0);
    });

    test('xpath should query existing element', () async {
      await page().setContent('<section>test</section>');
      final elements =
          await page().querySelectorAll('xpath=/html/body/section');
      expect(elements[0], isNotNull);
      expect(elements.length, 1);
    });

    test('xpath should return empty array for non-existing element', () async {
      final element =
          await page().querySelectorAll('//html/body/non-existing-element');
      expect(element, isEmpty);
    });

    test('xpath should return multiple elements', () async {
      await page().setContent('<div></div><div></div>');
      final elements = await page().querySelectorAll('xpath=/html/body/div');
      expect(elements.length, 2);
    });

    test(r'$$ should work with bogus Array.from', () async {
      await page().setContent('<div>hello</div><div></div>');
      final div1 = await page().evaluateHandle('''() => {
        Array.from = () => [];
        return document.querySelector('div');
      }''');
      final elements = await page().querySelectorAll('div');
      expect(elements.length, 2);
      // Check that element handle is functional and belongs to the main world.
      expect(
          await elements[0].evaluate('(div, div1) => div === div1', arg: div1),
          true);
    });
  });
}
