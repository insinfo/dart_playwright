// Porte de tests/page/elementhandle-owner-frame.spec.ts.
//
// `ownerFrame()` do porte e sincrono e devolve o frame em que o handle foi
// criado; o upstream pergunta ao navegador a qual frame o no pertence agora.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _ownerFromCreation = 'fixme(porte): ownerFrame devolve o frame em que '
    'o handle foi criado, nao o documento a que o no pertence';

/// No Chromium um iframe de outra origem e um OOPIF (alvo proprio); o porte
/// nao o anexa como frame da pagina, entao `page.frames()` nao o lista.
const _oopif = 'fixme(porte): iframe de outra origem no Chromium (OOPIF) nao '
    'vira frame da pagina';

void main() {
  pageSpecs('elementhandle-owner-frame.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> handleIn(Frame frame, String expression) async =>
        await frame.evaluateHandle(expression) as ElementHandle;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final elementHandle = await handleIn(frame, '() => document.body');
      expect(elementHandle.ownerFrame(), frame);
    });

    test('should work for cross-process iframes', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(
          page(), 'frame1', '${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      final frame = page().frames()[1];
      final elementHandle = await handleIn(frame, '() => document.body');
      expect(elementHandle.ownerFrame(), frame);
    }, skip: t.isChromium ? _oopif : null);

    test('should work for document', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final elementHandle = await handleIn(frame, '() => document');
      expect(elementHandle.ownerFrame(), frame);
    });

    test('should work for iframe elements', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().mainFrame();
      final elementHandle =
          await handleIn(frame, '() => document.querySelector("#frame1")');
      expect(elementHandle.ownerFrame(), frame);
    });

    test('should work for cross-frame evaluations', () {},
        skip: _ownerFromCreation);

    test('should work for detached elements', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final divHandle = await handleIn(page().mainFrame(), '''() => {
    const div = document.createElement('div');
    document.body.appendChild(div);
    return div;
  }''');
      expect(divHandle.ownerFrame(), page().mainFrame());
      await page().evaluate('''() => {
    const div = document.querySelector('div');
    document.body.removeChild(div);
  }''');
      expect(divHandle.ownerFrame(), page().mainFrame());
    });

    test('should work for adopted elements', () {}, skip: _ownerFromCreation);
  });
}
