// Porte de tests/page/page-evaluate-no-stall.spec.ts.
//
// Os tres testes chamam `toImpl(frame).nonStallingRawEvaluateInExistingMainContext`,
// um metodo interno do frame do servidor que o porte nao tem (nem no
// `CoreFrame`). Ficam pulados; o corpo mantem o que a API publica alcanca e
// deixa a chamada interna em comentario.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noNonStalling = 'API: sem nonStallingRawEvaluateInExistingMainContext '
    '(toImpl(frame)) no porte';

void main() {
  pageSpecs('page-evaluate-no-stall.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      // toImpl(page.mainFrame())
      //     .nonStallingRawEvaluateInExistingMainContext('2+2') -> 4
    }, skip: _noNonStalling);

    test('should throw while pending navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => document.body.textContent = 'HELLO WORLD'");
      await page().route('**/empty.html', (route) async {
        // error = toImpl(page.mainFrame())
        //     .nonStallingRawEvaluateInExistingMainContext('2+2')
        // -> 'Frame is currently attempting a navigation'
        await route.abort();
      });
      await page().goto(t.server.EMPTY_PAGE).catchError((Object _) => null);
    }, skip: _noNonStalling);

    test('should throw when no main execution context', () async {
      // page.on('frameattached', frame => toImpl(frame)
      //     .nonStallingRawEvaluateInExistingMainContext('2+2'));
      // -> 4 ou um de 'Frame does not yet have a main execution context',
      //    'Frame is currently attempting a navigation',
      //    'Navigation interrupted the evaluation'.
      await page().setContent('<iframe></iframe>');
    }, skip: _noNonStalling);
  });
}
