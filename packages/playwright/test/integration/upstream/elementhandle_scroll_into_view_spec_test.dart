// Porte de tests/page/elementhandle-scroll-into-view.spec.ts.
//
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-scroll-into-view.spec.ts', (t) {
    Future<void> testWaiting(Page page, String after) async {
      final div = (await page.querySelector('div'))!;
      var done = false;
      final promise = div.scrollIntoViewIfNeeded().then((_) => done = true);
      await page.waitForTimeout(const Duration(seconds: 1));
      expect(done, false);
      await div.evaluate(after);
      await promise;
      expect(done, true);
    }

    test('should work @smoke', () async {
      await t.page.goto('${t.server.PREFIX}/offscreenbuttons.html');
      for (var i = 0; i < 11; ++i) {
        final button = (await t.page.querySelector('#btn$i'))!;
        final before = await button.evaluate('''button => {
          return button.getBoundingClientRect().right - window.innerWidth;
        }''');
        expect(before, 10 * i);
        await button.scrollIntoViewIfNeeded();
        final after = await button.evaluate('''button => {
          return button.getBoundingClientRect().right - window.innerWidth;
        }''');
        expect((after as num) <= 0, true);
        await t.page.evaluate('() => window.scrollTo(0, 0)');
      }
    },
        skip: t.isFirefox
            ? 'Firefox neste ambiente reverte window.scrollTo(0, 0) de forma '
                'assincrona (como em locator_misc_2_spec_test.dart); o loop do '
                'teste corre contra essa reversao'
            : null);

    test('should throw for detached element', () async {
      await t.page.setContent('<div>Hello</div>');
      final div = (await t.page.querySelector('div'))!;
      await div.evaluate('div => div.remove()');
      final error = await errorOf(div.scrollIntoViewIfNeeded());
      expect('$error', contains('Element is not attached to the DOM'));
    });

    test('should wait for display:none to become visible', () async {
      await t.page.setContent('<div style="display:none">Hello</div>');
      await testWaiting(t.page, "div => div.style.display = 'block'");
    });

    test('should scroll display:contents into view', () async {
      await t.page.setContent('''
    <style>
      html, body { margin: 0; padding: 0; width: 100%; height: 100%; }
      ::-webkit-scrollbar { display: none; }
      * { scrollbar-width: none; }
    </style>
    <div id=container style="width:200px;height:200px;overflow:scroll;border:1px solid black;">
      <div style="margin-top:500px;background:red;">
        <div style="height:50px;width:100px;background:cyan;">
          <div id=target style="display:contents">Hello</div>
        </div>
      <div>
    </div>
  ''');
      final div = (await t.page.querySelector('#target'))!;
      await div.scrollIntoViewIfNeeded();
      final scrollTop =
          await t.page.evalOnSelector('#container', 'e => e.scrollTop') as num;
      // On Android the value is not exact due to various scale conversions.
      expect((scrollTop - 350).abs(), lessThan(1));
    });

    test('should work for visibility:hidden element', () async {
      await t.page.setContent('<div style="visibility:hidden">Hello</div>');
      final div = (await t.page.querySelector('div'))!;
      await div.scrollIntoViewIfNeeded();
    });

    test('should work for zero-sized element', () async {
      await t.page.setContent('<div style="height:0">Hello</div>');
      final div = (await t.page.querySelector('div'))!;
      await div.scrollIntoViewIfNeeded();
    });

    test('should wait for nested display:none to become visible', () async {
      await t.page
          .setContent('<span style="display:none"><div>Hello</div></span>');
      await testWaiting(
          t.page, "div => div.parentElement.style.display = 'block'");
    });

    test('should wait for element to stop moving', () async {
      await t.page.setContent('''
    <style>
      @keyframes move {
        from { margin-left: 0; }
        to { margin-left: 200px; }
      }
      div.animated {
        animation: 2s linear 0s infinite alternate move;
      }
    </style>
    <div class=animated>moving</div>
    ''');
      await testWaiting(t.page, "div => div.classList.remove('animated')");
    });

    test('should timeout waiting for visible', () async {
      await t.page.setContent('<div style="display:none">Hello</div>');
      final div = (await t.page.querySelector('div'))!;
      final error = await errorOf(
          div.scrollIntoViewIfNeeded(timeout: const Duration(seconds: 3)));
      expect('$error', contains('element is not visible'));
      expect('$error', contains('retrying scroll into view action'));
    });
  });
}
