// Porte de tests/page/page-wait-for-request.spec.ts.
//
// O `page.waitForEvent('request', predicate)` do upstream vira
// `page.waitForRequest(predicate: ...)`: o `waitForEvent` do porte nao
// recebe predicado, e no upstream o `waitForRequest` e o mesmo
// `waitForEvent('request')` com predicado. A conferencia de que a pilha do
// erro aponta para este arquivo (`__filename`) nao tem equivalente em Dart e
// ficou de fora. O `window.builtins` so existe no upstream com o servidor em
// modo de teste (utilityScript.ts, `isUnderTest`); sem relogio instalado ele
// e o proprio `setTimeout` da pagina, que o porte usa. O RegExp "de outro
// contexto" (`vm.createContext`) nao tem equivalente em Dart: o teste usa um
// RegExp comum.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-wait-for-request.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '${t.server.PREFIX}/digits/2.png'),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }'''),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/digits/2.png');
    });

    test('should work with predicate', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(
            predicate: (request) =>
                request.url() == '${t.server.PREFIX}/digits/2.png'),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }'''),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/digits/2.png');
    });

    test('should respect timeout', () async {
      final error = await errorOf(page().waitForRequest(
          predicate: (_) => false, timeout: const Duration(milliseconds: 1)));
      expect(error, isA<PlaywrightTimeoutException>());
      expect(error.toString(),
          contains('Timeout 1ms exceeded while waiting for event "request"'));
    });

    test('should respect default timeout', () async {
      page().setDefaultTimeout(const Duration(milliseconds: 1));
      final error =
          await errorOf(page().waitForRequest(predicate: (_) => false));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should log the url', () async {
      final error = await errorOf(page().waitForRequest(
          url:
              'long-long-long-long-long-long-long-long-long-long-long-long-long-long.css',
          timeout: const Duration(milliseconds: 1000)));
      expect(
          error.toString(),
          contains(
              'waiting for request "long-long-long-long-long-long-long-long-long-long…"'));
    });

    test('should work with no timeout', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(
            url: '${t.server.PREFIX}/digits/2.png', timeout: Duration.zero),
        page().evaluate('''() => setTimeout(() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }, 50)'''),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/digits/2.png');
    });

    test('should work with url match', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: RegExp(r'digits\/\d\.png')),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
    }'''),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/digits/1.png');
    });

    test(
        'should work with url match regular expression from a different context',
        () async {
      // Sem `vm.createContext` em Dart: um RegExp comum com o mesmo padrao.
      final regexp = RegExp(r'digits\/\d\.png');

      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: regexp),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
    }'''),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/digits/1.png');
    });
  });
}
