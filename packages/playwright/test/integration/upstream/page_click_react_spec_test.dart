// Porte de tests/page/page-click-react.spec.ts.
//
// O react.html e os scripts do React 16 que ele carrega foram copiados de
// tests/assets para packages/playwright/test/assets, sem mudanca. O
// `page.waitForEvent('dialog')` vira o primeiro item de `onDialog`.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-react.spec.ts', (t) {
    test('should timeout when click opens alert', () async {
      final dialogPromise = t.page.onDialog.first;
      await t.page
          .setContent("<div onclick='window.alert(123)'>Click me</div>");
      final error = await errorOf(
          t.page.click('div', timeout: const Duration(milliseconds: 3000)));
      expect('$error', contains('page.click: Timeout 3000ms exceeded.'));
      final dialog = await dialogPromise;
      await dialog.dismiss();
    });

    test('should not retarget when element changes on hover', () async {
      await t.page.goto('${t.server.PREFIX}/react.html');
      await t.page.evaluate('''() => {
        renderComponent(e('div', {}, [e(MyButton, { name: 'button1', renameOnHover: true }), e(MyButton, { name: 'button2' })]));
      }''');
      await t.page.click('text=button1');
      expect(await t.page.evaluate('window.button1'), true);
      expect(await t.page.evaluate('window.button2'), isNull);
    });

    test('should not retarget when element is recycled on hover', () async {
      await t.page.goto('${t.server.PREFIX}/react.html');
      await t.page.evaluate('''() => {
        function shuffle() {
          renderComponent(e('div', {}, [e(MyButton, { name: 'button2' }), e(MyButton, { name: 'button1' })]));
        }
        renderComponent(e('div', {}, [e(MyButton, { name: 'button1', onHover: shuffle }), e(MyButton, { name: 'button2' })]));
      }''');
      await t.page.click('text=button1');
      expect(await t.page.evaluate('window.button1'), isNull);
      expect(await t.page.evaluate('window.button2'), true);
    });
  });
}
