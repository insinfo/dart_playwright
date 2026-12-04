// Porte de tests/page/page-navigation.spec.ts.
//
// As rotas do upstream respondem com `res.end(html)` sem content-type, e o
// navegador fareja HTML; o HttpResponse do Dart manda `text/plain` por
// padrao, entao aqui as rotas dizem `text/html`. Os
// `expect(page).toHaveURL/toHaveTitle` viram `expectPoll`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-navigation.spec.ts', (t) {
    Page page() => t.page;

    void htmlRoute(String path, String body) {
      t.server.setRoute(path, (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write(body);
        await res.close();
      });
    }

    test('should work with _blank target', () async {
      htmlRoute('/empty.html',
          '<a href="${t.server.EMPTY_PAGE}" target="_blank">Click me</a>');
      await page().goto(t.server.EMPTY_PAGE);
      await page().click('"Click me"');
    });

    test('should work with cross-process _blank target', () async {
      htmlRoute('/empty.html',
          '<a href="${t.server.CROSS_PROCESS_PREFIX}/empty.html" target="_blank">Click me</a>');
      await page().goto(t.server.EMPTY_PAGE);
      await page().click('"Click me"');
    });

    test('should work with _blank target in form', () async {
      // https://github.com/microsoft/playwright/issues/18392
      htmlRoute('/done.html?', 'Done');
      htmlRoute('/done.html', 'Done');
      await page().goto(t.server.EMPTY_PAGE);

      await page().setContent('''<form target="_blank" action="done.html" >
    <input type="submit" value="Click me">
  </form>''');
      await Future.wait<Object?>([
        page().waitForEvent<Page>('popup'),
        page().click('"Click me"'),
      ]);

      await page()
          .setContent('''<form target="_blank" action="done.html" method="post">
    <input type="submit" value="Click me">
  </form>''');
      await Future.wait<Object?>([
        page().onPopup.first,
        page().click('"Click me"'),
      ]);
    });

    test(
        'should not throw TargetClosedException on cross-origin redirect after click',
        () async {
      htmlRoute('/target.html', '<title>final page</title>');
      t.server.setRedirect(
          '/redirect', '${t.server.CROSS_PROCESS_PREFIX}/target.html');
      await page().goto('${t.server.PREFIX}/empty.html');
      await page().setContent('''
    <form action="${t.server.PREFIX}/redirect" method="POST">
      <button type="submit">Submit</button>
    </form>
  ''');
      await Future.wait<Object?>([
        page().waitForNavigation(),
        // triggers POST -> 302 -> cross-origin
        page().click('button'),
      ]);
      await expectPoll(() async => page().url(),
          '${t.server.CROSS_PROCESS_PREFIX}/target.html');
      await expectPoll(() => page().title(), 'final page');
    });
  });
}
