// Porte de tests/page/page-wait-for-function.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
//
// `polling` e um Duration; sem ele o predicado roda a cada quadro, como o
// `'raf'` do upstream. Removidos por isso: 'should throw on polling:mutation'
// e 'should throw on bad polling value' (um valor de polling que nao e
// numero nem 'raf' nao passa pelo tipo).
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-wait-for-function.spec.ts', (t) {
    Page page() => t.page;

    test('should timeout', () async {
      final startTime = DateTime.now();
      const timeout = 42;
      await page().waitForTimeout(const Duration(milliseconds: timeout));
      expect(DateTime.now().difference(startTime).inMilliseconds,
          greaterThanOrEqualTo(timeout ~/ 2));
    });

    test('should accept a string', () async {
      final watchdog = page().waitForFunction('window.__FOO === 1');
      await page().evaluate('() => window["__FOO"] = 1');
      await watchdog;
    });

    test('should work when resolved right before execution context disposal',
        () async {
      await page().addInitScript('() => window["__RELOADED"] = true');
      await page().waitForFunction('''() => {
    if (!window['__RELOADED'])
      window.location.reload();
    return true;
  }''');
    });

    test('should poll on interval', () async {
      const polling = 100;
      final timeDelta = await page().waitForFunction('''() => {
    if (!window['__startTime']) {
      window['__startTime'] = Date.now();
      return false;
    }
    return Date.now() - window['__startTime'];
  }''', polling: const Duration(milliseconds: polling));
      expect(await timeDelta.jsonValue(), greaterThanOrEqualTo(polling));
    });

    test('should avoid side effects after timeout', () async {
      var counter = 0;
      final sub = page().onConsole.listen((_) => ++counter);
      addTearDown(sub.cancel);
      final error = await errorOf(page().waitForFunction('''() => {
    window['counter'] = (window['counter'] || 0) + 1;
    console.log(window['counter']);
  }''',
          polling: const Duration(milliseconds: 1),
          timeout: const Duration(seconds: 1)));
      final savedCounter = counter;
      await page().waitForTimeout(const Duration(seconds: 2));
      expect('$error', contains('Timeout 1000ms exceeded'));
      expect(counter, savedCounter);
    });

    test('should poll on raf', () async {
      final watchdog =
          page().waitForFunction("() => window['__FOO'] === 'hit'");
      await page().evaluate("() => window['__FOO'] = 'hit'");
      await watchdog;
    });

    test('should fail with predicate throwing on first call', () async {
      final error = await errorOf(
          page().waitForFunction("() => { throw new Error('oh my'); }"));
      expect('$error', contains('oh my'));
    });

    test('should fail with predicate throwing sometimes', () async {
      final error = await errorOf(page().waitForFunction('''() => {
    window['counter'] = (window['counter'] || 0) + 1;
    if (window['counter'] === 3)
      throw new Error('Bad counter!');
    return window['counter'] === 5 ? 'result' : false;
  }'''));
      expect('$error', contains('Bad counter!'));
    });

    test('should fail with ReferenceError on wrong page', () async {
      final error =
          await errorOf(page().waitForFunction('() => globalVar === 123'));
      expect('$error', contains('globalVar'));
    });

    test('should work with strict CSP policy', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers
            .set('Content-Security-Policy', 'script-src ${t.server.PREFIX}');
        await t.server.serveFile(req.raw);
      });
      await page().goto(t.server.EMPTY_PAGE);
      Object? error;
      final p = page()
          .waitForFunction("() => window['__FOO'] === 'hit'")
          .then<void>((_) {}, onError: (Object e) => error = e);
      await page().waitForTimeout(const Duration(seconds: 1));
      await page().evaluate("() => window['__FOO'] = 'hit'");
      await p;
      expect(error, isNull);
    });

    test('should throw negative polling interval', () async {
      final error = await errorOf(page().waitForFunction(
          '() => !!document.body',
          polling: const Duration(milliseconds: -10)));
      expect('$error', contains('Cannot poll with non-positive interval'));
    });

    test('should return the success value as a JSHandle', () async {
      expect(await (await page().waitForFunction('() => 5')).jsonValue(), 5);
    });

    test('should return the window as a success value', () async {
      expect(await page().waitForFunction('() => window'), isNotNull);
    });

    test('should accept ElementHandle arguments', () async {
      await page().setContent('<div></div>');
      final div = await page().querySelector('div');
      var resolved = false;
      final waitForFunction = page()
          .waitForFunction('(element) => !element.parentElement', arg: div)
          .then((_) => resolved = true);
      expect(resolved, false);
      await page().evaluate('(element) => element.remove()', arg: div);
      await waitForFunction;
    });

    test('should respect timeout', () async {
      final error = await errorOf(page()
          .waitForFunction('false', timeout: const Duration(milliseconds: 10)));
      expect('$error', contains('Timeout 10ms exceeded'));
      expect(error, isA<TimeoutException>());
    });

    test('should respect default timeout', () async {
      page().setDefaultTimeout(const Duration(milliseconds: 1));
      final error = await errorOf(page().waitForFunction('false'));
      expect(error, isA<TimeoutException>());
      expect('$error', contains('Timeout 1ms exceeded'));
    });

    test('should disable timeout when its set to 0', () async {
      final watchdog = page().waitForFunction('''() => {
    window['__counter'] = (window['__counter'] || 0) + 1;
    return window['__injected'];
  }''', timeout: Duration.zero, polling: const Duration(milliseconds: 10));
      await page().waitForFunction('() => window["__counter"] > 10');
      await page().evaluate('() => window["__injected"] = true');
      await watchdog;
    });

    test('should survive cross-process navigation', () async {
      var fooFound = false;
      final waitForFunction = page()
          .waitForFunction('window.__FOO === 1')
          .then((_) => fooFound = true);
      await page().goto(t.server.EMPTY_PAGE);
      expect(fooFound, false);
      await page().reload();
      expect(fooFound, false);
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/grid.html');
      expect(fooFound, false);
      await page().evaluate('() => window["__FOO"] = 1');
      await waitForFunction;
      expect(fooFound, true);
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should survive navigations', () async {
      final watchdog = page().waitForFunction('() => window["__done"]');
      await page().goto(t.server.EMPTY_PAGE);
      await page().goto('${t.server.PREFIX}/consolelog.html');
      await page().evaluate('() => window["__done"] = true');
      await watchdog;
    });

    test('should work with multiline body', () async {
      final result = await page().waitForFunction('''
    (() => true)()
  ''');
      expect(await result.jsonValue(), true);
    });

    test('should wait for predicate with arguments', () async {
      await page().waitForFunction('({ arg1, arg2 }) => arg1 + arg2 === 3',
          arg: {'arg1': 1, 'arg2': 2});
    });

    Future<void> notCalledAfter(bool fail) async {
      await page().goto(t.server.EMPTY_PAGE);
      final messages = <String>[];
      final sub = page().onConsole.listen((msg) {
        if (msg.text().startsWith('waitForFunction')) messages.add(msg.text());
      });
      addTearDown(sub.cancel);
      for (var i = 1; i <= 3; i++) {
        final body = fail
            ? "() => { console.log('waitForFunction$i'); throw new Error('waitForFunction$i'); }"
            : "() => { console.log('waitForFunction$i'); return true; }";
        await page()
            .waitForFunction(body)
            .then<void>((_) {}, onError: (Object _) {});
        if (i < 3) await page().reload();
      }
      await expectPoll(() async => messages.join('|'),
          'waitForFunction1|waitForFunction2|waitForFunction3');
    }

    test('should not be called after finishing successfully',
        () => notCalledAfter(false));
    test('should not be called after finishing unsuccessfully',
        () => notCalledAfter(true));

    test('should throw when frame is detached', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final promise = errorOf(frame.waitForFunction('() => false'));
      await detachFrame(page(), 'frame1');
      final error = await promise;
      expect(
          '$error',
          matches(
              RegExp('Frame was detached|Execution context was destroyed')));
    });
  });
}
