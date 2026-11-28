// Ported from upstream tests/page/locator-is-visible.spec.ts.
//
// `page.isVisible(selector)` is a `page.mainFrame()` delegate upstream; the
// port has it on [Frame], so the tests call it there.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-is-visible.spec.ts', (t) {
    test('isVisible and isHidden should work', () async {
      final page = t.page;
      final frame = page.mainFrame();
      await page.setContent('<div>Hi</div><span></span>');

      final div = page.locator('div');
      expect(await div.isVisible(), true);
      expect(await div.isHidden(), false);
      expect(await frame.isVisible('div'), true);
      expect(await frame.isHidden('div'), false);

      final span = page.locator('span');
      expect(await span.isVisible(), false);
      expect(await span.isHidden(), true);
      expect(await frame.isVisible('span'), false);
      expect(await frame.isHidden('span'), true);

      expect(await frame.isVisible('no-such-element'), false);
      expect(await frame.isHidden('no-such-element'), true);
    });

    test('isVisible should be true for opacity:0', () async {
      await t.page.setContent('<div style="opacity:0">Hi</div>');
      await expectLocator(t.page.locator('div')).toBeVisible();
    });

    test('isVisible should be true for element outside view', () async {
      await t.page.setContent(
          '<div style="position: absolute; left: -1000px">Hi</div>');
      await expectLocator(t.page.locator('div')).toBeVisible();
    });

    test('isVisible and isHidden should work with details', () async {
      await t.page.setContent('''<details>
    <summary>click to open</summary>
      <ul>
        <li>hidden item 1</li>
        <li>hidden item 2</li>
        <li>hidden item 3</li>
      </ul
  </details>''');
      await expectLocator(t.page.locator('ul')).toBeHidden();
    });

    for (final (title, html, owner) in [
      (
        'isVisible inside a button',
        '<button><span></span>a button</button>',
        'button'
      ),
      (
        'isVisible inside a role=button',
        '<div role=button><span></span>a button</div>',
        '[role=button]'
      ),
    ]) {
      test(title, () async {
        final page = t.page;
        await page.setContent(html);
        final span = page.locator('span');
        expect(await span.isVisible(), false);
        expect(await span.isHidden(), true);
        expect(await page.mainFrame().isVisible('span'), false);
        expect(await page.mainFrame().isHidden('span'), true);
        await expectLocator(span).not.toBeVisible();
        await expectLocator(span).toBeHidden();
        await span.waitFor(state: WaitForSelectorState.hidden);
        await page.locator(owner).waitFor(state: WaitForSelectorState.visible);
      });
    }

    test('isVisible during navigation should not throw', () async {
      final page = t.page;
      for (var i = 0; i < 20; i++) {
        try {
          await page.setContent('''
      <script>
        setTimeout(() => {
          window.location.href = "${t.server.EMPTY_PAGE}";
        }, Math.random(50));
      </script>
    ''');
        } catch (_) {
          // Avoid page.setContent throwing because of scheduled navigation.
        }
        expect(await page.locator('div').isVisible(), false);
      }
    });

    test('isVisible with invalid selector should throw', () async {
      final error =
          await catchError(() => t.page.locator('hey=what').isVisible());
      expect(messageOf(error),
          contains('Unknown engine "hey" while parsing selector hey=what'));
    });
  });
}
