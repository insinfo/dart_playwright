// Porte de tests/page/page-transition.spec.ts.
//
// O `page.on('crash')` do upstream e o stream `onCrash`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-transition.spec.ts', (t) {
    Page page() => t.page;

    // https://github.com/microsoft/playwright/issues/42637
    test('should not crash when filter transition completes', () async {
      await page().setContent('''
        <style>
          div { transition: filter 0.1s; }
          .dim { filter: brightness(0.95); }
        </style>
        ${'<div>hello</div>' * 10}
      ''');
      var crashed = false;
      final sub = page().onCrash.listen((_) => crashed = true);
      addTearDown(sub.cancel);
      for (var i = 0; i < 10 && !crashed; i++) {
        await page().evaluate('''async () => {
          const divs = [...document.querySelectorAll('div')];
          const settled = () => Promise.all(divs.map(div => new Promise(f => div.addEventListener('transitionend', f, { once: true }))));
          let promise = settled();
          divs.forEach(div => div.classList.add('dim'));
          await promise;
          promise = settled();
          divs.forEach(div => div.classList.remove('dim'));
          await promise;
        }''').catchError((Object _) => null);
      }
      expect(crashed, false);
    },
        skip: t.isWebKit
            ? 'fixme no upstream: Web process crashes on the compositor '
                'thread when a filter transitions to none'
            : null);
  });
}
