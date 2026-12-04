// Porte de tests/page/page-event-popup.spec.ts.
//
// `page.waitForEvent('popup')` vira `waitForEvent<Page>('popup')` e o
// `page.$eval` e o `evalOnSelector`. O argumento `null` de `window.open` vai
// escrito no codigo.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-event-popup.spec.ts', (t) {
    Page page() => t.page;

    /// O `Promise.all([page.waitForEvent('popup'), action])` do upstream.
    Future<Page> popupOf(Future<Object?> Function() action) async {
      final results = await Future.wait<Object?>([
        page().waitForEvent<Page>('popup'),
        action(),
      ]);
      return results[0] as Page;
    }

    test('should work @smoke', () async {
      final popup = await popupOf(() => page()
          .evaluate("() => window['__popup'] = window.open('about:blank')"));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), true);
    });

    test('should work with window features', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final popup = await popupOf(() => page().evaluate(
          "() => window['__popup'] = window.open(window.location.href, 'Title', "
          "'toolbar=no,location=no,directories=no,status=no,menubar=no,"
          "scrollbars=yes,resizable=yes,width=780,height=200,top=0,left=0')"));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), true);
    });

    test('should emit for immediately closed popups', () async {
      final popup = await popupOf(() => page().evaluate('''() => {
      const win = window.open('about:blank');
      win.close();
    }'''));
      expect(popup, isNotNull);
    });

    test('should emit for immediately closed popups 2', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final popup = await popupOf(() => page().evaluate('''() => {
      const win = window.open(window.location.href);
      win.close();
    }'''));
      expect(popup, isNotNull);
    });

    test('should be able to capture alert', () async {
      final evaluatePromise = page().evaluate('''() => {
    const win = window.open('');
    win.alert('hello');
  }''');
      final results = await Future.wait<Object?>([
        page().waitForEvent<Page>('popup'),
        page().context().waitForEvent<Dialog>('dialog'),
      ]);
      final popup = results[0] as Page;
      final dialog = results[1] as Dialog;
      expect(dialog.message, 'hello');
      expect(dialog.page(), same(popup));
      await dialog.dismiss();
      await evaluatePromise;
    });

    test('should work with empty url', () async {
      final popup = await popupOf(
          () => page().evaluate("() => window['__popup'] = window.open('')"));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), true);
    });

    test('should work with noopener and no url', () async {
      final popup = await popupOf(() => page().evaluate(
          "() => window['__popup'] = window.open(undefined, null, 'noopener')"));
      // Chromium reports `about:blank#blocked` here.
      expect(popup.url().split('#')[0], 'about:blank');
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), false);
    });

    test('should work with noopener and about:blank', () async {
      final popup = await popupOf(() => page().evaluate(
          "() => window['__popup'] = window.open('about:blank', null, 'noopener')"));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), false);
    });

    test('should work with noopener and url', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final popup = await popupOf(() => page().evaluate(
          "url => window['__popup'] = window.open(url, null, 'noopener')",
          arg: t.server.EMPTY_PAGE));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), false);
    });

    test('should work with clicking target=_blank', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(
          '<a target=_blank rel="opener" href="/one-style.html">yo</a>');
      final popup = await popupOf(() => page().click('a'));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), true);
      expect(popup.mainFrame().page(), same(popup));
    });

    test('should work with fake-clicking target=_blank and rel=noopener',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(
          '<a target=_blank rel=noopener href="/one-style.html">yo</a>');
      final popup =
          await popupOf(() => page().evalOnSelector('a', 'a => a.click()'));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), false);
    });

    test('should work with clicking target=_blank and rel=noopener', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent(
          '<a target=_blank rel=noopener href="/one-style.html">yo</a>');
      final popup = await popupOf(() => page().click('a'));
      expect(await page().evaluate('() => !!window.opener'), false);
      expect(await popup.evaluate('() => !!window.opener'), false);
    });

    test('should report popup opened from iframes', () async {
      await page().goto('${t.server.PREFIX}/frames/two-frames.html');
      final frame = page().frames()[1];
      final popup =
          await popupOf(() => frame.evaluate("() => window.open('')"));
      expect(popup, isNotNull);
    });
  });
}
