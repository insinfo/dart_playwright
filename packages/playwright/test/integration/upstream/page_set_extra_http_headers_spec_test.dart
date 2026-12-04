// Porte de tests/page/page-set-extra-http-headers.spec.ts.
//
// `setExtraHTTPHeaders` recebe `Map<String, String>`: o tipo ja recusa
// valores que nao sao string em tempo de compilacao, entao o teste de erro
// para valores nao-string fica com `skip`. O `it.fail` do teste do referer
// (Chromium < 154) e conferido em tempo de execucao, pela versao do
// navegador.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-set-extra-http-headers.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      await page().setExtraHTTPHeaders({
        'foo': 'bar',
      });
      final results = await Future.wait<Object?>([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.headers.value('foo'), 'bar');
      expect(request.headers.value('baz'), null);
    });

    test('should work with redirects', () async {
      t.server.setRedirect('/foo.html', '/empty.html');
      await page().setExtraHTTPHeaders({'foo': 'bar'});
      final results = await Future.wait<Object?>([
        t.server.waitForRequest('/empty.html'),
        page().goto('${t.server.PREFIX}/foo.html'),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.headers.value('foo'), 'bar');
    });

    test('should work with extra headers from browser context', () async {
      await page().context().setExtraHTTPHeaders({
        'foo': 'bar',
      });
      final results = await Future.wait<Object?>([
        t.server.waitForRequest('/empty.html'),
        page().goto(t.server.EMPTY_PAGE),
      ]);
      final request = results[0] as SpecRequest;
      expect(request.headers.value('foo'), 'bar');
    });

    test('should throw for non-string header values', () async {
      // O upstream passa `{ 'foo': 1 }` e `{ 'foo': true }` e espera
      // 'Expected value of header "foo" to be String, but "number" is found.'
      // (e "boolean"). Em Dart isso nao compila: Map<String, String>.
    },
        skip: 'o tipo Map<String, String> ja impede valores nao-string '
            'em tempo de compilacao');

    test('should not duplicate referer header', () async {
      if (t.isChromium) {
        final major = int.parse(RegExp(r'(\d+)\.')
            .firstMatch(await t.browser.version())!
            .group(1)!);
        if (major < 154) {
          markTestSkipped(
              'it.fail no upstream (chromium < 154): Request has referer and Referer');
          return;
        }
      }
      await page().setExtraHTTPHeaders({'referer': t.server.EMPTY_PAGE});
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.ok(), true);
      expect(response.request().headers()['referer'], t.server.EMPTY_PAGE);
    });
  });
}
