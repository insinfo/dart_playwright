// Porte de tests/page/page-click-scroll.spec.ts.
//
// `Locator.click`/`hover` do porte nao tem a opcao `scroll` do upstream
// (`scroll: 'none'`); os testes que a usam ficam pulados, com o corpo mais
// proximo que compila e a chamada do upstream num comentario.
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-click-scroll.spec.ts', (t) {
    test('should not hit scroll bar', () async {
      await t.page.setContent('''
    <style>
      .categories { width: 180px; display: flex; overflow-x: scroll; }
      button { flex: none; height: 28px; }
    </style>
    <div class="categories">
      <button>One</button>
      <button>Two</button>
      <button>Three</button>
      <button>Story</button>
      <button>More</button>
      <button>Items</button>
      <button>Here</button>
    </div>
    ''');
      await t.page.click('text=Story', timeout: const Duration(seconds: 2));
    });

    test('should scroll into view display:contents', () async {
      await t.page.setContent('''
    <div style="background:red;height:2000px">filler</div>
    <div>
      Example text, and button here:
      <button style="display: contents" onclick="window._clicked=true;">click me</button>
    </div>
  ''');
      await t.page.click('text=click me', timeout: const Duration(seconds: 5));
      expect(await t.page.evaluate('window._clicked'), true);
    });

    test('should scroll into view display:contents with a child', () async {
      await t.page.setContent('''
    <div style="background:red;height:2000px">filler</div>
    Example text, and button here:
    <button style="display: contents" onclick="window._clicked=true;"><div>click me</div></button>
  ''');
      await t.page.click('text=click me', timeout: const Duration(seconds: 5));
      expect(await t.page.evaluate('window._clicked'), true);
    });

    test('should scroll into view display:contents with position', () async {
      await t.page.setContent('''
    <div style="background:red;height:2000px">filler</div>
    <div>
      Example text, and button here:
      <button style="display: contents" onclick="window._clicked=true;">click me</button>
    </div>
  ''');
      await t.page.click('text=click me',
          position: (x: 5, y: 5), timeout: const Duration(seconds: 5));
      expect(await t.page.evaluate('window._clicked'), true);
    },
        skip: t.isChromium
            ? 'fixme no upstream: DOM.getBoxModel does not work for '
                'display:contents'
            : null);

    test('should not crash when force-clicking hidden input', () async {
      await t.page.setContent('<input type=hidden>');
      final error = await errorOf(t.page
          .locator('input')
          .click(force: true, timeout: const Duration(seconds: 2)));
      expect('$error', contains('Element is not visible'));
    });

    test('should scroll into view span element', () async {
      await t.page.setContent('''
    <div id=big style="height: 10000px;"></div>
    <span id=small>foo</span>
  ''');
      await t.page.locator('#small').scrollIntoViewIfNeeded();
      expect(await t.page.evaluate('() => window.scrollY'), greaterThan(9000));
    });

    test('should scroll into view element in iframe', () async {
      await t.page.goto(t.server.EMPTY_PAGE);
      await t.page.setContent('''
    <div id=big style="height: 10000px;"></div>
    <iframe src='${t.server.CROSS_PROCESS_PREFIX}/input/button.html'></iframe>
  ''');
      await t.page
          .frameLocator('iframe')
          .getByRole('button')
          .click(timeout: const Duration(seconds: 5));
    });

    test('should not scroll the page when scroll is "none"', () async {
      await t.page.setContent('''
    <div style="height: 2000px;"></div>
    <button onclick="window._clicked=true">click me</button>
  ''');
      // Upstream: click({ scroll: 'none', timeout: 2000 }).
      final error = await errorOf(
          t.page.locator('button').click(timeout: const Duration(seconds: 2)));
      expect('$error', contains('element is outside of the viewport'));
      expect(await t.page.evaluate('window._clicked'), isNot(true));
      expect(await t.page.evaluate('() => window.scrollY'), 0);
    }, skip: 'API: Locator.click nao tem a opcao scroll');

    test('should click in-viewport element when scroll is "none"', () async {
      await t.page.setContent('''
    <button onclick="window._clicked=true">click me</button>
    <div style="height: 2000px;"></div>
  ''');
      // Upstream: click({ scroll: 'none', timeout: 2000 }).
      await t.page.locator('button').click(timeout: const Duration(seconds: 2));
      expect(await t.page.evaluate('window._clicked'), true);
      expect(await t.page.evaluate('() => window.scrollY'), 0);
    }, skip: 'API: Locator.click nao tem a opcao scroll');

    test('should not scroll nested container when scroll is "none"', () async {
      await t.page.setContent('''
    <div style="height: 100px; width: 100px; overflow-y: scroll;">
      <div style="height: 50px;">A</div>
      <div style="height: 50px;">B</div>
      <button style="height: 50px; width: 100px;" onclick="window._clicked=true">C</button>
    </div>
  ''');
      final button = t.page.locator('button');
      // The button is scrolled out of the nested overflow container.
      // Upstream: click({ scroll: 'none', timeout: 2000 }).
      final error =
          await errorOf(button.click(timeout: const Duration(seconds: 2)));
      expect(error, isNotNull);
      expect(await t.page.evaluate('window._clicked'), isNot(true));
      // Default behavior scrolls the nested container into view and succeeds.
      await button.click(timeout: const Duration(seconds: 2));
      expect(await t.page.evaluate('window._clicked'), true);
    }, skip: 'API: Locator.click nao tem a opcao scroll');

    test('should not scroll on hover when scroll is "none"', () async {
      await t.page.setContent('''
    <div style="height: 2000px;"></div>
    <div onmouseover="window._hovered=true" style="width: 50px; height: 50px;">hover me</div>
  ''');
      // Upstream: hover({ scroll: 'none', timeout: 2000 }).
      final error = await errorOf(t.page
          .locator('div >> text=hover me')
          .hover(timeout: const Duration(seconds: 2)));
      expect('$error', contains('element is outside of the viewport'));
      expect(await t.page.evaluate('window._hovered'), isNot(true));
      expect(await t.page.evaluate('() => window.scrollY'), 0);
    }, skip: 'API: Locator.hover nao tem a opcao scroll');

    test('should scroll instantly on retry when scroll-behavior is smooth',
        () async {
      // The fixed header covers everything but the bottom strip of the viewport.
      // The first attempt centers the button under the header, so the click is
      // retried with a different scroll alignment using the native scrollIntoView().
      await t.page.setContent('''
    <style>
      html { scroll-behavior: smooth; }
      body { margin: 0; }
      .spacer { height: 2000px; }
      #header { position: fixed; top: 0; left: 0; right: 0; height: calc(100vh - 50px); background: rgba(0, 0, 0, 0.1); }
      button { height: 30px; }
    </style>
    <div id="header"></div>
    <div class="spacer"></div>
    <button onclick="window.clicked = true">Target</button>
    <div class="spacer"></div>
    <script>
      window.scrolls = [];
      addEventListener('scroll', () => window.scrolls.push(window.scrollY));
    </script>
  ''');
      await t.page.click('button');
      expect(await t.page.evaluate('window.clicked'), true);
      // Every scroll performed by Playwright should be a single instant jump,
      // and never a smooth animation that fires a scroll event per frame.
      final scrolls = await t.page.evaluate("() => window['scrolls']") as List;
      expect(scrolls.length, lessThanOrEqualTo(2));
    });
  });
}
