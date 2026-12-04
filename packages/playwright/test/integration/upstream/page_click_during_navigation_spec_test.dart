// Porte de tests/page/page-click-during-navigation.spec.ts.
//
// O upstream navega no `__testHookAfterStable`, depois de o elemento ficar
// estavel e antes do clique. O porte so tem o `beforeStable` (entre achar o
// elemento e checar se ele esta pronto), que e o gancho mais proximo: a
// navegacao acontece com o elemento ja resolvido, e o clique tem de tentar
// de novo no documento novo em vez de falhar com erro interno.
import 'package:playwright/playwright.dart';
import 'package:playwright/src/action_test_hooks.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-during-navigation.spec.ts', (t) {
    Page page() => t.page;

    test('should not fail with internal error upon navigation', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      var triggered = false;
      Future<void> testHook() async {
        if (triggered) return;
        triggered = true;
        await page().goto('${t.server.PREFIX}/input/button.html');
      }

      await runWithActionTestHooks(ActionTestHooks(beforeStable: testHook),
          () => page().click('button'));
    });
  });
}
