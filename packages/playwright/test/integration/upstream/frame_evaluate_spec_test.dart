// Porte de tests/page/frame-evaluate.spec.ts.
//
// Os dois testes de descarte de contexto leem o mapa interno de contextos de
// execucao do delegate da pagina (`toImpl(page).delegate`), que o porte nao
// expoe; ficam pulados com o corpo reduzido ao que a API publica alcanca.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('frame-evaluate.spec.ts', (t) {
    Page page() => t.page;

    test('should have different execution contexts', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      expect(page().frames().length, 2);
      await page().frames()[0].evaluate("() => window['FOO'] = 'foo'");
      await page().frames()[1].evaluate("() => window['FOO'] = 'bar'");
      expect(await page().frames()[0].evaluate("() => window['FOO']"), 'foo');
      expect(await page().frames()[1].evaluate("() => window['FOO']"), 'bar');
    });

    test('should have correct execution contexts @smoke', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(page().frames().length, 2);
      expect(
          await page()
              .frames()[0]
              .evaluate('() => document.body.textContent.trim()'),
          '');
      expect(
          await page()
              .frames()[1]
              .evaluate('() => document.body.textContent.trim()'),
          "Hi, I'm frame");
    });

    test('should dispose context on navigation', () async {
      // expectContexts(toImpl(page), 4, browserName) antes e 2 depois.
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(page().frames().length, 2);
      await page().goto(t.server.EMPTY_PAGE);
    },
        skip: 'API: sem acesso ao mapa interno de contextos de execucao '
            '(toImpl(page).delegate._contextIdToContext)');

    test('should dispose context on cross-origin navigation', () async {
      // expectContexts(toImpl(page), 4, browserName) antes e 2 depois.
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(page().frames().length, 2);
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
    },
        skip: 'API: sem acesso ao mapa interno de contextos de execucao '
            '(toImpl(page).delegate._contextIdToContext)');

    test('should execute after cross-site navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final mainFrame = page().mainFrame();
      expect(await mainFrame.evaluate('() => window.location.href'),
          contains(t.server.EMPTY_PAGE));
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      expect(await mainFrame.evaluate('() => window.location.href'),
          contains(t.server.CROSS_PROCESS_PREFIX));
    });

    test('should not allow cross-frame js handles', () async {
      // TODO: this should actually be possible because frames script each
      // other, but protocol implementations do not support this. For now,
      // assume current behavior.
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final handle = await page().evaluateHandle('''() => {
        const iframe = document.querySelector('iframe');
        const foo = { bar: 'baz' };
        iframe.contentWindow['__foo'] = foo;
        return foo;
      }''');
      final childFrame = page().mainFrame().childFrames()[0];
      final childResult = await childFrame.evaluate("() => window['__foo']");
      expect(childResult, {'bar': 'baz'});
      final error =
          await errorOf(childFrame.evaluate('foo => foo.bar', arg: handle));
      expect(
          error.toString(),
          contains(
              'JSHandles can be evaluated only in the context they were created!'));
    });

    test('should allow cross-frame element handles', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final bodyHandle =
          await page().mainFrame().childFrames()[0].querySelector('body');
      final result =
          await page().evaluate('body => body.innerHTML', arg: bodyHandle);
      expect((result as String).trim(), "<div>Hi, I'm frame</div>");
    });

    test(
        'should not allow cross-frame element handles when frames do not script each other',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(
          page(), 'frame1', '${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      final bodyHandle = await frame.querySelector('body');
      final error = await errorOf(
          page().evaluate('body => body.innerHTML', arg: bodyHandle));
      expect(error.toString(),
          contains('Unable to adopt element handle from a different document'));
    });

    test('should throw for detached frames', () async {
      final frame1 = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await detachFrame(page(), 'frame1');
      final error = await errorOf(frame1.evaluate('() => 7 * 8'));
      expect(error.toString(), contains('frame.evaluate: Frame was detached'));
    });

    test('should be isolated between frames', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      expect(page().frames().length, 2);
      final [frame1, frame2] = page().frames();
      expect(frame1 != frame2, isTrue);

      await Future.wait([
        frame1.evaluate("() => window['a'] = 1"),
        frame2.evaluate("() => window['a'] = 2"),
      ]);
      final [a1, a2] = await Future.wait([
        frame1.evaluate("() => window['a']"),
        frame2.evaluate("() => window['a']"),
      ]);
      expect(a1, 1);
      expect(a2, 2);
    });

    test('should work in iframes that failed initial navigation', () async {
      await page().setContent('''
    <meta http-equiv="Content-Security-Policy" content="script-src 'none';">
    <iframe src='javascript:""'></iframe>
  ''', waitUntil: WaitUntilState.domcontentloaded);
      await page().evaluate('''() => {
        const iframe = document.querySelector('iframe');
        const div = iframe.contentDocument.createElement('div');
        iframe.contentDocument.body.appendChild(div);
      }''');
      expect(page().frames()[1].url(), t.isWebKit ? 'about:blank' : '');
      // Main world should work.
      expect(await page().frames()[1].evaluate('() => window.location.href'),
          'about:blank');
      // Utility world should work.
      expect(await page().frames()[1].querySelector('div'), isNotNull);
    });

    test(
        'should work in iframes that interrupted initial javascript url navigation',
        () async {
      // Chromium does not report isolated world for the iframe.
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        const iframe = document.createElement('iframe');
        iframe.src = 'javascript:""';
        document.body.appendChild(iframe);
        iframe.contentDocument.open();
        iframe.contentDocument.write('<div>hello</div>');
        iframe.contentDocument.close();
      }''');
      // Main world should work.
      expect(
          await page().frames()[1].evaluate('() => window.top.location.href'),
          t.server.EMPTY_PAGE);
      // Utility world should work.
      expect(await page().frames()[1].querySelector('div'), isNotNull);
    });

    test('evaluateHandle should work', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final mainFrame = page().mainFrame();
      final windowHandle = await mainFrame.evaluateHandle('() => window');
      expect(windowHandle, isNotNull);
    });
  });
}
