// Porte de tests/page/page-evaluate-world.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _children = '''
    <div id=parent>
      <div class=child data-value=1>one</div>
      <div class=child data-value=2>two</div>
    </div>
  ''';

const _worlds = [EvaluationWorld.main, EvaluationWorld.utility];

void main() {
  pageSpecs('page-evaluate-world.spec.ts', (t) {
    Page page() => t.page;
    const utility = EvaluationWorld.utility;

    test('should evaluate in different worlds', () async {
      await page().evaluate("() => window.marker = 'main'");
      await page().evaluate("() => window.marker = 'utility'", world: utility);
      expect(await page().evaluate('() => window.marker'), 'main');
      expect(
          await page()
              .evaluate('() => window.marker', world: EvaluationWorld.main),
          'main');
      expect(await page().evaluate('() => window.marker', world: utility),
          'utility');
    });

    test('should share the dom between worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => document.querySelector('.child')"
          ".setAttribute('data-from-main', 'yes')");
      await page().evaluate(
          "() => document.querySelector('.child')"
          ".setAttribute('data-from-utility', 'yes')",
          world: utility);
      for (final world in _worlds) {
        final attributes = await page().evaluate('''() => {
          const child = document.querySelector('.child');
          return {
            value: child.getAttribute('data-value'),
            fromMain: child.getAttribute('data-from-main'),
            fromUtility: child.getAttribute('data-from-utility'),
            text: child.textContent,
          };
        }''', world: world);
        expect(attributes, {
          'value': '1',
          'fromMain': 'yes',
          'fromUtility': 'yes',
          'text': 'one'
        });
      }
    });

    test('should evaluate in different worlds in a frame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame =
          await attachFrame(page(), 'frame1', '${t.server.EMPTY_PAGE}?frame');
      await frame.evaluate("() => window.marker = 'main'");
      expect(
          await frame.evaluate('() => window.marker',
              world: EvaluationWorld.main),
          'main');
      expect(
          await frame.evaluate('() => window.marker', world: utility), isNull);
      // Worlds are per-frame, so the main frame is not affected.
      expect(await page().evaluate('() => window.marker'), isNull);
      expect(await frame.evaluate('() => location.search', world: utility),
          '?frame');
    });

    test('should evaluate locator in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final locator = page().locator('.child').first;
      expect(await locator.evaluate('e => window.marker'), 'main');
      expect(
          await locator.evaluate('e => window.marker', world: utility), isNull);
      // The element is the same in both worlds.
      for (final world in _worlds) {
        expect(
            await locator.evaluate(
                "e => e.getAttribute('data-value') + '/' + e.textContent",
                world: world),
            '1/one');
      }
    });

    test('should evaluate all in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final locator = page().locator('.child');
      expect(await locator.evaluateAll('ee => window.marker'), 'main');
      expect(await locator.evaluateAll('ee => window.marker', world: utility),
          isNull);
      // The elements are the same in both worlds.
      for (final world in _worlds) {
        expect(
            await locator.evaluateAll(
                "ee => ee.map(e => e.getAttribute('data-value') + '/' + "
                'e.textContent)',
                world: world),
            ['1/one', '2/two']);
      }
    });

    test('should eval on selector in different worlds', () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      expect(
          await page().evalOnSelector('.child', 'e => window.marker'), 'main');
      expect(
          await page()
              .evalOnSelector('.child', 'e => window.marker', world: utility),
          isNull);
      expect(await page().evalOnSelectorAll('.child', 'ee => window.marker'),
          'main');
      expect(
          await page().evalOnSelectorAll('.child', 'ee => window.marker',
              world: utility),
          isNull);
      for (final world in _worlds) {
        expect(
            await page().evalOnSelector(
                '.child', "e => e.getAttribute('data-value')",
                world: world),
            '1');
        expect(
            await page().evalOnSelectorAll(
                '.child', 'ee => ee.map(e => e.textContent)',
                world: world),
            ['one', 'two']);
      }
    });

    test('should eval on selector inside an element handle in different worlds',
        () async {
      await page().setContent(_children);
      await page().evaluate("() => window.marker = 'main'");
      final parent = (await page().querySelector('#parent'))!;
      expect(
          await parent.evalOnSelector('.child', 'e => window.marker'), 'main');
      expect(
          await parent.evalOnSelector('.child', 'e => window.marker',
              world: utility),
          isNull);
      expect(await parent.evalOnSelectorAll('.child', 'ee => window.marker'),
          'main');
      expect(
          await parent.evalOnSelectorAll('.child', 'ee => window.marker',
              world: utility),
          isNull);
      for (final world in _worlds) {
        expect(
            await parent.evalOnSelector(
                '.child', "e => e.getAttribute('data-value')",
                world: world),
            '1');
        expect(
            await parent.evalOnSelectorAll(
                '.child', 'ee => ee.map(e => e.textContent)',
                world: world),
            ['one', 'two']);
      }
    });

    test('should isolate the utility world from main world tampering',
        () async {
      await page().setContent(_children);
      await page().evaluate(
          "() => { Element.prototype.getAttribute = () => 'tampered'; }");
      final locator = page().locator('.child').first;
      expect(await locator.evaluate("e => e.getAttribute('data-value')"),
          'tampered');
      expect(
          await locator.evaluate("e => e.getAttribute('data-value')",
              world: utility),
          '1');
    });
  });
}
