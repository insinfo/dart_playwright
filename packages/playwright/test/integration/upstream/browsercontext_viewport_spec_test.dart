// Porte de tests/library/browsercontext-viewport.spec.ts.
//
// Os `browserTest` do upstream, que criam o proprio contexto, usam
// `t.browser` direto; o `contextFactory` do upstream e `t.newContext`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('browsercontext-viewport.spec.ts', (t) {
    Page page() => t.page;

    // tests/config/utils.ts#verifyViewport.
    Future<void> verifyViewport(Page page, int width, int height) async {
      expect(page.viewportSize()!.width, width);
      expect(page.viewportSize()!.height, height);
      expect(await page.evaluate('window.innerWidth'), width);
      expect(await page.evaluate('window.innerHeight'), height);
    }

    test('should get the proper default viewport size', () async {
      await verifyViewport(page(), 1280, 720);
    });

    test('should set the proper viewport size', () async {
      await verifyViewport(page(), 1280, 720);
      await page().setViewportSize(345, 456);
      await verifyViewport(page(), 345, 456);
    });

    test('should return correct outerWidth and outerHeight', () async {
      await page().setViewportSize(410, 420);
      final size = await page().evaluate('''() => {
        return {
          innerWidth: window.innerWidth,
          innerHeight: window.innerHeight,
          outerWidth: window.outerWidth,
          outerHeight: window.outerHeight,
        };
      }''') as Map;
      expect(size['innerWidth'], 410);
      expect(size['innerHeight'], 420);
      expect(size['outerWidth'] >= size['innerWidth'], isTrue);
      expect(size['outerHeight'] >= size['innerHeight'], isTrue);
    });

    test('landscape viewport should have width larger than height', () async {
      for (final entry in devices.entries) {
        if (entry.key.contains('landscape') ||
            entry.key.contains('Landscape')) {
          expect(entry.value.viewport.width,
              greaterThan(entry.value.viewport.height));
        }
      }
    });

    Future<bool> matches(String query) async =>
        await page().evaluate('() => matchMedia("$query").matches') as bool;

    test('should emulate device width', () async {
      expect(
          page().viewportSize(), const ViewportSize(width: 1280, height: 720));
      await page().setViewportSize(300, 300);
      expect(await page().evaluate('() => window.screen.width'), 300);
      expect(await matches('(min-device-width: 200px)'), true);
      expect(await matches('(min-device-width: 400px)'), false);
      expect(await matches('(max-device-width: 200px)'), false);
      expect(await matches('(max-device-width: 400px)'), true);
      expect(await matches('(device-width: 600px)'), false);
      expect(await matches('(device-width: 300px)'), true);
      await page().setViewportSize(500, 500);
      expect(await page().evaluate('() => window.screen.width'), 500);
      expect(await matches('(min-device-width: 400px)'), true);
      expect(await matches('(min-device-width: 600px)'), false);
      expect(await matches('(max-device-width: 400px)'), false);
      expect(await matches('(max-device-width: 600px)'), true);
      expect(await matches('(device-width: 200px)'), false);
      expect(await matches('(device-width: 500px)'), true);
    });

    test('should emulate device height', () async {
      expect(
          page().viewportSize(), const ViewportSize(width: 1280, height: 720));
      await page().setViewportSize(300, 300);
      expect(await page().evaluate('() => window.screen.height'), 300);
      expect(await matches('(min-device-height: 200px)'), true);
      expect(await matches('(min-device-height: 400px)'), false);
      expect(await matches('(max-device-height: 200px)'), false);
      expect(await matches('(max-device-height: 400px)'), true);
      expect(await matches('(device-height: 600px)'), false);
      expect(await matches('(device-height: 300px)'), true);
      await page().setViewportSize(500, 500);
      expect(await page().evaluate('() => window.screen.height'), 500);
      expect(await matches('(min-device-height: 400px)'), true);
      expect(await matches('(min-device-height: 600px)'), false);
      expect(await matches('(max-device-height: 400px)'), false);
      expect(await matches('(max-device-height: 600px)'), true);
      expect(await matches('(device-height: 200px)'), false);
      expect(await matches('(device-height: 500px)'), true);
    });

    test('should emulate availWidth and availHeight', () async {
      await page().setViewportSize(500, 600);
      expect(await page().evaluate('() => window.screen.availWidth'), 500);
      expect(await page().evaluate('() => window.screen.availHeight'), 600);
    });

    test('should not have touch by default', () async {
      await page().goto('${t.server.PREFIX}/mobile.html');
      expect(await page().evaluate("() => 'ontouchstart' in window"), false);
    });

    test('should throw on tap if hasTouch is not enabled', () async {
      await page().setContent('<div>a</div>');
      {
        final error = await page()
            .tap('div')
            .then<Object?>((_) => null, onError: (Object e) => e);
        expect(error, isNotNull);
        expect('$error', contains('The page does not support tap'));
      }
      {
        final error = await page()
            .locator('div')
            .tap()
            .then<Object?>((_) => null, onError: (Object e) => e);
        expect(error, isNotNull);
        expect('$error', contains('The page does not support tap'));
      }
    });

    test('should support touch with null viewport', () async {
      final context =
          await t.browser.newContext(viewport: null, hasTouch: true);
      final page = await context.newPage();
      await page.goto('${t.server.PREFIX}/mobile.html');
      expect(await page.evaluate("() => 'ontouchstart' in window"), true);
      await context.close();
    });

    test('should keep touch emulation after screenshot beyond viewport',
        () async {
      // https://github.com/microsoft/playwright/issues/42607
      final context = await t.browser
          .newContext(viewport: (width: 393, height: 727), hasTouch: true);
      final page = await context.newPage();
      await page.goto(t.server.EMPTY_PAGE);
      await page.setContent('<div id="tall" style="height:3000px">tall</div>');
      Future<Object?> probe() => page.evaluate('''() => ({
        ontouchstart: 'ontouchstart' in window,
        maxTouchPoints: navigator.maxTouchPoints,
        coarse: matchMedia('(pointer: coarse)').matches,
      })''');
      final expected = await probe() as Map;
      expect(expected['ontouchstart'], true);
      await page.screenshot(fullPage: true);
      expect(await probe(), expected);
      await page.locator('#tall').screenshot();
      expect(await probe(), expected);
      await page.goto(t.server.EMPTY_PAGE);
      expect(await probe(), expected);
      await context.close();
    });

    test('should set both screen and viewport options', () async {
      final context = await t.browser.newContext(
        screen: (width: 1280, height: 720),
        viewport: (width: 1000, height: 600),
      );
      addTearDown(() => context.close().catchError((Object _) {}));
      final page = await context.newPage();
      final screen =
          await page.evaluate('() => ({ w: screen.width, h: screen.height })');
      expect(screen, {'w': 1280, 'h': 720});
      final inner = await page
          .evaluate('() => ({ w: window.innerWidth, h: window.innerHeight })');
      expect(inner, {'w': 1000, 'h': 600});
    });

    test('should report null viewportSize when given null viewport', () async {
      final context = await t.browser.newContext(viewport: null);
      final page = await context.newPage();
      expect(page.viewportSize(), isNull);
      await context.close();
    });

    test('should drag with high dpi', () async {
      final page = await t.browser.newPage(deviceScaleFactor: 2);
      await page.goto('${t.server.PREFIX}/drag-n-drop.html');
      await page.hover('#source');
      await page.mouse.down();
      await page.hover('#target');
      await page.mouse.up();
      expect(
          await page.evalOnSelector('#target',
              "target => target.contains(document.querySelector('#source'))"),
          true); // could not find source in target
      await page.close();
    });

    test('WebKit Windows headed should have a minimal viewport', () async {},
        skip: 'Not relevant for this browser: headed WebKit on Windows only');

    test(
        'should be able to get correct orientation angle on non-mobile devices',
        () async {
      final context = await t.browser
          .newContext(viewport: (width: 300, height: 400), isMobile: false);
      final page = await context.newPage();
      await page.goto('${t.server.PREFIX}/index.html');
      expect(await page.evaluate('() => window.screen.orientation.angle'), 0);
      await page.setViewportSize(400, 300);
      expect(await page.evaluate('() => window.screen.orientation.angle'), 0);
      await context.close();
    }, skip: t.isWebKit ? 'Desktop webkit dont support orientation API' : null);

    test('should set window.screen.orientation.type for mobile devices',
        () async {
      // https://github.com/microsoft/playwright/issues/31151
      // `devices['iPhone 14']` do upstream; o catalogo do porte e um
      // subconjunto e nao tem esse aparelho, entao os valores vem do
      // deviceDescriptorsSource.json.
      final context = await t.browser.newContext(
        screen: (width: 390, height: 844),
        viewport: (width: 390, height: 664),
        deviceScaleFactor: 3,
        isMobile: true,
        hasTouch: true,
      );
      final page = await context.newPage();
      await page.goto('${t.server.PREFIX}/index.html');
      expect(await page.evaluate('() => window.screen.orientation.type'),
          'portrait-primary');
      await context.close();
    });

    test('rejects deviceScaleFactor and isMobile with null viewport', () async {
      // validateBrowserContextOptions do upstream, sem spec propria.
      await expectLater(
          t.browser.newContext(viewport: null, deviceScaleFactor: 2),
          throwsA(predicate((e) => '$e'.contains(
              '"deviceScaleFactor" option is not supported with null "viewport"'))));
      await expectLater(
          t.browser.newContext(viewport: null, isMobile: true),
          throwsA(predicate((e) => '$e'.contains(
              '"isMobile" option is not supported with null "viewport"'))));
    });
  });
}
