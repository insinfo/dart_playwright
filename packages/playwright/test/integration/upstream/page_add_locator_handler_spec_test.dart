// Porte de tests/page/page-add-locator-handler.spec.ts.
//
// Os `test.step` do upstream viram um laco com o nome do passo no `reason`
// dos `expect`; os `expect(locator).toX()` sao os `expectLocator` de
// package:playwright_test. O `toHaveScreenshot('screenshot-grid.png')` compara
// com as imagens do upstream, copiadas sem mudanca de
// tests/page/page-add-locator-handler.spec.ts-snapshots.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart'
    show UpdateSnapshots, expectLocator, expectPage;
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-add-locator-handler.spec.ts', (t) {
    String stepName(List<Object> args) =>
        '${args[0]}${args.length > 2 && args[2] == 'capture' ? ' with capture' : ''} '
        '${args[1]} times';

    test('should work', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var beforeCount = 0;
      var afterCount = 0;
      final originalLocator =
          page.getByText('This interstitial covers the button');
      await page.addLocatorHandler(originalLocator, (locatorArgument) async {
        expect(locatorArgument, same(originalLocator));
        ++beforeCount;
        await page.locator('#close').click();
        ++afterCount;
      });

      for (final args in <List<Object>>[
        ['mouseover', 1],
        ['mouseover', 1, 'capture'],
        ['mouseover', 2],
        ['mouseover', 2, 'capture'],
        ['pointerover', 1],
        ['pointerover', 1, 'capture'],
        ['none', 1],
        ['remove', 1],
        ['hide', 1],
      ]) {
        final step = stepName(args);
        await page.locator('#aside').hover();
        beforeCount = 0;
        afterCount = 0;
        await page.evaluate('''args => {
          window.clicked = 0;
          window.setupAnnoyingInterstitial(...args);
        }''', arg: args);
        expect(beforeCount, 0, reason: step);
        expect(afterCount, 0, reason: step);
        await page.locator('#target').click();
        expect(beforeCount, args[1], reason: step);
        expect(afterCount, args[1], reason: step);
        expect(await page.evaluate('window.clicked'), 1, reason: step);
        await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      }
    });

    test('should work with a custom check', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      await page.addLocatorHandler(page.locator('body'), (_) async {
        if (await page
            .getByText('This interstitial covers the button')
            .isVisible()) {
          await page.locator('#close').click();
        }
      }, noWaitAfter: true);

      for (final args in <List<Object>>[
        ['mouseover', 2],
        ['none', 1],
        ['remove', 1],
        ['hide', 1],
      ]) {
        final step = stepName(args);
        await page.locator('#aside').hover();
        await page.evaluate('''args => {
          window.clicked = 0;
          window.setupAnnoyingInterstitial(...args);
        }''', arg: args);
        await page.locator('#target').click();
        expect(await page.evaluate('window.clicked'), 1, reason: step);
        await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      }
    });

    test('should work with locator.hover()', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      await page.addLocatorHandler(
          page.getByText('This interstitial covers the button'), (_) async {
        await page.locator('#close').click();
      });

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.setupAnnoyingInterstitial('pointerover', 1, 'capture');
      }''');
      await page.locator('#target').hover();
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      expect(
          await page.evalOnSelector(
              '#target', 'e => window.getComputedStyle(e).backgroundColor'),
          'rgb(255, 255, 0)');
    });

    test('should not work with force:true', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      await page.addLocatorHandler(
          page.getByText('This interstitial covers the button'), (_) async {
        await page.locator('#close').click();
      });

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.setupAnnoyingInterstitial('none', 1);
      }''');
      await page
          .locator('#target')
          .click(force: true, timeout: const Duration(seconds: 2));
      expect(await page.locator('#interstitial').isVisible(), true);
      expect(await page.evaluate('window.clicked'), isNull);
    });

    test('should throw when handler times out', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      final never = Completer<void>();
      await page.addLocatorHandler(
          page.getByText('This interstitial covers the button'), (_) async {
        ++called;
        // Deliberately timeout.
        await never.future;
      });

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('mouseover', 1);
      }''');
      final error = await errorOf(
          page.locator('#target').click(timeout: const Duration(seconds: 3)));
      expect('$error', contains('Timeout 3000ms exceeded'));

      final error2 = await errorOf(
          page.locator('#target').click(timeout: const Duration(seconds: 3)));
      expect('$error2', contains('Timeout 3000ms exceeded'));

      // Should not enter the same handler while it is still running.
      expect(called, 1);
    });

    test('should work with toBeVisible', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(
          page.getByText('This interstitial covers the button'), (_) async {
        ++called;
        await page.locator('#close').click();
      });

      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('remove', 1);
      }''');
      await expectLocator(page.locator('#target')).toBeVisible();
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      expect(called, 1);
    });

    test('should work with locator.waitFor', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(
          page.getByText('This interstitial covers the button'), (_) async {
        ++called;
        await page.locator('#close').click();
      });

      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('remove', 1);
      }''');
      await page.locator('#target').waitFor();
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      expect(called, 1);
    });

    test('should work with toHaveScreenshot', () async {
      final page = t.page;
      await page.setViewportSize(500, 500);
      await page.goto('${t.server.PREFIX}/grid.html');

      await page.evaluate('''() => {
        const overlay = document.createElement('div');
        document.body.append(overlay);
        overlay.style.position = 'absolute';
        overlay.style.left = '0';
        overlay.style.right = '0';
        overlay.style.top = '0';
        overlay.style.bottom = '0';
        overlay.style.backgroundColor = 'red';

        const closeButton = document.createElement('button');
        overlay.appendChild(closeButton);
        closeButton.textContent = 'close';
        closeButton.addEventListener('click', () => overlay.remove());
      }''');

      await page.addLocatorHandler(page.getByRole('button', name: 'close'),
          (_) async {
        await page.getByRole('button', name: 'close').click();
      });

      await expectPage(page).toHaveScreenshot(
          upstreamSnapshotPath('page-add-locator-handler.spec.ts',
              'screenshot-grid.png', t.browserName),
          updateSnapshots: UpdateSnapshots.none);
    });

    test('should work when owner frame detaches', () async {
      final page = t.page;
      await page.goto(t.server.EMPTY_PAGE);

      await page.evaluate('''() => {
        const iframe = document.createElement('iframe');
        iframe.src = 'data:text/html,<body>hello from iframe</body>';
        document.body.append(iframe);

        const target = document.createElement('button');
        target.textContent = 'Click me';
        target.id = 'target';
        target.addEventListener('click', () => window._clicked = true);
        document.body.appendChild(target);

        const closeButton = document.createElement('button');
        closeButton.textContent = 'close';
        closeButton.id = 'close';
        closeButton.addEventListener('click', () => iframe.remove());
        document.body.appendChild(closeButton);
      }''');

      await page.addLocatorHandler(page.frameLocator('iframe').locator('body'),
          (_) async {
        await page.locator('#close').click();
      });

      await page.locator('#target').click();
      expect(await page.querySelector('iframe'), isNull);
      expect(await page.evaluate('window._clicked'), true);
    });

    test('should work with times: option', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(page.locator('body'), (_) async {
        ++called;
      }, noWaitAfter: true, times: 2);

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('mouseover', 4);
      }''');
      final error = await errorOf(
          page.locator('#target').click(timeout: const Duration(seconds: 3)));
      expect(called, 2);
      expect(await page.evaluate('window.clicked'), 0);
      await expectLocator(page.locator('#interstitial')).toBeVisible();
      expect('$error', contains('Timeout 3000ms exceeded'));
      expect(
          '$error',
          contains('<div>This interstitial covers the button</div> from '
              '<div class="visible" id="interstitial">…</div> subtree '
              'intercepts pointer events'));
    });

    test('should wait for hidden by default', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(page.getByRole('button', name: 'close'),
          (button) async {
        called++;
        await button.click();
      });

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('timeout', 1);
      }''');
      await page.locator('#target').click();
      expect(await page.evaluate('window.clicked'), 1);
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      expect(called, 1);
    });

    test('should wait for hidden by default 2', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(page.getByRole('button', name: 'close'),
          (button) async {
        called++;
      });

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('hide', 1);
      }''');
      final error = await errorOf(
          page.locator('#target').click(timeout: const Duration(seconds: 3)));
      expect(await page.evaluate('window.clicked'), 0);
      expect(await page.locator('#interstitial').isVisible(), true);
      expect(called, 1);
      expect(
          '$error',
          contains('locator handler has finished, waiting for '
              "getByRole('button', { name: 'close' }) to be hidden"));
    });

    test('should work with noWaitAfter', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(page.getByRole('button', name: 'close'),
          (button) async {
        called++;
        if (called == 1) {
          await button.click();
        } else {
          await page
              .locator('#interstitial')
              .waitFor(state: WaitForSelectorState.hidden);
        }
      }, noWaitAfter: true);

      await page.locator('#aside').hover();
      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('timeout', 1);
      }''');
      await page.locator('#target').click();
      expect(await page.evaluate('window.clicked'), 1);
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();
      expect(called, 2);
    });

    test('should removeLocatorHandler', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/handle-locator.html');

      var called = 0;
      await page.addLocatorHandler(page.getByRole('button', name: 'close'),
          (locator) async {
        ++called;
        await locator.click();
      });

      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('hide', 1);
      }''');
      await page.locator('#target').click();
      expect(called, 1);
      expect(await page.evaluate('window.clicked'), 1);
      await expectLocator(page.locator('#interstitial')).not.toBeVisible();

      await page.evaluate('''() => {
        window.clicked = 0;
        window.setupAnnoyingInterstitial('hide', 1);
      }''');
      await page.removeLocatorHandler(page.getByRole('button', name: 'close'));

      final error = await errorOf(
          page.locator('#target').click(timeout: const Duration(seconds: 3)));
      expect(called, 1);
      expect(await page.evaluate('window.clicked'), 0);
      await expectLocator(page.locator('#interstitial')).toBeVisible();
      expect('$error', contains('Timeout 3000ms exceeded'));
    });
  });
}
