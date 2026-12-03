// Porte de tests/page/page-set-content.spec.ts.
import 'dart:async';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _expectedOutput =
    '<html><head></head><body><div>hello</div></body></html>';

void main() {
  pageSpecs('page-set-content.spec.ts', (t) {
    Page page() => t.page;
    Future<dynamic> divText() =>
        page().mainFrame().evalOnSelector('div', '(div) => div.textContent');

    /// Uma rota que nunca responde, como `server.setRoute(path, () => {})`.
    void stall(String path, [Completer<HttpResponse>? captured]) {
      t.server.setRoute(path, (req, res) {
        captured?.complete(res);
        return Completer<void>().future;
      });
    }

    test('should work @smoke', () async {
      await page().setContent('<div>hello</div>');
      expect(await page().content(), _expectedOutput);
    });

    test('should work with domcontentloaded', () async {
      await page().setContent('<div>hello</div>',
          waitUntil: WaitUntilState.domcontentloaded);
      expect(await page().content(), _expectedOutput);
    });

    test('should work with commit', () async {
      await page()
          .setContent('<div>hello</div>', waitUntil: WaitUntilState.commit);
      expect(await page().content(), _expectedOutput);
    });

    test('should work with doctype', () async {
      const doctype = '<!DOCTYPE html>';
      await page().setContent('$doctype<div>hello</div>');
      expect(await page().content(), '$doctype$_expectedOutput');
    });

    test('should work with HTML 4 doctype', () async {
      const doctype = '<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" '
          '"http://www.w3.org/TR/html4/strict.dtd">';
      await page().setContent('$doctype<div>hello</div>');
      expect(await page().content(), '$doctype$_expectedOutput');
    });

    test('should respect timeout', () async {
      const imgPath = '/img.png';
      stall(imgPath);
      final error = await errorOf(page().setContent(
          '<img src="${t.server.PREFIX}$imgPath"></img>',
          timeout: const Duration(milliseconds: 1)));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should respect default navigation timeout', () async {
      page().setDefaultNavigationTimeout(const Duration(milliseconds: 1));
      const imgPath = '/img.png';
      stall(imgPath);
      final error = await errorOf(
          page().setContent('<img src="${t.server.PREFIX}$imgPath"></img>'));
      expect('$error', contains('Timeout 1ms exceeded'));
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should await resources to load', () async {
      const imgPath = '/img.png';
      final imgResponse = Completer<HttpResponse>();
      stall(imgPath, imgResponse);
      var loaded = false;
      final contentPromise = page()
          .setContent('<img src="${t.server.PREFIX}$imgPath"></img>')
          .then((_) => loaded = true);
      await t.server.waitForRequest(imgPath);
      expect(loaded, false);
      await (await imgResponse.future).close();
      await contentPromise;
    });

    test('should work fast enough', () async {
      for (var i = 0; i < 20; ++i) {
        await page().setContent('<div>yo</div>');
      }
    });

    test('should work with tricky content', () async {
      await page().setContent('<div>hello world</div>\x7F');
      expect(await divText(), 'hello world');
    });

    test('should work with accents', () async {
      await page().setContent('<div>aberración</div>');
      expect(await divText(), 'aberración');
    });

    test('should work with emojis', () async {
      await page().setContent('<div>🐥</div>');
      expect(await divText(), '🐥');
    });

    test('should work with newline', () async {
      await page().setContent('<div>\n</div>');
      expect(await divText(), '\n');
    });

    test('content() should throw nice error during navigation', () async {
      for (var timeout = 0; timeout < 200; timeout += 20) {
        await page().setContent('<div>hello</div>');
        final promise = page().goto(t.server.EMPTY_PAGE);
        await page().waitForTimeout(Duration(milliseconds: timeout));
        final results = await Future.wait<Object?>([
          page().content().then<Object?>((c) => c, onError: (Object e) => e),
          promise,
        ]);
        final contentOrError = results[0];
        const emptyOutput = '<html><head></head><body></body></html>';
        if (contentOrError != _expectedOutput &&
            contentOrError != emptyOutput) {
          expect(
              '$contentOrError',
              contains('Unable to retrieve content because the page is '
                  'navigating and changing the content.'));
        }
      }
    });

    test('should return empty content there is no iframe src', () async {
      await page()
          .setContent('<iframe src="javascript:console.log(1)"></iframe>');
      expect(page().frames().length, 2);
      expect(await page().frames()[1].content(),
          '<html><head></head><body></body></html>');
    }, skip: t.isWebKit ? 'fixme: there is no utility context' : null);

    // O upstream mexe no mundo utilitario, onde o setContent dele roda; o
    // do porte roda no mundo principal, entao e nele que o teste mexe.
    test('should handle timeout properly', () async {
      await page().evaluate('''() => {
        window['saved'] = console.debug.bind(console);
        console.debug = () => {};
      }''');
      final error = await errorOf(page().setContent('<div>hello</div>',
          timeout: const Duration(milliseconds: 1000)));
      expect('$error', contains('Timeout 1000ms exceeded'));

      // Should recover after timeout.
      await page().evaluate("() => { console.debug = window['saved']; }");
      await page().setContent('<div>world</div>');
      expect(await page().locator('div').textContent(), 'world');
    },
        skip: t.isFirefox
            ? 'upstream skip: tampering with console.debug in utility world '
                'does not work'
            : null);

    test('should handle timeout properly 2', () async {
      await page().evaluate('''() => {
        document.close = () => {
          while (true) {}
        };
      }''');
      final error = await errorOf(page().setContent('<div>hello</div>',
          timeout: const Duration(milliseconds: 1000)));
      expect('$error', contains('Timeout 1000ms exceeded'));
    });
  });
}
