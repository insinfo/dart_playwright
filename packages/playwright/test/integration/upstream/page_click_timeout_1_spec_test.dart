// Porte de tests/page/page-click-timeout-1.spec.ts.
//
// O `__testHookBeforePointerAction` do upstream (espera entre o hit target e
// a acao do ponteiro) nao existe em `ActionTestHooks`; o teste que o usa fica
// pulado com o corpo que seria escrito se o gancho existisse.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-timeout-1.spec.ts', (t) {
    test('should avoid side effects after timeout', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      // Upstream: click('button', { timeout: 2000,
      //   __testHookBeforePointerAction: () => sleep(2500) }).
      final error = await errorOf(
          t.page.click('button', timeout: const Duration(milliseconds: 2000)));
      // Give it some time to click after the test hook is done waiting.
      await t.page.waitForTimeout(const Duration(milliseconds: 5000));
      expect(await t.page.evaluate('result'), 'Was not clicked');
      expect('$error', contains('page.click: Timeout 2000ms exceeded.'));
    }, skip: 'API: ActionTestHooks nao tem __testHookBeforePointerAction');

    test('should timeout waiting for button to be enabled', () async {
      await t.page.setContent(
          '<button onclick="javascript:window.__CLICKED=true;" disabled><span>Click target</span></button>');
      final error = await errorOf(t.page
          .click('text=Click target', timeout: const Duration(seconds: 3)));
      expect(await t.page.evaluate('window.__CLICKED'), isNull);
      expect('$error', contains('page.click: Timeout 3000ms exceeded.'));
      expect('$error', contains('element is not enabled'));
      expect('$error', contains('retrying click action'));
    });
  });
}
