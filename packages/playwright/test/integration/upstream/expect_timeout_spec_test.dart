// Porte de tests/page/expect-timeout.spec.ts.
//
// Os `expect(locator).toX(..., { timeout, signal })` do upstream sao os
// `expectLocator`/`expectPage` de package:playwright_test com os mesmos
// `timeout:` e `signal:`; o erro de uma assertion e o `ExpectError`, com a
// mensagem do upstream em `message`. O `AbortController` e o de
// package:playwright_test, com o mesmo `abort(reason)` do da plataforma web.
//
// `window.builtins.setTimeout` e o `setTimeout` da pagina: o porte nao
// instala o relogio falso, entao nao ha `builtins` separado.
import 'package:playwright/playwright.dart' show PlaywrightTimeoutException;
import 'package:playwright_test/playwright_test.dart'
    show AbortController, ExpectError, expectLocator, expectPage;
import 'package:test/test.dart';

import 'page_specs_server.dart';

String stripAnsi(String text) =>
    text.replaceAll(RegExp(r'\x1B\[[0-9;]*[A-Za-z]'), '');

Future<ExpectError> expectErrorOf(Future<void> future) async =>
    await errorOf(future) as ExpectError;

void main() {
  pageSpecs('expect-timeout.spec.ts', (t) {
    test('should print element not found', () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');
      final error = await expectErrorOf(
          expectLocator(page.locator('no-such-thing'))
              .toHaveText('hey', timeout: const Duration(milliseconds: 1000)));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('no-such-thing')
Expected: "hey"
Timeout: 1000ms
Error: element(s) not found

Call log:
'''));
    });

    test('should print timed out error message when value does not match',
        () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');
      final error = await expectErrorOf(expectLocator(page.locator('div'))
          .toHaveText('hey', timeout: const Duration(milliseconds: 1000)));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator:  locator('div')
Expected: "hey"
Received: "Text content"
Timeout:  1000ms

Call log:
'''));
    });

    test('should print timed out error message with impossible timeout',
        () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');
      final error = await expectErrorOf(
          expectLocator(page.locator('no-such-thing'))
              .toHaveText('hey', timeout: const Duration(milliseconds: 1)));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator: locator('no-such-thing')
Expected: "hey"
Timeout: 1ms
Error: element(s) not found

Call log:'''));
    });

    test(
        'should print timed out error message when value does not match with impossible timeout',
        () async {
      final page = t.page;
      await page.setContent('<div id=node>Text content</div>');
      final error = await expectErrorOf(expectLocator(page.locator('div'))
          .toHaveText('hey', timeout: const Duration(milliseconds: 1)));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator:  locator('div')
Expected: "hey"
Received: "Text content"
Timeout:  1ms

Call log:
'''));
    });

    test('should have timeout error name', () async {
      final page = t.page;
      final error = await errorOf(page.waitForSelector('#not-found',
          timeout: const Duration(milliseconds: 1)));
      // error.name === 'TimeoutError'.
      expect(error, isA<PlaywrightTimeoutException>());
    });

    test('should not throw when navigating during one-shot check', () async {
      final page = t.page;
      await page.setContent('<div>hello</div>');
      final promise = expectLocator(page.locator('div')).toHaveText('bye');
      await page.goto(t.server.EMPTY_PAGE);
      await page.setContent('<div>bye</div>');
      await promise;
    });

    test('should not throw when navigating during first locator handler check',
        () async {
      final page = t.page;
      await page.addLocatorHandler(page.locator('span'), (locator) async {});
      await page.setContent('<div>hello</div>');
      final promise = expectLocator(page.locator('div')).toHaveText('bye');
      await page.goto(t.server.EMPTY_PAGE);
      await page.setContent('<div>bye</div>');
      await promise;
    });

    test('should timeout during first locator handler check', () async {
      final page = t.page;
      await page.addLocatorHandler(page.locator('div'), (locator) async {});
      await page.setContent('<div>hello</div><span>bye</span>');
      final error = await expectErrorOf(expectLocator(page.locator('span'))
          .toHaveText('bye', timeout: const Duration(milliseconds: 3000)));
      expect(stripAnsi(error.message), contains('''
expect(locator).toHaveText(expected) failed

Locator:  locator('span')
Expected: "bye"
Received: ""
Timeout:  3000ms

Call log:
'''));
      expect(
          error.message,
          contains("locator handler has finished, waiting for locator('div') "
              'to be hidden'));
      expect(error.message,
          contains('locator resolved to visible <div>hello</div>'));
    });

    test(
        'should not miss element that appears between retries before the deadline',
        () async {
      final page = t.page;
      await page
          .setContent('<div id="target" style="display:none">content</div>');
      await page.evaluate('''() => {
        window.setTimeout(() => {
          document.getElementById('target').style.display = 'block';
        }, 1500);
      }''');
      await expectLocator(page.locator('#target'))
          .toBeVisible(timeout: const Duration(milliseconds: 1800));
    });

    test('should fail like a timeout when the signal is aborted mid-assertion',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      final controller = AbortController();
      final promise = expectErrorOf(expectLocator(page.locator('span'))
          .toBeVisible(
              timeout: const Duration(milliseconds: 5000),
              signal: controller.signal));
      await page.waitForTimeout(const Duration(milliseconds: 500));
      controller.abort(StateError('stop it'));
      final error = await promise;
      // error.name !== 'AbortError': o erro e o da assertion.
      expect(stripAnsi(error.message), contains('''
expect(locator).toBeVisible() failed

Locator: locator('span')
Expected: visible
Error: element(s) not found

Call log:
  - Expect "toBeVisible" locator('span') with timeout 5000ms
  - waiting for locator('span')
  - operation was aborted: stop it'''));
    });

    test('should fail like a timeout when toHaveText is aborted mid-assertion',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      final controller = AbortController();
      final promise = expectErrorOf(expectLocator(page.locator('span'))
          .toHaveText('missing',
              timeout: const Duration(milliseconds: 5000),
              signal: controller.signal));
      await page.waitForTimeout(const Duration(milliseconds: 300));
      controller.abort(StateError('stop it'));
      final error = await promise;
      expect(stripAnsi(error.message),
          contains('expect(locator).toHaveText(expected) failed'));
    });

    test('should fail like a timeout when toHaveCount is aborted mid-assertion',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      final controller = AbortController();
      final promise = expectErrorOf(expectLocator(page.locator('span'))
          .toHaveCount(3,
              timeout: const Duration(milliseconds: 5000),
              signal: controller.signal));
      await page.waitForTimeout(const Duration(milliseconds: 300));
      controller.abort(StateError('stop it'));
      final error = await promise;
      expect(stripAnsi(error.message),
          contains('expect(locator).toHaveCount(expected) failed'));
    });

    test(
        'should fail like a timeout when toMatchAriaSnapshot is aborted mid-assertion',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      final controller = AbortController();
      final promise = expectErrorOf(expectLocator(page.locator('body'))
          .toMatchAriaSnapshot('- list',
              timeout: const Duration(milliseconds: 5000),
              signal: controller.signal));
      await page.waitForTimeout(const Duration(milliseconds: 300));
      controller.abort(StateError('stop it'));
      final error = await promise;
      expect(stripAnsi(error.message),
          contains('expect(locator).toMatchAriaSnapshot(expected) failed'));
    });

    test('should fail like a timeout when toHaveURL is aborted mid-assertion',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      final controller = AbortController();
      final promise = expectErrorOf(expectPage(page).toHaveURL(
          'https://example.com/',
          timeout: const Duration(milliseconds: 5000),
          signal: controller.signal));
      await page.waitForTimeout(const Duration(milliseconds: 500));
      controller.abort(StateError('stop it'));
      final error = await promise;
      expect(stripAnsi(error.message),
          contains('expect(page).toHaveURL(expected) failed'));
    });

    test('should fail the assertion when the signal is already aborted',
        () async {
      final page = t.page;
      await page.setContent('<div>content</div>');
      {
        final controller = AbortController();
        controller.abort(StateError('already aborted'));
        final error = await expectErrorOf(expectLocator(page.locator('div'))
            .toBeVisible(
                timeout: const Duration(milliseconds: 5000),
                signal: controller.signal));
        expect(stripAnsi(error.message), '''
expect(locator).toBeVisible() failed

Locator: locator('div')
Expected: visible
Error: The assertion was aborted: already aborted
''');
      }
      {
        final controller = AbortController();
        controller.abort('stop it');
        final error = await expectErrorOf(expectPage(page).toHaveURL(
            t.server.EMPTY_PAGE,
            timeout: const Duration(milliseconds: 5000),
            signal: controller.signal));
        expect(stripAnsi(error.message), '''
expect(page).toHaveURL(expected) failed

Expected: "${t.server.EMPTY_PAGE}"
Error: The assertion was aborted: stop it
''');
      }
    });
  });
}
