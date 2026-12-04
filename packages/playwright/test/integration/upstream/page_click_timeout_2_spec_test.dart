// Porte de tests/page/page-click-timeout-2.spec.ts.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-timeout-2.spec.ts', (t) {
    test('should timeout waiting for display:none to be gone', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      await t.page.evalOnSelector('button', "b => b.style.display = 'none'");
      final error = await errorOf(
          t.page.click('button', timeout: const Duration(seconds: 5)));
      expect('$error', contains('page.click: Timeout 5000ms exceeded.'));
      expect('$error',
          contains('waiting for element to be visible, enabled and stable'));
      expect('$error', contains('element is not visible'));
      expect('$error', contains('retrying click action'));
    });

    test('should timeout waiting for visibility:hidden to be gone', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      await t.page
          .evalOnSelector('button', "b => b.style.visibility = 'hidden'");
      final error = await errorOf(
          t.page.click('button', timeout: const Duration(seconds: 5)));
      expect('$error', contains('page.click: Timeout 5000ms exceeded.'));
      expect('$error',
          contains('waiting for element to be visible, enabled and stable'));
      expect('$error', contains('element is not visible'));
      expect('$error', contains('retrying click action'));
    });
  });
}
