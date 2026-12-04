// Porte de tests/page/jshandle-as-element.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('jshandle-as-element.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      final aHandle = await page().evaluateHandle('() => document.body');
      final element = aHandle.asElement();
      expect(element, isNotNull);
    });

    test('should return null for non-elements', () async {
      final aHandle = await page().evaluateHandle('() => 2');
      final element = aHandle.asElement();
      expect(element, isNull);
    });

    test('should return ElementHandle for TextNodes', () async {
      await page().setContent('<div>ee!</div>');
      final aHandle = await page()
          .evaluateHandle("() => document.querySelector('div').firstChild");
      final element = aHandle.asElement();
      expect(element, isNotNull);
      expect(
          await page()
              .evaluate('e => e.nodeType === Node.TEXT_NODE', arg: element),
          isTrue);
    });

    test('should work with nullified Node', () async {
      await page().setContent('<section>test</section>');
      await page().evaluate('delete Node');
      final handle = await page()
          .evaluateHandle("() => document.querySelector('section')");
      final element = handle.asElement();
      expect(element, isNotNull);
    });
  });
}
