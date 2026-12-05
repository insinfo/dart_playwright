// Porte de tests/page/expect-to-have-accessible.spec.ts.
//
// Os `expect(locator).toX()` do upstream sao os `expectLocator` de
// package:playwright_test; os `test.describe` viram `group`. As expressoes
// regulares do upstream (`/hello/`, `/first error message./i`) sao `RegExp`
// com as mesmas flags.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectLocator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

const errorMessageText = 'Error message';

void main() {
  pageSpecs('expect-to-have-accessible.spec.ts', (t) {
    test('toHaveAccessibleName', () async {
      final page = t.page;
      await page.setContent('''
    <div role="button" aria-label="Hello"></div>
  ''');
      await expectLocator(page.locator('div')).toHaveAccessibleName('Hello');
      await expectLocator(page.locator('div'))
          .not
          .toHaveAccessibleName('hello');
      await expectLocator(page.locator('div'))
          .toHaveAccessibleName('hello', ignoreCase: true);
      await expectLocator(page.locator('div'))
          .toHaveAccessibleName(RegExp(r'ell\w'));
      await expectLocator(page.locator('div'))
          .not
          .toHaveAccessibleName(RegExp('hello'));
      await expectLocator(page.locator('div'))
          .toHaveAccessibleName(RegExp('hello'), ignoreCase: true);

      await page.setContent('<button>foo&nbsp;bar\nbaz</button>');
      await expectLocator(page.locator('button'))
          .toHaveAccessibleName('foo bar baz');

      await page.setContent('''
    <select>
      <option>&nbsp;HTML</option>
    </select>
  ''');
      await expectLocator(page.locator('option')).toHaveAccessibleName('HTML');
    });

    test('toHaveAccessibleDescription', () async {
      final page = t.page;
      await page.setContent('''
    <div role="button" aria-description="Hello"></div>
  ''');
      await expectLocator(page.locator('div'))
          .toHaveAccessibleDescription('Hello');
      await expectLocator(page.locator('div'))
          .not
          .toHaveAccessibleDescription('hello');
      await expectLocator(page.locator('div'))
          .toHaveAccessibleDescription('hello', ignoreCase: true);
      await expectLocator(page.locator('div'))
          .toHaveAccessibleDescription(RegExp(r'ell\w'));
      await expectLocator(page.locator('div'))
          .not
          .toHaveAccessibleDescription(RegExp('hello'));
      await expectLocator(page.locator('div'))
          .toHaveAccessibleDescription(RegExp('hello'), ignoreCase: true);

      await page.setContent('''
    <div role="button" aria-describedby="desc"></div>
    <span id="desc">foo&nbsp;bar\nbaz</span>
  ''');
      await expectLocator(page.locator('div'))
          .toHaveAccessibleDescription('foo bar baz');
    });

    test('toHaveAccessibleErrorMessage', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input role="textbox" aria-invalid="true" aria-errormessage="error-message" />
      <div id="error-message">Hello</div>
      <div id="irrelevant-error">This should not be considered.</div>
    </form>
  ''');

      final locator = page.locator('input[role="textbox"]');
      await expectLocator(locator).toHaveAccessibleErrorMessage('Hello');
      await expectLocator(locator).not.toHaveAccessibleErrorMessage('hello');
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage('hello', ignoreCase: true);
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage(RegExp(r'ell\w'));
      await expectLocator(locator)
          .not
          .toHaveAccessibleErrorMessage(RegExp('hello'));
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage(RegExp('hello'), ignoreCase: true);
      await expectLocator(locator)
          .not
          .toHaveAccessibleErrorMessage('This should not be considered.');
    });

    test(
        'toHaveAccessibleErrorMessage should handle multiple aria-errormessage '
        'references', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input role="textbox" aria-invalid="true" aria-errormessage="error1 error2" />
      <div id="error1">First error message.</div>
      <div id="error2">Second error message.</div>
      <div id="irrelevant-error">This should not be considered.</div>
    </form>
  ''');

      final locator = page.locator('input[role="textbox"]');

      await expectLocator(locator).toHaveAccessibleErrorMessage(
          'First error message. Second error message.');
      await expectLocator(locator).toHaveAccessibleErrorMessage(
          RegExp('first error message.', caseSensitive: false));
      await expectLocator(locator).toHaveAccessibleErrorMessage(
          RegExp('second error message.', caseSensitive: false));
      await expectLocator(locator).not.toHaveAccessibleErrorMessage(
          RegExp('This should not be considered.', caseSensitive: false));
    });

    group('toHaveAccessibleErrorMessage should handle aria-invalid attribute',
        () {
      Future<Locator> setupPage(Page page, String? ariaInvalidValue) async {
        final ariaInvalidAttr =
            ariaInvalidValue == null ? '' : 'aria-invalid="$ariaInvalidValue"';
        await page.setContent('''
        <form>
          <input id="node" role="textbox" $ariaInvalidAttr aria-errormessage="error-msg" />
          <div id="error-msg">$errorMessageText</div>
        </form>
      ''');
        return page.locator('#node');
      }

      group('evaluated in false', () {
        test('no aria-invalid attribute', () async {
          final locator = await setupPage(t.page, null);
          await expectLocator(locator)
              .not
              .toHaveAccessibleErrorMessage(errorMessageText);
        });
        test('aria-invalid="false"', () async {
          final locator = await setupPage(t.page, 'false');
          await expectLocator(locator)
              .not
              .toHaveAccessibleErrorMessage(errorMessageText);
        });
        test('aria-invalid="" (empty string)', () async {
          final locator = await setupPage(t.page, '');
          await expectLocator(locator)
              .not
              .toHaveAccessibleErrorMessage(errorMessageText);
        });
      });
      group('evaluated in true', () {
        test('aria-invalid="true"', () async {
          final locator = await setupPage(t.page, 'true');
          await expectLocator(locator)
              .toHaveAccessibleErrorMessage(errorMessageText);
        });
        test('aria-invalid="foo" (unrecognized value)', () async {
          final locator = await setupPage(t.page, 'foo');
          await expectLocator(locator)
              .toHaveAccessibleErrorMessage(errorMessageText);
        });
      });
    });

    test(
        'should show error message when validity is false and aria-invalid is '
        'true', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input id="node" role="textbox" type="number" min="1" max="100" aria-invalid="true" aria-errormessage="error-msg" />
      <div id="error-msg">$errorMessageText</div>
    </form>
  ''');
      final locator = page.locator('#node');
      await locator.fill('101');
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage(errorMessageText);
    });

    test(
        'should show error message when validity is true and aria-invalid is '
        'true', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input id="node" role="textbox" type="number" min="1" max="100" aria-invalid="true" aria-errormessage="error-msg" />
      <div id="error-msg">$errorMessageText</div>
    </form>
  ''');
      final locator = page.locator('#node');
      await locator.fill('99');
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage(errorMessageText);
    });

    test(
        'should show error message when validity is false and aria-invalid is '
        'false', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input id="node" role="textbox" type="number" min="1" max="100" aria-invalid="false" aria-errormessage="error-msg" />
      <div id="error-msg">$errorMessageText</div>
    </form>
  ''');
      final locator = page.locator('#node');
      await locator.fill('101');
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage(errorMessageText);
    });

    test(
        'should not show error message when validity is true and aria-invalid '
        'is false', () async {
      final page = t.page;
      await page.setContent('''
    <form>
      <input id="node" role="textbox" type="number" min="1" max="100" aria-invalid="false" aria-errormessage="error-msg" />
      <div id="error-msg">$errorMessageText</div>
    </form>
  ''');
      final locator = page.locator('#node');
      await locator.fill('99');
      await expectLocator(locator)
          .not
          .toHaveAccessibleErrorMessage(errorMessageText);
    });

    test('should show error message for all roles', () async {
      final page = t.page;
      await page.setContent('''
    <label for="file">File input</label>
    <input id="file" aria-invalid="true" aria-errormessage="file-error-id" type="file" />
    <p id="file-error-id" role="alert">File is incorrect</p>
  ''');
      final locator = page.getByLabel('File input');
      await expectLocator(locator)
          .toHaveAccessibleErrorMessage('File is incorrect');
    });

    test('toHaveRole', () async {
      final page = t.page;
      await page.setContent('<div role="button">Button!</div>');
      await expectLocator(page.locator('div')).toHaveRole('button');
      await expectLocator(page.locator('div')).not.toHaveRole('checkbox');
      // O upstream passa uma RegExp por cima do tipo (`@ts-expect-error`) e
      // confere a checagem em tempo de execucao do matcher. Em Dart o tipo
      // `String` do parametro e verificado na chamada dinamica: a RegExp e
      // recusada antes de o matcher rodar, com o TypeError da linguagem.
      try {
        await (expectLocator(page.locator('div')) as dynamic)
            .toHaveRole(RegExp('button|checkbox'));
        fail('Must throw when given a regular expression');
      } on TypeError catch (error) {
        expect('$error', contains('RegExp'));
        expect('$error', contains('String'));
      }
    });
  });
}
