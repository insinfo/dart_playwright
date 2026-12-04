// Porte de tests/page/locator-highlight.spec.ts.
//
// O porte nao tem `Locator.highlight()` (nem o overlay `x-pw-highlight` /
// `x-pw-tooltip` do upstream); o teste fica pulado, com o corpo que seria
// escrito se o metodo existisse e a chamada do upstream num comentario.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `roundBox` de tests/config/utils.ts.
List<int>? _roundBox(BoundingBox? box) => box == null
    ? null
    : [box.x.round(), box.y.round(), box.width.round(), box.height.round()];

void main() {
  pageSpecs('locator-highlight.spec.ts', (t) {
    test('should highlight locator', () async {
      await t.page.setContent("<input type='text' />");
      // Upstream: await page.locator('input').highlight();
      await expectLocator(t.page.locator('x-pw-tooltip'))
          .toHaveText("locator('input')");
      await expectLocator(t.page.locator('x-pw-highlight')).toBeVisible();
      final box1 = _roundBox(await t.page.locator('input').boundingBox());
      final box2 =
          _roundBox(await t.page.locator('x-pw-highlight').boundingBox());
      expect(box1, box2);
    }, skip: 'API: Locator nao tem highlight()');
  });
}
