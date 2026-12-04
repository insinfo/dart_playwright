// Porte de tests/page/page-emulate-media.spec.ts.
//
// O `null` do upstream (devolver a caracteristica ao navegador) e a string
// `'no-override'` no porte; deixar o argumento de fora e o `{}` do upstream.
// O matcher `toMatchMedia` e o `_matchMedia` abaixo.

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-emulate-media.spec.ts', (t) {
    Page page() => t.page;

    Future<Object?> matches(String query) => page()
        .evaluate('mediaQuery => matchMedia(mediaQuery).matches', arg: query);

    /// O `expect(page).toMatchMedia(query)` do upstream (e o `.not`).
    Future<void> expectMatchMedia(String query, {bool not = false}) async {
      final pass = await matches(query).catchError((Object _) => false);
      expect(pass, !not,
          reason: not
              ? 'Expected "$query" not to match, but it did'
              : 'Expected "$query" to match, but it did not');
    }

    test('should emulate type @smoke', () async {
      expect(await matches('screen'), true);
      expect(await matches('print'), false);
      await page().emulateMedia(media: 'print');
      expect(await matches('screen'), false);
      expect(await matches('print'), true);
      await page().emulateMedia();
      expect(await matches('screen'), false);
      expect(await matches('print'), true);
      await page().emulateMedia(media: 'no-override');
      expect(await matches('screen'), true);
      expect(await matches('print'), false);
    });

    test('should throw in case of bad media argument', () async {
      final error = await errorOf(page().emulateMedia(media: 'bad'));
      expect('$error',
          contains('media: expected one of (screen|print|no-override)'));
    });

    test('should emulate colorScheme should work @smoke', () async {
      await page().emulateMedia(colorScheme: 'light');
      expect(await matches('(prefers-color-scheme: light)'), true);
      expect(await matches('(prefers-color-scheme: dark)'), false);
      await page().emulateMedia(colorScheme: 'dark');
      expect(await matches('(prefers-color-scheme: dark)'), true);
      expect(await matches('(prefers-color-scheme: light)'), false);
    });

    test('should default to light', () async {
      expect(await matches('(prefers-color-scheme: light)'), true);
      expect(await matches('(prefers-color-scheme: dark)'), false);

      await page().emulateMedia(colorScheme: 'dark');
      expect(await matches('(prefers-color-scheme: dark)'), true);
      expect(await matches('(prefers-color-scheme: light)'), false);

      await page().emulateMedia(colorScheme: 'no-override');
      expect(await matches('(prefers-color-scheme: dark)'), false);
      expect(await matches('(prefers-color-scheme: light)'), true);
    });

    test('should throw in case of bad colorScheme argument', () async {
      final error = await errorOf(page().emulateMedia(colorScheme: 'bad'));
      expect(
          '$error',
          contains('colorScheme: expected one of '
              '(dark|light|no-preference|no-override)'));
    });

    test('should work during navigation', () async {
      await page().emulateMedia(colorScheme: 'light');
      final navigated = page().goto(t.server.EMPTY_PAGE);
      for (var i = 0; i < 9; i++) {
        await Future.wait([
          page().emulateMedia(colorScheme: ['dark', 'light'][i & 1]),
          Future<void>.delayed(const Duration(milliseconds: 1)),
        ]);
      }
      await navigated;
      expect(await matches('(prefers-color-scheme: dark)'), true);
    });

    test('should change the actual colors in css', () async {
      await page().setContent('''
        <style>
          @media (prefers-color-scheme: dark) {
            div {
              background: black;
              color: white;
            }
          }
          @media (prefers-color-scheme: light) {
            div {
              background: white;
              color: black;
            }
          }

        </style>
        <div>Hello</div>
      ''');
      Future<dynamic> getBackgroundColor() => page().evalOnSelector(
          'div', '(div) => window.getComputedStyle(div).backgroundColor');

      await page().emulateMedia(colorScheme: 'light');
      expect(await getBackgroundColor(), 'rgb(255, 255, 255)');

      await page().emulateMedia(colorScheme: 'dark');
      expect(await getBackgroundColor(), 'rgb(0, 0, 0)');

      await page().emulateMedia(colorScheme: 'light');
      expect(await getBackgroundColor(), 'rgb(255, 255, 255)');
    });

    test('should emulate reduced motion', () async {
      expect(await matches('(prefers-reduced-motion: no-preference)'), true);
      await page().emulateMedia(reducedMotion: 'reduce');
      expect(await matches('(prefers-reduced-motion: reduce)'), true);
      expect(await matches('(prefers-reduced-motion: no-preference)'), false);
      await page().emulateMedia(reducedMotion: 'no-preference');
      expect(await matches('(prefers-reduced-motion: reduce)'), false);
      expect(await matches('(prefers-reduced-motion: no-preference)'), true);
      await page().emulateMedia(reducedMotion: 'no-override');
    });

    test('should keep reduced motion and color emulation after reload',
        () async {
      // https://github.com/microsoft/playwright/issues/31328

      // Pre-conditions
      expect(await matches('(prefers-reduced-motion: reduce)'), false);
      expect(await matches('(forced-colors: active)'), false);

      // Emulation
      await page()
          .emulateMedia(forcedColors: 'active', reducedMotion: 'reduce');
      expect(await matches('(prefers-reduced-motion: reduce)'), true);
      expect(await matches('(forced-colors: active)'), true);

      // Force CanonicalBrowsingContext replacement in Firefox.
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        res.headers.set('content-type', 'text/html');
        // Note: without 'onload', Firefox sometimes does not fire the load
        // event over the protocol. The reason is unclear.
        res.write('''
          <div>Hello there!</div>
          <script>window.onload = () => console.log('onload')</script>
        ''');
        await res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);

      expect(await matches('(prefers-reduced-motion: reduce)'), true);
      expect(await matches('(forced-colors: active)'), true);
    });

    test('should emulate forcedColors ', () async {
      expect(await matches('(forced-colors: none)'), true);
      await page().emulateMedia(forcedColors: 'none');
      expect(await matches('(forced-colors: none)'), true);
      expect(await matches('(forced-colors: active)'), false);
      await page().emulateMedia(forcedColors: 'active');
      expect(await matches('(forced-colors: none)'), false);
      expect(await matches('(forced-colors: active)'), true);
      await page().emulateMedia(forcedColors: 'no-override');
      expect(await matches('(forced-colors: none)'), true);
    });

    test('should emulate contrast ', () async {
      await expectMatchMedia('(prefers-contrast: no-preference)');
      await page().emulateMedia(contrast: 'no-preference');
      await expectMatchMedia('(prefers-contrast: no-preference)');
      await expectMatchMedia('(prefers-contrast: more)', not: true);
      await page().emulateMedia(contrast: 'more');
      await expectMatchMedia('(prefers-contrast: no-preference)', not: true);
      await expectMatchMedia('(prefers-contrast: more)');
      await page().emulateMedia(contrast: 'no-override');
      await expectMatchMedia('(prefers-contrast: no-preference)');
    });

    test('should report hover and fine pointer for desktop', () async {
      await expectMatchMedia('(hover: hover)');
      await expectMatchMedia('(pointer: fine)');
    });
  });
}
