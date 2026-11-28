// Ported from upstream tests/page/locator-frame.spec.ts.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

Future<void> routeIframe(Page page) async {
  await page.route('**/empty.html', (route) {
    route
        .fulfill(
            body: '<iframe src="iframe.html" name="frame1"></iframe>',
            contentType: 'text/html')
        .catchError((_) {});
  });
  await page.route('**/iframe.html', (route) {
    route.fulfill(body: '''
        <html>
          <div>
            <button data-testid="buttonId">Hello iframe</button>
            <iframe src="iframe-2.html"></iframe>
          </div>
          <span>1</span>
          <span>2</span>
          <label for=target>Name</label><input id=target type=text placeholder=Placeholder title=Title alt=Alternative>
        </html>''', contentType: 'text/html').catchError((_) {});
  });
  await page.route('**/iframe-2.html', (route) {
    route
        .fulfill(
            body: '<html><button>Hello nested iframe</button></html>',
            contentType: 'text/html')
        .catchError((_) {});
  });
}

Future<void> routeAmbiguous(Page page) async {
  await page.route('**/empty.html', (route) {
    route.fulfill(
        body: '''<iframe src="iframe-1.html"></iframe>
             <iframe src="iframe-2.html"></iframe>
             <iframe src="iframe-3.html"></iframe>''',
        contentType: 'text/html').catchError((_) {});
  });
  await page.route('**/iframe-*', (route) {
    final path = Uri.parse(route.request().url()).path.substring(1);
    route
        .fulfill(
            body: '<html><button>Hello from $path</button></html>',
            contentType: 'text/html')
        .catchError((_) {});
  });
}

