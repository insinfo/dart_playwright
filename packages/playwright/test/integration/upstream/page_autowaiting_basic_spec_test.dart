// Porte de tests/page/page-autowaiting-basic.spec.ts.
//
// O `page.waitForEvent('framenavigated' | 'load')` do upstream e o primeiro
// evento de `onFrameNavigated`/`onLoad`. O `__testHookAfterPointerAction` vai
// pela zona de
// `runWithActionTestHooks`. O porte nao prefixa as mensagens com o nome da
// API (`page.click: `). O `expect(locator).toBeVisible()` do
// playwright_test vira o `waitFor` do locator, que registra o mesmo
// "locator resolved to" no call log.
import 'package:playwright/playwright.dart';
import 'package:playwright/src/action_test_hooks.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `stripAnsi` de tests/config/utils.ts.
String _stripAnsi(String s) =>
    s.replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '');

void main() {
  pageSpecs('page-autowaiting-basic.spec.ts', (t) {
    Page page() => t.page;

    List<String> initServer() {
      final messages = <String>[];
      t.server.setRoute('/empty.html', (req, res) async {
        messages.add('route');
        res.headers.set('Content-Type', 'text/html');
        res.write("<link rel='stylesheet' href='./one-style.css'>");
        await res.close();
      });
      return messages;
    }

    test('should await navigation when clicking anchor', () async {
      final messages = initServer();
      await page().setContent(
          '<a id="anchor" href="${t.server.EMPTY_PAGE}">empty.html</a>');
      await Future.wait<Object?>([
        page().click('a').then((_) => messages.add('click')),
        page().onFrameNavigated.first.then((_) => messages.add('navigated')),
      ]);
      expect(messages.join('|'), 'route|navigated|click');
    });

    test('should not stall on JS navigation link', () async {
      await page()
          .setContent('<a href="javascript:console.log(1)">console.log</a>');
      await page().click('a');
    });

    test('should await cross-process navigation when clicking anchor',
        () async {
      final messages = initServer();
      await page().setContent(
          '<a href="${t.server.CROSS_PROCESS_PREFIX}/empty.html">empty.html</a>');

      await Future.wait<Object?>([
        page().click('a').then((_) => messages.add('click')),
        page().onFrameNavigated.first.then((_) => messages.add('navigated')),
      ]);
      expect(messages.join('|'), 'route|navigated|click');
    });

    test('should await form-get on click', () async {
      final messages = <String>[];
      t.server.setRoute('/empty.html?foo=bar', (req, res) async {
        messages.add('route');
        res.headers.set('Content-Type', 'text/html');
        res.write("<link rel='stylesheet' href='./one-style.css'>");
        await res.close();
      });

      await page().setContent('''
        <form action="${t.server.EMPTY_PAGE}" method="get">
          <input name="foo" value="bar">
          <input type="submit" value="Submit">
        </form>''');

      await Future.wait<Object?>([
        page().click('input[type=submit]').then((_) => messages.add('click')),
        page().onFrameNavigated.first.then((_) => messages.add('navigated')),
      ]);
      expect(messages.join('|'), 'route|navigated|click');
    });

    test('should await form-post on click', () async {
      final messages = initServer();
      await page().setContent('''
        <form action="${t.server.EMPTY_PAGE}" method="post">
          <input name="foo" value="bar">
          <input type="submit" value="Submit">
        </form>''');

      await Future.wait<Object?>([
        page().click('input[type=submit]').then((_) => messages.add('click')),
        page().onFrameNavigated.first.then((_) => messages.add('navigated')),
      ]);
      expect(messages.join('|'), 'route|navigated|click');
    });

    test('should work with noWaitAfter: true', () async {
      t.server.setRoute('/empty.html', (req, res) {});
      await page().setContent(
          '<a id="anchor" href="${t.server.EMPTY_PAGE}">empty.html</a>');
      await page().click('a', noWaitAfter: true);
    });

    test(
        'should work with dblclick without noWaitAfter when navigation is stalled',
        () async {
      t.server.setRoute('/empty.html', (req, res) {});
      await page().setContent(
          '<a id="anchor" href="${t.server.EMPTY_PAGE}">empty.html</a>');
      await page().dblclick('a');
    });

    test('should work with waitForLoadState(load)', () async {
      final messages = initServer();
      await page().setContent(
          '<a id="anchor" href="${t.server.EMPTY_PAGE}">empty.html</a>');
      await Future.wait<Object?>([
        page()
            .click('a')
            .then((_) => page().waitForLoadState(state: WaitUntilState.load))
            .then((_) => messages.add('clickload')),
        page().onLoad.first.then((_) => messages.add('load')),
      ]);
      expect(messages.join('|'), 'route|load|clickload');
    });

    test('should work with goto following click', () async {
      t.server.setRoute('/login.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write('You are logged in');
        await res.close();
      });

      await page().setContent('''
        <form action="${t.server.PREFIX}/login.html" method="get">
          <input type="text">
          <input type="submit" value="Submit">
        </form>''');

      await page().fill('input[type=text]', 'admin');
      await page().click('input[type=submit]');
      await page().goto(t.server.EMPTY_PAGE);
    });

    test('should report navigation in the log when clicking anchor', () async {
      await page().setContent(
          '<a href="${t.server.PREFIX}/frames/one-frame.html">click me</a>');
      final error = await errorOf(runWithActionTestHooks(
          ActionTestHooks(
              afterPointerAction: () =>
                  Future<void>.delayed(const Duration(milliseconds: 6000))),
          () =>
              page().click('a', timeout: const Duration(milliseconds: 5000))));
      expect('$error', contains('Timeout 5000ms exceeded.'));
      expect('$error', contains('waiting for scheduled navigations to finish'));
      expect('$error',
          contains('navigated to "${t.server.PREFIX}/frames/one-frame.html"'));
    });

    test('should report and collapse log in action', () async {
      await page().setContent(
          "<input id='checkbox' type='checkbox' style=\"visibility: hidden\"></input>");
      final error = await errorOf(page()
          .locator('input')
          .click(timeout: const Duration(milliseconds: 5000)));
      final message = _stripAnsi('$error');
      expect(message, contains('Call log:'));
      expect(message, matches(RegExp(r'\d+ × waiting for')));
      final logLines =
          message.substring(message.indexOf('Call log:')).split('\n');
      expect(logLines.length, lessThan(30));
    });

    test('should report and collapse log in expect', () async {
      await page().setContent(
          "<input id='checkbox' type='checkbox' style=\"visibility: hidden\"></input>");
      final error = await errorOf(page()
          .locator('input')
          .waitFor(timeout: const Duration(milliseconds: 5000)));
      final message = _stripAnsi('$error');
      expect(message, contains('Call log:'));
      expect(message, matches(RegExp(r'\d+ × locator resolved to')));
    },
        skip:
            'API: sem o expect(locator).toBeVisible() do playwright_test; o waitFor registra "locator resolved to" so quando muda, sem o "N ×"');
  });
}
