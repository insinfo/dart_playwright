// Porte de tests/page/page-event-console.spec.ts.
//
// `page.on/once('console')` vira `onConsole.listen`/`onConsole.first`;
// `page.waitForEvent('console', predicate)` vira `waitForConsoleMessage`.
// O `util.inspect(message)` do upstream e o `toString()` do porte. O
// `window.builtins.setTimeout` e o `setTimeout` da pagina: o porte nao
// instala `builtins`. O Firefox do porte e o Juggler (sem BiDi).
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-event-console.spec.ts', (t) {
    Page page() => t.page;

    /// O `page.on('console', ...)` do upstream, cancelado ao fim do teste.
    void onConsole(void Function(ConsoleMessage) listener) {
      final sub = page().onConsole.listen(listener);
      addTearDown(sub.cancel);
    }

    test('should work @smoke', () async {
      final first = page().onConsole.first;
      await Future.wait([
        page().evaluate("() => console.log('hello', 5, { foo: 'bar' })"),
        page().waitForEvent<ConsoleMessage>('console'),
      ]);
      final message = await first;
      if (!t.isFirefox) {
        expect(message.text(), 'hello 5 {foo: bar}');
      } else {
        expect(message.text(), 'hello 5 JSHandle@object');
      }
      expect(message.type(), 'log');
      // Upstream: `await message.args()[0].jsonValue()` == 'hello',
      // `args()[1]` == 5 e `args()[2]` == { foo: 'bar' }.
    }, skip: 'API: ConsoleMessage nao tem args()');

    test('should emit same log twice', () async {
      final messages = <String>[];
      onConsole((m) => messages.add(m.text()));
      await page().evaluate('''() => {
    for (let i = 0; i < 2; ++i)
      console.log('hello');
  }''');
      expect(messages, ['hello', 'hello']);
    });

    test('should use text() for inspection', () async {
      String? text;
      onConsole((value) => text = '$value');
      await page().evaluate("() => console.log('Hello world')");
      expect(text, 'Hello world');
    });

    test('should work for different console API calls', () async {
      final messages = <ConsoleMessage>[];
      onConsole(messages.add);
      // All console events will be reported before `page.evaluate` is
      // finished.
      await page().evaluate('''() => {
    // A pair of time/timeEnd generates only one Console API call.
    console.time('calling console.time');
    console.timeEnd('calling console.time');
    console.trace('calling console.trace');
    console.dir('calling console.dir');
    console.warn('calling console.warn');
    console.error('calling console.error');
    console.info('calling console.info');
    console.debug('calling console.debug');
    console.log(Promise.resolve('should not wait until resolved!'));
  }''');
      // WebKit uses console.debug() to report binding calls, make sure they
      // don't get reported.
      await page().exposeBinding(
          'foobar',
          (_, args) =>
              page().evaluate('value => console.log(value)', arg: args[0]));
      await page().evaluate("() => window['foobar']('Using bindings')");

      expect(messages.map((msg) => msg.type()).toList(), [
        'timeEnd',
        'trace',
        'dir',
        'warning',
        'error',
        'info',
        'debug',
        'log',
        'log'
      ]);
      expect(messages[0].text(), contains('calling console.time'));
      expect(messages.skip(1).map((msg) => msg.text()).toList(), [
        'calling console.trace',
        'calling console.dir',
        'calling console.warn',
        'calling console.error',
        'calling console.info',
        'calling console.debug',
        'Promise',
        'Using bindings',
      ]);
    });

    test('should format the message correctly with time/timeLog/timeEnd',
        () async {
      final messages = <ConsoleMessage>[];
      onConsole(messages.add);
      await page().evaluate('''async () => {
    console.time('foo time');
    await new Promise(x => setTimeout(x, 100));
    console.timeLog('foo time');
    await new Promise(x => setTimeout(x, 100));
    console.timeEnd('foo time');
  }''');
      expect(messages.length, 2);
      if (t.isWebKit) {
        expect(messages[0].type(), 'timeEnd');
      } else if (t.isChromium) {
        expect(messages[0].type(), 'log');
      } else if (t.isFirefox) {
        expect(messages[0].type(), 'timeLog');
      }
      expect(messages[1].type(), 'timeEnd');

      // WebKit has no space before the unit:
      // https://bugs.webkit.org/show_bug.cgi?id=233556
      // Firefox/Bidi has no fractional part.
      expect(messages[0].text(), matches(RegExp(r'foo time: \d+(.\d+)? ?ms')));
      expect(messages[1].text(), matches(RegExp(r'foo time: \d+(.\d+)? ?ms')));
    },
        skip: t.isFirefox
            ? 'fixme no upstream: '
                'https://github.com/microsoft/playwright/issues/10580'
            : false);

    test('should not fail for window object', () async {
      final first = page().onConsole.first;
      await Future.wait([
        page().evaluate('() => console.error(window)'),
        page().waitForEvent<ConsoleMessage>('console'),
      ]);
      final message = await first;
      if (!t.isFirefox) {
        expect(message.text(), 'Window');
      } else {
        expect(message.text(), 'JSHandle@object');
      }
    });

    test("should not fail for object that can't be coerced to a primitive",
        () async {
      final first = page().onConsole.first;
      await Future.wait([
        page().evaluate(
            '() => console.log({ toString() { return {}; }, valueOf() { return {}; } })'),
        page().waitForEvent<ConsoleMessage>('console'),
      ]);
      final message = await first;
      if (!t.isFirefox) {
        expect(
            message.text(),
            matches(
                RegExp(r'\{toString: (Function)?, valueOf: (Function)?\}')));
      } else {
        expect(message.text(), 'JSHandle@object');
      }
    });

    test('should trigger correct Log', () async {
      await page().goto('about:blank');
      final results = await Future.wait([
        page().waitForEvent<ConsoleMessage>('console'),
        page().evaluate('async url => fetch(url).catch(e => {})',
            arg: t.server.EMPTY_PAGE),
      ]);
      final message = results[0] as ConsoleMessage;
      expect(
          message.text(), matches(RegExp('Access-Control-Allow-Origin|CORS')));
      expect(message.type(), 'error');
    },
        skip:
            t.isWebKit && t.isWindows ? 'WebKit no Windows (upstream)' : false);

    test('should have location for console API calls', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForConsoleMessage(
            predicate: (m) => m.text().startsWith('here:')),
        page().goto('${t.server.PREFIX}/consolelog.html'),
      ]);
      final message = results[0] as ConsoleMessage;
      expect(message.type(), 'log');
      // Engines have different column notion. O porte nao tem o `line`
      // (alias de `lineNumber`) do upstream.
      final location = message.location();
      expect({
        'url': location.url,
        'lineNumber': location.lineNumber
      }, {
        'url': '${t.server.PREFIX}/consolelog.html',
        'lineNumber': 7,
      });
    });

    test('should not throw when there are console messages in detached iframes',
        () async {
      // @see https://github.com/GoogleChrome/puppeteer/issues/3865
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForEvent<Page>('popup'),
        page().evaluate('''async () => {
      // 1. Create a popup that Playwright is not connected to.
      const win = window.open('');
      window['_popup'] = win;
      if (window.document.readyState !== 'complete')
        await new Promise(f => window.addEventListener('load', f));
      // 2. In this popup, create an iframe that console.logs a message.
      win.document.body.innerHTML = `<iframe src='/consolelog.html'></iframe>`;
      const frame = win.document.querySelector('iframe');
      if (!frame.contentDocument || frame.contentDocument.readyState !== 'complete')
        await new Promise(f => frame.addEventListener('load', f));
      // 3. After that, remove the iframe.
      frame.remove();
    }'''),
      ]);
      final popup = results[0] as Page;
      // 4. Connect to the popup and make sure it doesn't throw.
      expect(await popup.evaluate('1 + 1'), 2);
    });

    test('should use object previews for arrays and objects', () async {
      String? text;
      onConsole((message) => text = message.text());
      await page().evaluate('() => console.log([1, 2, 3], { a: 1 }, window)');

      if (!t.isFirefox) {
        expect(text, '[1, 2, 3] {a: 1} Window');
      } else {
        expect(text, 'Array JSHandle@object JSHandle@object');
      }
    });

    test('should use object previews for errors', () async {
      String? text;
      onConsole((message) => text = message.text());
      await page().evaluate("() => console.log(new Error('Exception'))");
      if (t.isFirefox) {
        expect(text, 'Error');
      } else if (t.isChromium) {
        expect(text, contains('.evaluate'));
      } else if (t.isWebKit) {
        expect(text, 'Error: Exception');
      }
    },
        skip: t.isChromium
            ? 'diferenca de implementacao: o ".evaluate" do upstream e o frame '
                'da sua classe interna UtilityScript no stack do Error; o porte '
                'avalia a funcao direto, sem esse frame intermediario'
            : false);

    test('do not update console count on unhandled rejections', () async {
      final messages = <String>[];
      onConsole((m) => messages.add(m.text()));

      await page().evaluate('''() => {
    const fail = async () => Promise.reject(new Error('error'));
    console.log('begin');
    void fail();
    void fail();
    fail().catch(() => {
      console.log('end');
    });
  }''');

      await expectPoll(() async => messages, ['begin', 'end']);
    });

    test('should have timestamp', () async {
      // Generous slack to absorb host wall-clock resolution (e.g. ~15.6ms on
      // Windows) vs sub-millisecond browser timestamps.
      final before = DateTime.now().millisecondsSinceEpoch - 100;
      final results = await Future.wait([
        page().waitForEvent<ConsoleMessage>('console'),
        page().evaluate("() => console.log('timestamp test')"),
      ]);
      final message = results[0] as ConsoleMessage;
      final after = DateTime.now().millisecondsSinceEpoch + 100;
      expect(message.timestamp(), greaterThanOrEqualTo(before));
      expect(message.timestamp(), lessThanOrEqualTo(after));
    });

    test('should have increasing timestamps', () async {
      final messages = <ConsoleMessage>[];
      onConsole(messages.add);
      await page().evaluate('''() => {
    console.log('first');
    console.log('second');
    console.log('third');
  }''');
      expect(messages.length, 3);
      for (var i = 1; i < messages.length; i++) {
        expect(messages[i].timestamp(),
            greaterThanOrEqualTo(messages[i - 1].timestamp()));
      }
    });

    test('should have timestamp in consoleMessages', () async {
      // Generous slack to absorb host wall-clock resolution (e.g. ~15.6ms on
      // Windows) vs sub-millisecond browser timestamps.
      final before = DateTime.now().millisecondsSinceEpoch - 100;
      await page().evaluate("() => console.log('stored message')");
      final after = DateTime.now().millisecondsSinceEpoch + 100;
      final messages = await page().consoleMessages();
      expect(messages.length, greaterThanOrEqualTo(1));
      final last = messages[messages.length - 1];
      expect(last.text(), 'stored message');
      expect(last.timestamp(), greaterThanOrEqualTo(before));
      expect(last.timestamp(), lessThanOrEqualTo(after));
    });

    test('consoleMessages should work', () async {
      await page().evaluate('''() => {
    for (let i = 0; i < 301; i++)
      console.log('message' + i);
  }''');

      final messages = await page().consoleMessages();
      final objects = messages
          .map((m) => {'text': m.text(), 'type': m.type(), 'page': m.page()})
          .toList();

      final expected = [
        for (var i = 201; i < 301; i++)
          {'text': 'message$i', 'type': 'log', 'page': same(page())}
      ];

      expect(objects.length, greaterThanOrEqualTo(100),
          reason: 'should be at least 100 messages');
      expect(objects.sublist(objects.length - expected.length), expected,
          reason: 'should return last messages');
    });

    test('clearConsoleMessages should work', () async {
      await page().evaluate('''() => {
    console.log('message1');
    console.log('message2');
  }''');

      var messages = await page().consoleMessages();
      expect(messages.map((m) => m.text()), contains('message1'));
      expect(messages.map((m) => m.text()), contains('message2'));

      await page().clearConsoleMessages();

      messages = await page().consoleMessages();
      expect(messages, isEmpty);

      await page().evaluate("() => console.log('message3')");
      messages = await page().consoleMessages();
      expect(messages.length, 1);
      expect(messages[0].text(), 'message3');
    });

    test('consoleMessages since-navigation filter should work', () async {
      await page().evaluate("() => console.log('before navigation')");
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate("() => console.log('after navigation')");

      final all = await page().consoleMessages(filter: 'all');
      expect(all.map((m) => m.text()), contains('before navigation'));
      expect(all.map((m) => m.text()), contains('after navigation'));

      // since-navigation is the default
      final sinceNav = await page().consoleMessages();
      expect(
          sinceNav.map((m) => m.text()), isNot(contains('before navigation')));
      expect(sinceNav.map((m) => m.text()), contains('after navigation'));
    });

    test('pageErrors since-navigation filter should work', () async {
      t.server.setContent('/page1',
          "<script>throw new Error('page1 error');</script>", 'text/html');
      t.server.setContent('/page2',
          "<script>throw new Error('page2 error');</script>", 'text/html');

      await page().goto('${t.server.PREFIX}/page1');
      await page().goto('${t.server.PREFIX}/page2');

      final all = await page().pageErrors(filter: 'all');
      expect(all.map((e) => e.message), contains('page1 error'));
      expect(all.map((e) => e.message), contains('page2 error'));

      // since-navigation is the default
      final sinceNav = await page().pageErrors();
      expect(sinceNav.map((e) => e.message), isNot(contains('page1 error')));
      expect(sinceNav.map((e) => e.message), contains('page2 error'));
    });
  });
}
