// Porte de tests/page/elementhandle-wait-for-element-state.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-wait-for-element-state.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;
    Future<void> giveItAChanceToResolve() => rafraf(page(), 5);

    /// Espera [state], confere que ainda nao resolveu, aplica [change] e
    /// espera resolver.
    Future<void> waitsUntil(
        ElementHandle handle, String state, String change) async {
      var done = false;
      final promise =
          handle.waitForElementState(state).then((_) => done = true);
      await giveItAChanceToResolve();
      expect(done, false);
      await handle.evaluate(change);
      await promise;
    }

    test('should wait for visible', () async {
      await page().setContent("<div style='display:none'>content</div>");
      await waitsUntil(
          await $('div'), 'visible', "(div) => div.style.display = 'block'");
    });

    test('should wait for already visible', () async {
      await page().setContent('<div>content</div>');
      await (await $('div')).waitForElementState('visible');
    });

    test('should timeout waiting for visible', () async {
      await page().setContent("<div style='display:none'>content</div>");
      final div = await $('div');
      final error = await errorOf(div.waitForElementState('visible',
          timeout: const Duration(seconds: 1)));
      expect('$error', contains('Timeout 1000ms exceeded'));
    });

    test('should throw waiting for visible when detached', () async {
      await page().setContent("<div style='display:none'>content</div>");
      final div = await $('div');
      final promise = errorOf(div.waitForElementState('visible'));
      await div.evaluate('(div) => div.remove()');
      expect(
          '${await promise}', contains('Element is not attached to the DOM'));
    });

    test('should wait for hidden', () async {
      await page().setContent('<div>content</div>');
      await waitsUntil(
          await $('div'), 'hidden', "(div) => div.style.display = 'none'");
    });

    test('should wait for already hidden', () async {
      await page().setContent('<div></div>');
      await (await $('div')).waitForElementState('hidden');
    });

    test('should wait for hidden when detached', () async {
      await page().setContent('<div>content</div>');
      await waitsUntil(await $('div'), 'hidden', '(div) => div.remove()');
    });

    test('should throw waiting for enabled when detached', () async {
      await page().setContent('<button disabled>Target</button>');
      final button = await $('button');
      final promise = errorOf(button.waitForElementState('enabled'));
      await button.evaluate('(button) => button.remove()');
      expect(
          '${await promise}', contains('Element is not attached to the DOM'));
    });

    test('should wait for aria enabled button', () async {
      await page().setContent(
          '<button aria-disabled=true><span>Target</span></button>');
      await waitsUntil(await $('text=Target'), 'enabled',
          "(span) => span.parentElement.setAttribute('aria-disabled', 'false')");
    });

    test('should wait for button with an aria-disabled parent', () async {
      await page().setContent('<div role="group" aria-disabled=true>'
          '<button><span>Target</span></button></div>');
      await waitsUntil(
          await $('text=Target'),
          'enabled',
          '(span) => span.parentElement.parentElement'
              ".setAttribute('aria-disabled', 'false')");
    });

    test('should wait for stable position', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      final button = await $('button');
      await page().evalOnSelector('button', '''(button) => {
    button.style.transition = 'margin 10000ms linear 0s';
    button.style.marginLeft = '20000px';
  }''');
      await rafraf(page());
      await waitsUntil(
          button, 'stable', "(button) => button.style.transition = ''");
    });

    test('should wait for editable input', () async {
      await page().setContent('<input readonly>');
      await waitsUntil(
          await $('input'), 'editable', '(input) => input.readOnly = false');
    });
  });
}
