// Ported from upstream tests/page/selectors-frame.spec.ts.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

Future<void> routeIframe(Page page) async {
  await page.route('**/empty.html', (route) {
    route
        .fulfill(
            body: '<iframe src="iframe.html"></iframe>',
            contentType: 'text/html')
        .catchError((_) {});
  });
  await page.route('**/iframe.html', (route) {
    route.fulfill(body: '''
        <html>
          <div>
            <button>Hello iframe</button>
            <iframe src="iframe-2.html"></iframe>
          </div>
          <span>1</span>
          <span>2</span>
        </html>''', contentType: 'text/html').catchError((_) {});
  });
  await page.route('**/iframe-2.html', (route) {
    route
        .fulfill(
            body:
                '<html><button tag="iframe2">Hello nested iframe</button></html>',
            contentType: 'text/html')
        .catchError((_) {});
  });
}

void main() {
  upstreamSpec('selectors-frame.spec.ts', (t) {
    const enter = 'internal:control=enter-frame';

    test('should work for iframe @smoke', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page.locator('iframe >> $enter >> button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello iframe');
      await expectLocator(button).toHaveText('Hello iframe');
      await button.click();
    });

    test('should work for iframe (handle)', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      final button =
          (await body.waitForSelector('iframe >> $enter >> button'))!;
      expect(await button.innerText(), 'Hello iframe');
      expect(await button.textContent(), 'Hello iframe');
      await button.click();
    });

    test('should work for nested iframe', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button =
          page.locator('iframe >> $enter >> iframe >> $enter >> button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello nested iframe');
      await expectLocator(button).toHaveText('Hello nested iframe');
      await button.click();
    });

    test('should work for nested iframe (handle)', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      final button = (await body
          .waitForSelector('iframe >> $enter >> iframe >> $enter >> button'))!;
      expect(await button.innerText(), 'Hello nested iframe');
      expect(await button.textContent(), 'Hello nested iframe');
      await button.click();
    });

    test(r'should work for $ and $$', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final element = await t.$('iframe >> $enter >> button');
      expect(await element!.textContent(), 'Hello iframe');
      final elements = await t.$$('iframe >> $enter >> span');
      expect(elements, hasLength(2));
    });

    test(r'$ should not wait for frame', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      expect(await t.$('iframe >> $enter >> canvas'), isNull);
      final body = (await t.$('body'))!;
      expect(await body.querySelector('iframe >> $enter >> canvas'), isNull);
    });

    test(r'$$ should not wait for frame', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      expect(await t.$$('iframe >> $enter >> canvas'), isEmpty);
      final body = (await t.$('body'))!;
      expect(
          await body.querySelectorAll('iframe >> $enter >> canvas'), isEmpty);
    });

    test(r'$eval should throw for missing frame', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      // Upstream prefixes the API name (`page.$eval: `); the port's errors
      // carry no such prefix.
      final error = await catchError(
          () => t.$eval('iframe >> $enter >> canvas', 'e => 1'));
      expect(messageOf(error),
          contains('Failed to find element matching selector'));
      final body = (await t.$('body'))!;
      final error2 = await catchError(
          () => body.evalOnSelector('iframe >> $enter >> canvas', 'e => 1'));
      expect(messageOf(error2),
          contains('Failed to find element matching selector'));
    });

    test(r'$$eval should not throw for missing frame', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      expect(await t.$$eval('iframe >> $enter >> canvas', 'e => e.length'), 0);
      final body = (await t.$('body'))!;
      expect(
          await body.evalOnSelectorAll(
              'iframe >> $enter >> canvas', 'e => e.length'),
          0);
    });

    test(r'should work for $ and $$ (handle)', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      final element = await body.querySelector('iframe >> $enter >> button');
      expect(await element!.textContent(), 'Hello iframe');
      final elements = await body.querySelectorAll('iframe >> $enter >> span');
      expect(elements, hasLength(2));
    });

    test(r'should work for $eval', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      expect(await t.$eval('iframe >> $enter >> button', 'b => b.nodeName'),
          'BUTTON');
    });

    test(r'should work for $eval (handle)', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      expect(
          await body.evalOnSelector(
              'iframe >> $enter >> button', 'b => b.nodeName'),
          'BUTTON');
    });

    test(r'should work for $$eval', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      expect(
          await t.$$eval(
              'iframe >> $enter >> span', 'ss => ss.map(s => s.textContent)'),
          ['1', '2']);
    });

    test(r'should work for $$eval (handle)', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      expect(
          await body.evalOnSelectorAll(
              'iframe >> $enter >> span', 'ss => ss.map(s => s.textContent)'),
          ['1', '2']);
    });

    test('should not allow dangling enter-frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final button = t.page.locator('iframe >> $enter');
      final error = await catchError(() => button.click());
      expect(messageOf(error), contains('Selector cannot end with'));
      expect(messageOf(error), contains('iframe >> $enter'));
    });

    test('should not allow leading enter-frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final error =
          await catchError(() => t.page.waitForSelector('$enter >> button'));
      expect(messageOf(error), contains('Selector cannot start with'));
    });

    test('should not allow capturing before enter-frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final button = t.page.locator('*css=iframe >> $enter >> div');
      final error = await catchError(() => button.click());
      expect(
          messageOf(error),
          contains(
              'Can not capture the selector before diving into the frame'));
    });

    test('should capture after the enter-frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final div = t.page.locator('iframe >> $enter >> *css=div >> button');
      expect(await div.innerHTML(), contains('<button>'));
    });

    test('should click in lazy iframe', () async {
      final page = t.page;
      await page.route('**/iframe.html', (route) {
        route
            .fulfill(
                body: '<html><button>Hello iframe</button></html>',
                contentType: 'text/html')
            .catchError((_) {});
      });
      await page.goto(t.server.EMPTY_PAGE);
      Timer(const Duration(milliseconds: 500), () {
        page.evaluate('''() => {
      const iframe = document.createElement('iframe');
      document.body.appendChild(iframe);
    }''').catchError((_) {});
        Timer(const Duration(milliseconds: 500), () {
          page
              .evaluate(
                  "() => document.querySelector('iframe').src = 'iframe.html'")
              .catchError((_) {});
        });
      });
      final button = page.locator('iframe >> $enter >> button');
      final results = await Future.wait<Object?>([
        button.click(),
        button.innerText(),
        expectLocator(button).toHaveText('Hello iframe'),
      ]);
      expect(results[1], 'Hello iframe');
    });

    Future<void> reattach(Page page) async {
      await page.locator('iframe').evaluate('e => e.remove()');
      await page.evaluate('''() => {
    const iframe = document.createElement('iframe');
    iframe.src = 'iframe-2.html';
    document.body.appendChild(iframe);
  }''');
    }

    test('waitFor should survive frame reattach', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page.locator(
          'iframe >> $enter >> button:has-text("Hello nested iframe")');
      final promise = button.waitFor();
      await reattach(page);
      await promise;
    });

    test('waitForSelector should survive frame reattach (handle)', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      final promise = body.waitForSelector(
          'iframe >> $enter >> button:has-text("Hello nested iframe")');
      await reattach(page);
      await promise;
    });

    test('waitForSelector should survive iframe navigation (handle)', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final body = (await t.$('body'))!;
      final promise = body.waitForSelector(
          'iframe >> $enter >> button:has-text("Hello nested iframe")');
      unawaited(page
          .locator('iframe')
          .evaluate("e => e.src = 'iframe-2.html'")
          .catchError((_) {}));
      await promise;
    });

    test('click should survive frame reattach', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page.locator(
          'iframe >> $enter >> button:has-text("Hello nested iframe")');
      final promise = button.click();
      await reattach(page);
      await promise;
    });

    test('click should survive iframe navigation', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page.locator(
          'iframe >> $enter >> button:has-text("Hello nested iframe")');
      final promise = button.click();
      unawaited(page
          .locator('iframe')
          .evaluate("e => e.src = 'iframe-2.html'")
          .catchError((_) {}));
      await promise;
    });

    test('click should survive navigation', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto('${t.server.PREFIX}/iframe.html');
      final promise = page.click('button:has-text("Hello nested iframe")');
      await page.waitForTimeout(const Duration(milliseconds: 100));
      await page.goto('${t.server.PREFIX}/iframe-2.html');
      await promise;
    });

    test('should non work for non-frame', () async {
      await routeIframe(t.page);
      await t.page.setContent('<div></div>');
      final button = t.page.locator('div >> $enter >> button');
      final error = await catchError(() => button.waitFor());
      expect(messageOf(error), contains('<div></div>'));
      expect(messageOf(error), contains('<iframe> was expected'));
    });

    const anyFrame = 'internal:control=any-frame';

    test('should match in a descendant frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final div = t.page.locator('$anyFrame >> div');
      await div.waitFor();
      await expectLocator(div).toHaveCount(1);
      expect(await div.innerHTML(), contains('<button>Hello iframe</button>'));
    });

    test('should match in a deeply nested frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final button = t.page.locator('$anyFrame >> button[tag="iframe2"]');
      await button.waitFor();
      await expectLocator(button).toHaveCount(1);
      expect(await button.textContent(), 'Hello nested iframe');
    });

    test('should not match a chain across frames', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      await expectLocator(
              t.page.locator('$anyFrame >> div >> button[tag="iframe2"]'))
          .toHaveCount(0);
      await expectLocator(t.page.locator('$anyFrame >> div >> button'))
          .toHaveText('Hello iframe');
    });

    Future<void> routeTwo(Page page, String b) async {
      await page.route('**/empty.html', (route) {
        route
            .fulfill(
                body:
                    '<iframe src="a.html"></iframe><iframe src="b.html"></iframe>',
                contentType: 'text/html')
            .catchError((_) {});
      });
      await page.route('**/a.html', (route) {
        route
            .fulfill(body: '<div>one</div>', contentType: 'text/html')
            .catchError((_) {});
      });
      await page.route('**/b.html', (route) {
        route.fulfill(body: b, contentType: 'text/html').catchError((_) {});
      });
    }

    test('should match multiple elements', () async {
      await routeTwo(t.page, '<span>two</span><span>three</span>');
      await t.page.goto(t.server.EMPTY_PAGE);
      // The b.html frame may still be loading after goto; poll like a
      // web-first assertion would.
      await expectLocator(t.page.locator('$anyFrame >> span')).toHaveCount(2);
      expect(
          await t.$$eval(
              '$anyFrame >> span', 'els => els.map(e => e.textContent)'),
          ['two', 'three']);
    });

    test('should throw when matching elements in multiple frames', () async {
      final page = t.page;
      await routeTwo(page, '<div>two</div>');
      await page.goto(t.server.EMPTY_PAGE);
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (page.frames().length != 3 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(page.frames(), hasLength(3));
      for (final frame in page.frames()) {
        if (frame != page.mainFrame()) await frame.waitForSelector('div');
      }
      final error =
          await catchError(() => page.locator('$anyFrame >> div').innerHTML());
      expect(messageOf(error),
          contains('frameLocator() matched elements in multiple frames'));
    });

    test('should not allow any-frame in the middle of a selector', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final error = await catchError(
          () => t.page.locator('iframe >> $anyFrame >> div').waitFor());
      expect(messageOf(error),
          contains('"any-frame" is only allowed as the first selector token'));
    });

    test('should allow entering frames from any frame', () async {
      await routeIframe(t.page);
      await t.page.goto(t.server.EMPTY_PAGE);
      final button = t.page.locator(
          '$anyFrame >> iframe[src="iframe-2.html"] >> $enter >> button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello nested iframe');
    });

    test('should not allow any-frame after entering a frame', () async {
      final error = await catchError(() =>
          t.page.locator('iframe >> $enter >> $anyFrame >> button').count());
      expect(messageOf(error),
          contains('"any-frame" is only allowed as the first selector token'));
    });

    test('should not allow dangling enter-frame after any-frame', () async {
      final error = await catchError(
          () => t.page.locator('$anyFrame >> iframe >> $enter').count());
      expect(messageOf(error),
          contains('Selector cannot end with entering frame'));
    });
  });
}
