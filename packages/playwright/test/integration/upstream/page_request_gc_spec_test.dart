// Porte de tests/page/page-request-gc.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-request-gc.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().evaluate('''() => {
        globalThis.objectToDestroy = { hello: 'world' };
        globalThis.weakRef = new WeakRef(globalThis.objectToDestroy);
      }''');

      await page().requestGC();
      expect(await page().evaluate('() => globalThis.weakRef.deref()'),
          {'hello': 'world'});

      await page().requestGC();
      expect(await page().evaluate('() => globalThis.weakRef.deref()'),
          {'hello': 'world'});

      await page().evaluate('() => globalThis.objectToDestroy = null');
      await page().requestGC();
      expect(await page().evaluate('() => globalThis.weakRef.deref()'), isNull);
    });

    test(
        'should collect element retained by locator hit-target interceptor after detach',
        () async {
      await page().setContent('<button id="btn">click me</button>');
      await page().locator('#btn').click();
      await page().evaluate('''() => {
        globalThis.weakRef = new WeakRef(document.getElementById('btn'));
        document.getElementById('btn').remove();
      }''');
      await page().requestGC();
      expect(await page().evaluate('() => globalThis.weakRef.deref()'), isNull);
    },
        skip: t.isFirefox
            ? 'fixme no upstream: Firefox hit-target interceptor does not '
                'release its element reference on detach'
            : t.isChromium
                ? 'fixme no upstream: Chromium retains a native reference to '
                    'the last hit-tested element (#41575)'
                : null);
  });
}
