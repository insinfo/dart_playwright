// Porte de tests/page/page-event-pageerror.spec.ts.
//
// `page.waitForEvent('pageerror')` vira `waitForEvent<PageError>`; o
// `window.builtins.setTimeout` e o `setTimeout` da pagina: o porte nao
// instala `builtins`. O Firefox do porte e o Juggler (sem BiDi).
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-event-pageerror.spec.ts', (t) {
    Page page() => t.page;

    /// O `Promise.all([page.waitForEvent('pageerror'), action])` do upstream.
    Future<PageError> pageErrorOf(Future<Object?> Function() action) async {
      final results = await Future.wait<Object?>([
        page().waitForEvent<PageError>('pageerror'),
        action(),
      ]);
      return results[0] as PageError;
    }

    test('should fire', () async {
      final url = '${t.server.PREFIX}/error.html';
      final error = await pageErrorOf(() => page().goto(url));
      expect(error.name, 'Error');
      expect(error.message, 'Fancy error!');
      if (t.isChromium) {
        expect(error.stack, '''Error: Fancy error!
    at c (myscript.js:14:11)
    at b (myscript.js:10:5)
    at a (myscript.js:6:5)
    at myscript.js:3:1''');
      } else if (t.isWebKit) {
        expect(error.stack, '''Error: Fancy error!
    at c ($url:14:36)
    at b ($url:10:6)
    at a ($url:6:6)
    at global code ($url:3:2)''');
      } else if (t.isFirefox) {
        expect(error.stack, '''Error: Fancy error!
    at c (myscript.js:14:11)
    at b (myscript.js:10:5)
    at a (myscript.js:6:5)
    at  (myscript.js:3:1)''');
      }
    });

    test('should not receive console message for pageError', () async {
      final messages = <ConsoleMessage>[];
      final sub = page().onConsole.listen(messages.add);
      addTearDown(sub.cancel);
      await pageErrorOf(() => page().goto('${t.server.PREFIX}/error.html'));
      expect(messages.length, 1);
    });

    test('should contain sourceURL', () async {
      final error =
          await pageErrorOf(() => page().goto('${t.server.PREFIX}/error.html'));
      expect(error.stack, contains('myscript.js'));
    }, skip: t.isWebKit ? 'it.fail no upstream para o WebKit' : false);

    test('should contain the Error.name property', () async {
      final error = await pageErrorOf(() => page().evaluate('''() => {
      setTimeout(() => {
        const error = new Error('my-message');
        error.name = 'my-name';
        throw error;
      }, 0);
    }'''));
      expect(error.name, 'my-name');
      expect(error.message, 'my-message');
    });

    test('should support an empty Error.name property', () async {
      final error = await pageErrorOf(() => page().evaluate('''() => {
      setTimeout(() => {
        const error = new Error('my-message');
        error.name = '';
        throw error;
      }, 0);
    }'''));
      expect(error.name, '');
      expect(error.message, 'my-message');
    });

    test('should handle odd values', () async {
      final cases = <(Object?, String)>[
        (null, 'null'),
        (undefined, 'undefined'),
        (0, '0'),
        ('', ''),
      ];
      for (final (value, message) in cases) {
        // `arg: null` chega como undefined no porte; dentro de uma lista o
        // null chega como null.
        final error = await pageErrorOf(() => page().evaluate('''([value]) => {
        setTimeout(() => { throw value; }, 0);
      }''', arg: [value]));
        expect(error.message, message);
      }
    });

    test('should handle object', () async {
      final error = await pageErrorOf(() => page().evaluate('''() => {
      setTimeout(() => { throw {}; }, 0);
    }'''));
      expect(error.message, t.isChromium ? 'Object' : '[object Object]');
    });

    test('should handle window', () async {
      final error = await pageErrorOf(() => page().evaluate('''() => {
      setTimeout(() => { throw window; }, 0);
    }'''));
      expect(error.message, t.isChromium ? 'Window' : '[object Window]');
    });

    test('should remove a listener of a non-existing event handler', () async {
      // O `page.removeListener('pageerror', () => {})` do upstream: cancelar
      // uma assinatura que nunca recebeu nada nao lanca.
      final sub = page().onPageError.listen((_) {});
      await sub.cancel();
    });

    test('should emit error from unhandled rejects', () async {
      final error = await pageErrorOf(() => page().setContent('''
        <script>
          Promise.reject(new Error('sad :('));
        </script>
    '''));
      expect(error.message, contains('sad :('));
    });

    test('pageErrors should work', () async {
      await page().evaluate('''async () => {
    for (let i = 0; i < 301; i++)
      setTimeout(() => { throw new Error('error' + i); }, 0);
    await new Promise(f => setTimeout(f, 2000));
  }''');

      final errors = await page().pageErrors();
      final messages = errors.map((e) => e.message).toList();

      final expected = [for (var i = 201; i < 301; i++) 'error$i'];

      expect(messages.length, greaterThanOrEqualTo(100),
          reason: 'should be at least 100 errors');
      expect(messages.sublist(messages.length - expected.length), expected,
          reason: 'should return last errors');
    });

    test('clearPageErrors should work', () async {
      await page().evaluate('''() => {
    setTimeout(() => { throw new Error('error1'); }, 0);
    setTimeout(() => { throw new Error('error2'); }, 0);
  }''');
      await page().waitForTimeout(const Duration(seconds: 1));

      var errors = await page().pageErrors();
      expect(errors.map((e) => e.message), contains('error1'));
      expect(errors.map((e) => e.message), contains('error2'));

      await page().clearPageErrors();

      errors = await page().pageErrors();
      expect(errors, isEmpty);

      await page().evaluate('''() => {
    setTimeout(() => { throw new Error('error3'); }, 0);
  }''');
      await page().waitForTimeout(const Duration(seconds: 1));

      errors = await page().pageErrors();
      expect(errors.length, 1);
      expect(errors[0].message, contains('error3'));
    });

    test('should fire illegal character error', () async {
      t.server.setRoute('/error.html', (req, res) async {
        // O Node nao manda content-type (o navegador fareja HTML); o Dart
        // manda text/plain e `x-content-type-options: nosniff` por padrao. O `res.end` do Node manda UTF-8; o
        // `write` do Dart seria latin1.
        res.headers.removeAll(HttpHeaders.contentTypeHeader);
        res.headers.removeAll('x-content-type-options');
        res.add(utf8.encode('''
      <!doctype html>
      <html lang="en">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>vite-project</title>
        </head>
        <body>
          <div id="app"></div>
          <script >
            let a=10；//   !!!note: ； not ;
          </script>
        </body>
      </html>
    '''));
        await res.close();
      });
      final url = '${t.server.PREFIX}/error.html';
      final error = await pageErrorOf(() => page().goto(url));
      if (t.isChromium) {
        expect(error.message, contains('Invalid or unexpected token'));
      } else if (t.isWebKit && t.isWindows) {
        expect(error.message,
            contains('No identifiers allowed directly after numeric literal'));
      } else if (t.isWebKit) {
        expect(error.message, contains('Invalid character'));
      } else {
        expect(error.message, contains('illegal character'));
      }
    });
  });
}
