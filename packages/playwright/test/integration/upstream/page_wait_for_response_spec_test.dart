// Porte de tests/page/page-wait-for-response.spec.ts.
//
// O `page.waitForEvent('response', predicate)` do upstream vira
// `page.waitForResponse(predicate: ...)`: o `waitForEvent` do porte nao
// recebe predicado, e no upstream o `waitForResponse` e o mesmo
// `waitForEvent('response')` com predicado. A conferencia de que a pilha do
// erro aponta para este arquivo (`__filename`) nao tem equivalente em Dart e
// ficou de fora. O `window.builtins` so existe no upstream com o servidor em
// modo de teste (utilityScript.ts, `isUnderTest`); sem relogio instalado ele
// e o proprio `setTimeout` da pagina, que o porte usa.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-wait-for-response.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForResponse(url: '${t.server.PREFIX}/digits/2.png'),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }'''),
      ]);
      final response = results[0] as Response;
      expect(response.url(), '${t.server.PREFIX}/digits/2.png');
    });

    test('should respect timeout', () async {
      final error = await errorOf(page().waitForResponse(
          predicate: (_) => false, timeout: const Duration(milliseconds: 1)));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should respect default timeout', () async {
      page().setDefaultTimeout(const Duration(milliseconds: 1));
      final error =
          await errorOf(page().waitForResponse(predicate: (_) => false));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should log the url', () async {
      final error1 = await errorOf(page().waitForResponse(
          url: 'foo.css', timeout: const Duration(milliseconds: 1000)));
      expect(error1.toString(), contains('waiting for response "foo.css"'));
      final error2 = await errorOf(page().waitForResponse(
          url: RegExp('foo.css', caseSensitive: false),
          timeout: const Duration(milliseconds: 1000)));
      expect(error2.toString(), contains('waiting for response /foo.css/i'));
    });

    test('should work with predicate', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForResponse(
            predicate: (response) =>
                response.url() == '${t.server.PREFIX}/digits/2.png'),
        page().evaluate('''() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }'''),
      ]);
      final response = results[0] as Response;
      expect(response.url(), '${t.server.PREFIX}/digits/2.png');
    });

    test('should work with async predicate', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForResponse(predicate: (response) async {
          final text = await response.text();
          return text.contains('contents of the file');
        }),
        page().waitForResponse(predicate: (response) async {
          final text = await response.text();
          return text.contains('bar');
        }),
        page().evaluate('''() => {
      void fetch('/simple.json').then(r => r.json());
      void fetch('/file-to-upload.txt').then(r => r.text());
    }'''),
      ]);
      final response1 = results[0] as Response;
      final response2 = results[1] as Response;
      expect(response1.url(), '${t.server.PREFIX}/file-to-upload.txt');
      expect(response2.url(), '${t.server.PREFIX}/simple.json');
    });

    test('sync predicate should be only called once', () async {
      await page().goto(t.server.EMPTY_PAGE);
      var counter = 0;
      final results = await Future.wait<Object?>([
        page().waitForResponse(predicate: (response) {
          ++counter;
          return response.url() == '${t.server.PREFIX}/digits/1.png';
        }),
        page().evaluate('''async () => {
      await fetch('/digits/1.png');
      await fetch('/digits/2.png');
      await fetch('/digits/3.png');
    }'''),
      ]);
      final response = results[0] as Response;
      expect(response.url(), '${t.server.PREFIX}/digits/1.png');
      expect(counter, 1);
    });

    test('should work with no timeout', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForResponse(
            url: '${t.server.PREFIX}/digits/2.png', timeout: Duration.zero),
        page().evaluate('''() => setTimeout(() => {
      void fetch('/digits/1.png');
      void fetch('/digits/2.png');
      void fetch('/digits/3.png');
    }, 50)'''),
      ]);
      final response = results[0] as Response;
      expect(response.url(), '${t.server.PREFIX}/digits/2.png');
    });
  });
}