void main() {
  upstreamSpec('locator-frame.spec.ts', (t) {
    test('should work for iframe @smoke', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page.frameLocator('iframe').locator('button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello iframe');
      await expectLocator(button).toHaveText('Hello iframe');
      await button.click();
    });

    test('should work for nested iframe', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button =
          page.frameLocator('iframe').frameLocator('iframe').locator('button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello nested iframe');
      await expectLocator(button).toHaveText('Hello nested iframe');
      await button.click();
    });

    test(r'should work for $ and $$', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final locator = page.frameLocator('iframe').locator('button');
      await expectLocator(locator).toHaveText('Hello iframe');
      final spans = page.frameLocator('iframe').locator('span');
      await expectLocator(spans).toHaveCount(2);
    });

    test('should wait for frame', () async {
      final page = t.page;
      await page.goto(t.server.EMPTY_PAGE);
      final error = await catchError(() => page
          .locator('body')
          .frameLocator('iframe')
          .locator('span')
          .click(timeout: const Duration(seconds: 1)));
      expect(
          messageOf(error),
          contains(
              "waiting for locator('body').locator('iframe').contentFrame()"));
    });

    test('should wait for frame 2', () async {
      final page = t.page;
      await routeIframe(page);
      Timer(const Duration(milliseconds: 300),
          () => page.goto(t.server.EMPTY_PAGE).catchError((_) {}));
      await page.frameLocator('iframe').locator('button').click();
    });

    test('should wait for frame to go', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      Timer(
          const Duration(milliseconds: 300),
          () =>
              t.evalOnSelector('iframe', 'e => e.remove()').catchError((_) {}));
      await expectLocator(page.frameLocator('iframe').locator('button'))
          .toBeHidden();
    });

    test('should not wait for frame', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      await expectLocator(t.page.frameLocator('iframe').locator('span'))
          .toBeHidden();
    });

    test('should not wait for frame 2', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      await expectLocator(t.page.frameLocator('iframe').locator('span'))
          .not
          .toBeVisible();
    });

    test('should not wait for frame 3', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      await expectLocator(t.page.frameLocator('iframe').locator('span'))
          .toHaveCount(0);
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

      final button = page.frameLocator('iframe').locator('button');
      final results = await Future.wait<Object?>([
        button.click(),
        button.innerText(),
        expectLocator(button).toHaveText('Hello iframe'),
      ]);
      expect(results[1], 'Hello iframe');
    });

    test('waitFor should survive frame reattach', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page
          .frameLocator('iframe')
          .locator('button:has-text("Hello nested iframe")');
      final promise = button.waitFor();
      await page.locator('iframe').evaluate('e => e.remove()');
      await page.evaluate('''() => {
    const iframe = document.createElement('iframe');
    iframe.src = 'iframe-2.html';
    document.body.appendChild(iframe);
  }''');
      await promise;
    });

    test('click should survive frame reattach', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page
          .frameLocator('iframe')
          .locator('button:has-text("Hello nested iframe")');
      final promise = button.click();
      await page.locator('iframe').evaluate('e => e.remove()');
      await page.evaluate('''() => {
    const iframe = document.createElement('iframe');
    iframe.src = 'iframe-2.html';
    document.body.appendChild(iframe);
  }''');
      await promise;
    });

    test('click should survive iframe navigation', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button = page
          .frameLocator('iframe')
          .locator('button:has-text("Hello nested iframe")');
      final promise = button.click();
      unawaited(page
          .locator('iframe')
          .evaluate("e => e.src = 'iframe-2.html'")
          .catchError((_) {}));
      await promise;
    });

    test('should non work for non-frame', () async {
      final page = t.page;
      await routeIframe(page);
      await page.setContent('<div></div>');
      final button = page.frameLocator('div').locator('button');
      final error = await catchError(() => button.waitFor());
      expect(messageOf(error), contains('<div></div>'));
      expect(messageOf(error), contains('<iframe> was expected'));
    });

    test('locator.frameLocator should work for iframe', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button =
          page.locator('body').frameLocator('iframe').locator('button');
      await button.waitFor();
      expect(await button.innerText(), 'Hello iframe');
      await expectLocator(button).toHaveText('Hello iframe');
      await button.click();
    });

    test('locator.frameLocator should throw on ambiguity', () async {
      final page = t.page;
      await routeAmbiguous(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button =
          page.locator('body').frameLocator('iframe').locator('button');
      final error = await catchError(() => button.waitFor());
      expect(
          messageOf(error),
          contains(
              "Error: strict mode violation: locator('body').locator('iframe') resolved to 3 elements"));
    });

    test('locator.frameLocator should not throw on first/last/nth', () async {
      final page = t.page;
      await routeAmbiguous(page);
      await page.goto(t.server.EMPTY_PAGE);
      final button1 =
          page.locator('body').frameLocator('iframe').first.locator('button');
      await expectLocator(button1).toHaveText('Hello from iframe-1.html');
      final button2 =
          page.locator('body').frameLocator('iframe').nth(1).locator('button');
      await expectLocator(button2).toHaveText('Hello from iframe-2.html');
      final button3 =
          page.locator('body').frameLocator('iframe').last.locator('button');
      await expectLocator(button3).toHaveText('Hello from iframe-3.html');
    });

    test('getBy coverage', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final frame = page.frameLocator('iframe');
      await expectLocator(frame.getByRole('button')).toHaveText('Hello iframe');
      await expectLocator(frame.getByText('Hello')).toHaveText('Hello iframe');
      await expectLocator(frame.getByTestId('buttonId'))
          .toHaveText('Hello iframe');
      await expectLocator(frame.getByLabel('Name')).toHaveValue('');
      await expectLocator(frame.getByPlaceholder('Placeholder'))
          .toHaveValue('');
      await expectLocator(frame.getByAltText('Alternative')).toHaveValue('');
      await expectLocator(frame.getByTitle('Title')).toHaveValue('');
    });

    test('wait for hidden should succeed when frame is not in dom', () async {
      final page = t.page;
      await page.goto('about:blank');
      final button = page.frameLocator('iframe1').locator('button');
      expect(await button.isHidden(), isTrue);
      await button.waitFor(
          state: WaitForSelectorState.hidden,
          timeout: const Duration(seconds: 1));
      await button.waitFor(
          state: WaitForSelectorState.detached,
          timeout: const Duration(seconds: 1));
      final error = await catchError(() => button.waitFor(
          state: WaitForSelectorState.attached,
          timeout: const Duration(seconds: 1)));
      expect(messageOf(error), contains('Timeout 1000ms exceeded'));
    });

    test('should work with COEP/COOP/CORP isolated iframe', () async {
      final page = t.page;
      const headers = {
        'cross-origin-embedder-policy': 'require-corp',
        'cross-origin-opener-policy': 'same-origin',
        'cross-origin-resource-policy': 'cross-origin',
      };
      await page.route('**/empty.html', (route) {
        route.fulfill(
            body:
                '<iframe src="https://${t.server.CROSS_PROCESS_PREFIX}/btn.html" allow="cross-origin-isolated; fullscreen" sandbox="allow-same-origin allow-scripts allow-popups" ></iframe>',
            contentType: 'text/html',
            headers: headers);
      });
      await page.route('**/btn.html', (route) {
        route.fulfill(
            body:
                '<button onclick="window.__clicked=true">Click target</button>',
            contentType: 'text/html',
            headers: headers);
      });
      await page.goto(t.server.EMPTY_PAGE);
      await page.frameLocator('iframe').getByRole('button').click();
      expect(
          await page.frames()[1].evaluate("() => window['__clicked']"), true);
    },
        skip: t.isFirefox
            ? 'fixme upstream: firefox'
            : t.isChromium
                ? 'limitacao do port: iframe fora do processo (OOPIF) nao e modelado no Chromium'
                : null);

    test('locator.contentFrame should work', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final locator = page.locator('iframe');
      final frameLocator = locator.contentFrame();
      final button = frameLocator.locator('button');
      expect(await button.innerText(), 'Hello iframe');
      await expectLocator(button).toHaveText('Hello iframe');
      await button.click();
    });

    test('frameLocator.owner should work', () async {
      final page = t.page;
      await routeIframe(page);
      await page.goto(t.server.EMPTY_PAGE);
      final frameLocator = page.frameLocator('iframe');
      final locator = frameLocator.owner;
      await expectLocator(locator).toBeVisible();
      expect(await locator.getAttribute('name'), 'frame1');
    });
  });
}
