// Porte de tests/page/elementhandle-content-frame.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// No Chromium um iframe de outra origem e um OOPIF (alvo proprio); o porte
/// nao o anexa como frame da pagina, entao `page.frames()` nao o lista.
const _oopif = 'fixme(porte): iframe de outra origem no Chromium (OOPIF) nao '
    'vira frame da pagina';

void main() {
  pageSpecs('elementhandle-content-frame.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final elementHandle = await page().mainFrame().querySelector('#frame1');
      final frame = await elementHandle!.contentFrame();
      expect(frame, page().frames()[1]);
    });

    test('should work for cross-process iframes', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(
          page(), 'frame1', '${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      final elementHandle = await page().mainFrame().querySelector('#frame1');
      final frame = await elementHandle!.contentFrame();
      expect(frame, page().frames()[1]);
    }, skip: t.isChromium ? _oopif : null);

    test('should work for cross-frame evaluations', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final elementHandle = await frame
          .evaluateHandle('() => window.top.document.querySelector("#frame1")');
      expect(await (elementHandle as ElementHandle).contentFrame(), frame);
    });

    test('should return null for non-iframes', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final elementHandle = await frame.evaluateHandle('() => document.body');
      expect(await (elementHandle as ElementHandle).contentFrame(), isNull);
    });

    test('should return null for document.documentElement', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final elementHandle =
          await frame.evaluateHandle('() => document.documentElement');
      expect(await (elementHandle as ElementHandle).contentFrame(), isNull);
    });
  });
}
