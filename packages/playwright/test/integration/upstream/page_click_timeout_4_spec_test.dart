// Porte de tests/page/page-click-timeout-4.spec.ts.
//
// O `__testHookBeforePointerAction` do upstream nao existe em
// `ActionTestHooks`; o teste que o usa fica pulado com o corpo que seria
// escrito se o gancho existisse.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-timeout-4.spec.ts', (t) {
    test('should timeout waiting for stable position', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      final button = (await t.page.querySelector('button'))!;
      await button.evaluate('''button => {
        button.style.transition = 'margin 5s linear 0s';
        button.style.marginLeft = '200px';
      }''');
      // rafraf for Firefox to kick in the animation.
      await rafraf(t.page);
      final error =
          await errorOf(button.click(timeout: const Duration(seconds: 3)));
      expect(
          '$error', contains('elementHandle.click: Timeout 3000ms exceeded.'));
      expect('$error',
          contains('waiting for element to be visible, enabled and stable'));
      expect('$error', contains('element is not stable'));
      expect('$error', contains('retrying click action'));
    });

    test('should click for the second time after first timeout', () async {
      await t.page.goto('${t.server.PREFIX}/input/button.html');
      // Upstream: __testHookBeforePointerAction = () => sleep(1500).
      final error = await errorOf(
          t.page.click('button', timeout: const Duration(milliseconds: 1000)));
      expect('$error', contains('page.click: Timeout 1000ms exceeded.'));

      expect(await t.page.evaluate('result'), 'Was not clicked');
      await t.page.waitForTimeout(const Duration(milliseconds: 2000));
      expect(await t.page.evaluate('result'), 'Was not clicked');

      await t.page.click('button');
      expect(await t.page.evaluate('result'), 'Clicked');
    }, skip: 'API: ActionTestHooks nao tem __testHookBeforePointerAction');

    test(
        'should fail to click the button behind a large header after scrolling around',
        () async {
      await t.page.setViewportSize(500, 240);
      await t.page.setContent('''
    <style>
    * {
      padding: 0;
      margin: 0;
    }
    li {
      height: 80px;
      border: 1px solid black;
    }
    ol {
      padding-top: 160px;
    }
    div.fixed {
      position: fixed;
      z-index: 1001;
      width: 100%;
      background: rgba(255, 0, 0, 0.2);
      height: 2000px;
    }
    </style>

    <div class=fixed></div>

    <ol>
    <li>hi1</li><li>hi2</li><li>hi3</li><li>hi4</li><li>hi5</li><li>hi6</li><li>hi7</li><li>hi8</li>
    <li id=target onclick="window.__clicked = true">hi9</li>
    <li>hi10</li><li>hi11</li><li>hi12</li><li>hi13</li><li id=li14>hi14</li>
    </ol>

    <script>
      window.scrollTops = [];
      window.addEventListener('scroll', () => {
        window.scrollTops.push(window.scrollY);
      });
    </script>
  ''');
      await t.page.evalOnSelector('#li14', 'e => e.scrollIntoView()');
      final error = await errorOf(
          t.page.click('#target', timeout: const Duration(milliseconds: 3500)));
      expect('$error',
          contains('<div class="fixed"></div> intercepts pointer events'));
      expect(await t.page.evaluate("() => window['__clicked']"), isNull);
      final scrollTops =
          await t.page.evaluate("() => window['scrollTops']") as List;
      final distinct = scrollTops.toSet();
      // At least three different scroll positions.
      expect(distinct.length, greaterThan(2));
    });
  });
}
