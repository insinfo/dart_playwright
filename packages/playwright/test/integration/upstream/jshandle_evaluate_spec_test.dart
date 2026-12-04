// Porte de tests/page/jshandle-evaluate.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('jshandle-evaluate.spec.ts', (t) {
    Page page() => t.page;

    test('should work with function @smoke', () async {
      final windowHandle = await page().evaluateHandle('''() => {
        window['foo'] = [1, 2];
        return window;
      }''');
      expect(await windowHandle.evaluate("w => w['foo']"), [1, 2]);
    });

    test('should work with expression', () async {
      final windowHandle = await page().evaluateHandle('''() => {
        window['foo'] = [1, 2];
        return window;
      }''');
      expect(await windowHandle.evaluate('window.foo'), [1, 2]);
    });
  });
}
