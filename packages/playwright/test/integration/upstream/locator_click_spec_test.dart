// Ported from upstream tests/page/locator-click.spec.ts.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-click.spec.ts', (t) {
    test('should work @smoke', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/button.html');
      final button = page.locator('button');
      await button.click();
      expect(await page.evaluate("() => window['result']"), 'Clicked');
    });

    test('should work with Node removed', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/button.html');
      await page.evaluate("() => delete window['Node']");
      final button = page.locator('button');
      await button.click();
      expect(await page.evaluate("() => window['result']"), 'Clicked');
    });

    test('should double click the button', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/button.html');
      await page.evaluate('''() => {
    window['double'] = false;
    const button = document.querySelector('button');
    button.addEventListener('dblclick', event => {
      window['double'] = true;
    });
  }''');
      final button = page.locator('button');
      await button.dblclick();
      expect(await page.evaluate('double'), true);
      expect(await page.evaluate('result'), 'Clicked');
    });

    test('should click if the target element is removed in pointerup event',
        () async {
      final page = t.page;
      await page.setContent('<button id=clickme>Clickable</button>');
      await t.evalOnSelector('#clickme',
          "element => element.addEventListener('pointerup', () => element.remove(), false)");
      await page.locator('#clickme').click();
    });

    test('should click if the target element is removed in pointerdown event',
        () async {
      final page = t.page;
      await page.setContent('<button id=clickme>Clickable</button>');
      await t.evalOnSelector('#clickme',
          "element => element.addEventListener('pointerdown', () => element.remove(), false)");
      await page.locator('#clickme').click();
    });
  });
}
