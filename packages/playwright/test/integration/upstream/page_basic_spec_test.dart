// Porte de tests/page/page-basic.spec.ts.
//
// Os eventos `load`/`domcontentloaded` do porte sao `Stream<void>`: nao
// carregam a pagina como argumento, entao os testes "should pass self as
// argument" conferem que o evento chega durante o `goto` da pagina que o
// emitiu. O `error.stack` do upstream e o `StackTrace` do Dart, que passa
// por este arquivo. "should iterate over page properties" depende de
// reflexao (`for...in`), que o Dart nao tem.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-basic.spec.ts', (t) {
    Page page() => t.page;

    test('should fire load when expected', () async {
      await Future.wait([
        page().goto('about:blank'),
        page().waitForEvent<void>('load'),
      ]);
    });

    test('async stacks should work', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        final socket = await res.detachSocket(writeHeaders: false);
        socket.destroy();
      });
      Object? error;
      StackTrace? stack;
      try {
        await page().goto(t.server.EMPTY_PAGE);
      } catch (e, s) {
        error = e;
        stack = s;
      }
      expect(error, isNotNull);
      expect('$stack', contains('page_basic_spec_test.dart'));
    });

    test('should provide access to the opener page', () async {
      final results = await Future.wait([
        page().waitForEvent<Page>('popup'),
        page().evaluate("() => { window.open('about:blank'); }"),
      ]);
      final popup = results[0] as Page;
      final opener = popup.opener();
      expect(identical(opener, page()), isTrue);
    });

    test('should fire domcontentloaded when expected', () async {
      final navigatedPromise = page().goto('about:blank');
      await page().waitForEvent<void>('domcontentloaded');
      await navigatedPromise;
    });

    test('should pass self as argument to domcontentloaded event', () async {
      // O stream e `Stream<void>`: o argumento do evento e a propria pagina
      // de quem o stream foi lido.
      var fired = false;
      final event = page().onDomContentLoaded.first.then((_) => fired = true);
      await Future.wait([event, page().goto('about:blank')]);
      expect(fired, isTrue);
    });

    test('should pass self as argument to load event', () async {
      var fired = false;
      final event = page().onLoad.first.then((_) => fired = true);
      await Future.wait([event, page().goto('about:blank')]);
      expect(fired, isTrue);
    });

    test('page.url should work', () async {
      expect(page().url(), 'about:blank');
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);
    });

    test('page.url should include hashes', () async {
      await page().goto('${t.server.EMPTY_PAGE}#hash');
      expect(page().url(), '${t.server.EMPTY_PAGE}#hash');
      await page().evaluate("() => { window.location.hash = 'dynamic'; }");
      expect(page().url(), '${t.server.EMPTY_PAGE}#dynamic');
    });

    test('page.title should return the page title', () async {
      await page().goto('${t.server.PREFIX}/title.html');
      expect(await page().title(), 'Woof-Woof');
    });

    test('page.title should not throw during navigation', () async {
      await page().setContent('<title>hello</title>');
      final promise = page().goto('${t.server.PREFIX}/title.html');
      final results = await Future.wait<Object?>([
        page().title().then<Object?>((v) => v, onError: (Object e) => e),
        promise,
      ]);
      final titleOrError = results[0];
      expect(titleOrError, isA<String>());
      expect(titleOrError,
          matches(RegExp(r'^(hello|Loading http.*title.html||Woof-Woof)$')));
      await expectPoll(() => page().title(), 'Woof-Woof');
    });

    test('page.close should work with window.close', () async {
      final newPagePromise = page().waitForEvent<Page>('popup');
      await page().evaluate(
          "() => { window['newPage'] = window.open('about:blank'); }");
      final newPage = await newPagePromise;
      final closedPromise = newPage.onClose.first;
      await page().evaluate("() => window['newPage'].close()");
      await closedPromise;
    });

    test('page.frame should respect name', () async {
      await page().setContent('<iframe name=target></iframe>');
      expect(page().frame(name: 'bogus'), isNull);
      final frame = page().frame(name: 'target');
      expect(frame, isNotNull);
      expect(frame == page().mainFrame().childFrames()[0], isTrue);
    });

    test('page.frame should respect url', () async {
      await page().setContent('<iframe src="${t.server.EMPTY_PAGE}"></iframe>');
      expect(page().frame(url: RegExp('bogus')), isNull);
      expect(page().frame(url: RegExp('empty'))!.url(), t.server.EMPTY_PAGE);
    });

    test('should have sane user agent', () async {
      final userAgent =
          await page().evaluate('() => navigator.userAgent') as String;
      final parts =
          userAgent.split(RegExp(r'[()]')).map((part) => part.trim()).toList();
      String? part(int i) => i < parts.length ? parts[i] : null;
      final part1 = part(0);
      final part3 = part(2);
      final part4 = part(3);
      final part5 = part(4);
      // First part is always "Mozilla/5.0"
      expect(part1, 'Mozilla/5.0');
      // Second part in parenthesis is platform - ignore it.

      // Third part for Firefox is the last one and encodes engine and browser
      // versions.
      if (t.isFirefox) {
        final split = part3!.split(' ');
        final engine = split[0];
        final browser = split[1];
        expect(engine.startsWith('Gecko'), isTrue);
        expect(browser.startsWith('Firefox'), isTrue);
        expect(part4, isNull);
        expect(part5, isNull);
        return;
      }
      // For both options.CHROMIUM and options.WEBKIT, third part is the
      // AppleWebKit version.
      expect(part3!.startsWith('AppleWebKit/'), isTrue);
      expect(part4, 'KHTML, like Gecko');
      // 5th part encodes real browser name and engine version.
      final tokens = part5!.split(' ');
      final engine = tokens[0];
      final browser = tokens.where((t) => t.startsWith('Safari/')).firstOrNull;
      expect(browser?.startsWith('Safari/'), isTrue);
      if (t.isChromium) {
        expect(engine.contains('Chrome/'), isTrue);
      } else {
        expect(engine.startsWith('Version/'), isTrue);
      }
    });

    test('page.press should work', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().press('textarea', 'a');
      expect(
          await page()
              .evaluate("() => document.querySelector('textarea').value"),
          'a');
    });

    test('page.press should work for Enter', () async {
      await page()
          .setContent('<input onkeypress="console.log(\'press\')"></input>');
      final messages = <ConsoleMessage>[];
      final sub = page().onConsole.listen(messages.add);
      addTearDown(sub.cancel);
      await page().press('input', 'Enter');
      expect(messages[0].text(), 'press');
    });

    test('frame.press should work', () async {
      await page().setContent(
          '<iframe name=inner src="${t.server.PREFIX}/input/textarea.html"></iframe>');
      final frame = page().frame(name: 'inner')!;
      await frame.press('textarea', 'a');
      expect(
          await frame
              .evaluate("() => document.querySelector('textarea').value"),
          'a');
    });

    test('has navigator.webdriver set to true', () async {
      expect(await page().evaluate('() => navigator.webdriver'), true);
    });

    test('should iterate over page properties', () async {
      // for (const prop in page) { ... }
    }, skip: 'sem reflexao em Dart: nao ha como iterar as propriedades');
  });
}
