// Ported from upstream tests/page/locator-misc-1.spec.ts.

import 'package:test/test.dart';

import 'page_specs_server.dart';
import 'upstream.dart';

void main() {
  upstreamSpec('locator-misc-1.spec.ts', (t) {
    test('should hover @smoke', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/scrollable.html');
      final button = page.locator('#button-6');
      await button.hover();
      expect(
          await page
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });

    test('should hover when Node is removed', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/scrollable.html');
      await page.evaluate("() => delete window['Node']");
      final button = page.locator('#button-6');
      await button.hover();
      expect(
          await page
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });

    test('should fill input', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/textarea.html');
      final handle = page.locator('input');
      await handle.fill('some value');
      expect(await page.evaluate("() => window['result']"), 'some value');
    });

    test('should fill input when Node is removed', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/textarea.html');
      await page.evaluate("() => delete window['Node']");
      final handle = page.locator('input');
      await handle.fill('some value');
      expect(await page.evaluate("() => window['result']"), 'some value');
    });

    test('should clear input', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/textarea.html');
      final handle = page.locator('input');
      await handle.fill('some value');
      expect(await page.evaluate("() => window['result']"), 'some value');
      await handle.clear();
      expect(await page.evaluate("() => window['result']"), '');
    });

    test('should check the box', () async {
      final page = t.page;
      await page.setContent("<input id='checkbox' type='checkbox'></input>");
      final input = page.locator('input');
      await input.check();
      expect(await page.evaluate('checkbox.checked'), true);
    });

    test('should check the box using setChecked', () async {
      final page = t.page;
      await page.setContent("<input id='checkbox' type='checkbox'></input>");
      final input = page.locator('input');
      await input.setChecked(true);
      expect(await page.evaluate('checkbox.checked'), true);
      await input.setChecked(false);
      expect(await page.evaluate('checkbox.checked'), false);
    });

    test('should uncheck the box', () async {
      final page = t.page;
      await page
          .setContent("<input id='checkbox' type='checkbox' checked></input>");
      final input = page.locator('input');
      await input.uncheck();
      expect(await page.evaluate('checkbox.checked'), false);
    });

    test('should select single option', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/select.html');
      final select = page.locator('select');
      await select.selectOption('blue');
      expect(await page.evaluate("() => window['result'].onInput"), ['blue']);
      expect(await page.evaluate("() => window['result'].onChange"), ['blue']);
    });

    test('should focus and blur a button', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/button.html');
      final button = page.locator('button');
      expect(
          await button.evaluate('button => document.activeElement === button'),
          false);

      var focused = false;
      var blurred = false;
      await page.exposeFunction('focusEvent', (_) => focused = true);
      await page.exposeFunction('blurEvent', (_) => blurred = true);
      await button.evaluate('''button => {
    button.addEventListener('focus', window['focusEvent']);
    button.addEventListener('blur', window['blurEvent']);
  }''');

      await button.focus();
      expect(focused, true);
      expect(blurred, false);
      expect(
          await button.evaluate('button => document.activeElement === button'),
          true);

      await button.blur();
      expect(focused, true);
      expect(blurred, true);
      expect(
          await button.evaluate('button => document.activeElement === button'),
          false);
    });

    test('focus should respect strictness', () async {
      final page = t.page;
      await page.setContent('<div>A</div><div>B</div>');
      final error = await catchError(() => page.locator('div').focus());
      expect(messageOf(error), contains('strict mode violation'));
    });

    test('should dispatch click event via ElementHandles', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/button.html');
      final button = page.locator('button');
      await button.dispatchEvent('click');
      expect(await page.evaluate("() => window['result']"), 'Clicked');
    });

    test('should upload the file', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/fileupload.html');
      final filePath =
          '${PageSpecsServer.assetsDirectory().path}/file-to-upload.txt';
      final input = page.locator('input[type=file]');
      await input.setInputFiles([filePath]);
      // Upstream hands the element handle to page.evaluate; evaluating on the
      // locator reaches the same element.
      expect(
          await input.evaluate('e => e.files[0].name'), 'file-to-upload.txt');
    });
  });
}
