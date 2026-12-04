// Porte de tests/page/page-click-timeout-3.spec.ts.
//
// O `__testHookBeforeHitTarget` do upstream (roda antes do teste de hit
// target, a cada tentativa) nao existe em `ActionTestHooks`; o teste que o
// usa fica pulado com o corpo que seria escrito se o gancho existisse.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-timeout-3.spec.ts', (t) {
    test('should fail when element jumps during hit testing', () async {
      await t.page.setContent('<button>Click me</button>');
      var clicked = false;
      final handle = (await t.page.querySelector('button'))!;
      // Upstream: __testHookBeforeHitTarget empurra o botao 100px a cada
      // tentativa.
      // ignore: unused_element
      Future<void> testHookBeforeHitTarget() => t.page.evaluate('''() => {
        const margin = parseInt(document.querySelector('button').style.marginLeft || '0', 10) + 100;
        document.querySelector('button').style.marginLeft = margin + 'px';
      }''');
      final error = await errorOf(handle
          .click(timeout: const Duration(seconds: 5))
          .then((_) => clicked = true));
      expect(clicked, false);
      expect(await t.page.evaluate('window.clicked'), isNull);
      expect(
          '$error', contains('elementHandle.click: Timeout 5000ms exceeded.'));
      expect('$error', contains('<body>…</body> intercepts pointer events'));
      expect('$error', contains('retrying click action'));
    }, skip: 'API: ActionTestHooks nao tem __testHookBeforeHitTarget');

    test('should timeout waiting for hit target', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      final button = (await t.page.querySelector('button'))!;
      await t.page.evaluate('''() => {
        document.body.style.position = 'relative';
        const blocker = document.createElement('div');
        blocker.id = 'blocker';
        blocker.style.position = 'absolute';
        blocker.style.width = '400px';
        blocker.style.height = '20px';
        blocker.style.left = '0';
        blocker.style.top = '0';
        document.body.appendChild(blocker);
      }''');
      final error =
          await errorOf(button.click(timeout: const Duration(seconds: 5)));
      expect(
          '$error', contains('elementHandle.click: Timeout 5000ms exceeded.'));
      expect('$error',
          contains('<div id="blocker"></div> intercepts pointer events'));
      expect('$error', contains('retrying click action'));
      expect('$error', contains('waiting 500ms'));
    });

    test('should still click when force but hit target is obscured', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      final button = (await t.page.querySelector('button'))!;
      await t.page.evaluate('''() => {
        document.body.style.position = 'relative';
        const blocker = document.createElement('div');
        blocker.id = 'blocker';
        blocker.style.position = 'absolute';
        blocker.style.width = '400px';
        blocker.style.height = '200px';
        blocker.style.left = '0';
        blocker.style.top = '0';
        document.body.appendChild(blocker);
      }''');
      await button.click(force: true);
    });

    test('should report wrong hit target subtree', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      final button = (await t.page.querySelector('button'))!;
      await t.page.evaluate('''() => {
        document.body.style.position = 'relative';

        const blocker = document.createElement('div');
        blocker.id = 'blocker';
        blocker.style.position = 'absolute';
        blocker.style.width = '400px';
        blocker.style.height = '20px';
        blocker.style.left = '0';
        blocker.style.top = '0';
        document.body.appendChild(blocker);

        const inner = document.createElement('div');
        inner.id = 'inner';
        inner.style.position = 'absolute';
        inner.style.left = '0';
        inner.style.top = '0';
        inner.style.right = '0';
        inner.style.bottom = '0';
        blocker.appendChild(inner);
      }''');
      final error =
          await errorOf(button.click(timeout: const Duration(seconds: 5)));
      expect(
          '$error', contains('elementHandle.click: Timeout 5000ms exceeded.'));
      expect(
          '$error',
          contains('<div id="inner"></div> from <div id="blocker">…</div> '
              'subtree intercepts pointer events'));
      expect('$error', contains('retrying click action'));
    });
  });
}
