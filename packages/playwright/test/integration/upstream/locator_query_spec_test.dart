// Ported from upstream tests/page/locator-query.spec.ts.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('locator-query.spec.ts', (t) {
    test('should respect first() and last() @smoke', () async {
      final page = t.page;
      await page.setContent('''
  <section>
    <div><p>A</p></div>
    <div><p>A</p><p>A</p></div>
    <div><p>A</p><p>A</p><p>A</p></div>
  </section>''');
      expect(await page.locator('div >> p').count(), 6);
      expect(await page.locator('div').locator('p').count(), 6);
      expect(await page.locator('div').first.locator('p').count(), 1);
      expect(await page.locator('div').last.locator('p').count(), 3);
    });

    test('should respect nth()', () async {
      final page = t.page;
      await page.setContent('''
  <section>
    <div><p>A</p></div>
    <div><p>A</p><p>A</p></div>
    <div><p>A</p><p>A</p><p>A</p></div>
  </section>''');
      expect(await page.locator('div >> p').nth(0).count(), 1);
      expect(await page.locator('div').nth(1).locator('p').count(), 2);
      expect(await page.locator('div').nth(2).locator('p').count(), 3);
    });

    test('should throw on capture w/ nth()', () async {
      final page = t.page;
      await page.setContent('<section><div><p>A</p></div></section>');
      final e =
          await catchError(() => page.locator('*css=div >> p').nth(1).click());
      expect(messageOf(e), contains("Can't query n-th element"));
    });

    test('should throw on due to strictness', () async {
      final page = t.page;
      await page.setContent('<div>A</div><div>B</div>');
      final e = await catchError(() => page.locator('div').isVisible());
      expect(messageOf(e), contains('strict mode violation'));
    });

    test('should throw on due to strictness 2', () async {
      final page = t.page;
      await page.setContent(
          '<select><option>One</option><option>Two</option></select>');
      final e =
          await catchError(() => page.locator('option').evaluate('e => {}'));
      expect(messageOf(e), contains('strict mode violation'));
    });

    test('should filter by text', () async {
      final page = t.page;
      await page.setContent('<div>Foobar</div><div>Bar</div>');
      await expectLocator(page.locator('div', hasText: 'Foo'))
          .toHaveText('Foobar');
    });

    test('should filter by text 2', () async {
      final page = t.page;
      await page.setContent('<div>foo <span>hello world</span> bar</div>');
      await expectLocator(page.locator('div', hasText: 'hello world'))
          .toHaveText('foo hello world bar');
    });

    test('should filter by regex', () async {
      final page = t.page;
      await page.setContent('<div>Foobar</div><div>Bar</div>');
      await expectLocator(page.locator('div', hasText: RegExp('Foo.*')))
          .toHaveText('Foobar');
    });

    test('should filter by text with quotes', () async {
      final page = t.page;
      await page.setContent('<div>Hello "world"</div><div>Hello world</div>');
      await expectLocator(page.locator('div', hasText: 'Hello "world"'))
          .toHaveText('Hello "world"');
    });

    test('should filter by regex with quotes', () async {
      final page = t.page;
      await page.setContent('<div>Hello "world"</div><div>Hello world</div>');
      await expectLocator(page.locator('div', hasText: RegExp('Hello "world"')))
          .toHaveText('Hello "world"');
    });

    test('should filter by regex with a single quote', () async {
      final page = t.page;
      RegExp i(String source) => RegExp(source, caseSensitive: false);
      Future<void> both(RegExp re, {bool visible = true}) async {
        final byText = page.locator('button', hasText: re);
        final byRole = page.getByRole('button', name: re);
        if (visible) {
          await expectLocator(byText.locator('span')).toHaveText('hello');
          await expectLocator(byRole.locator('span')).toHaveText('hello');
        } else {
          await expectLocator(byText).not.toBeVisible();
          await expectLocator(byRole).not.toBeVisible();
        }
      }

      await page.setContent("<button>let's let's<span>hello</span></button>");
      await both(i("let's"));
      await both(i(r"let\'s"));
      await both(i("'s"));
      await both(i(r"\'s"));
      await both(i("let['abc]s"));
      await both(i(r"let\\'s"), visible: false);
      await both(i(r"let's let\'s"));
      await both(i(r"let\'s let's"));

      await page
          .setContent(r"<button>let\'s let\'s<span>hello</span></button>");
      await both(i(r"let\'s"), visible: false);
      await both(i(r"let\\'s"));
      await both(i(r"let\\\'s"));
      await both(i(r"let\\'s let\\\'s"));
      await both(i(r"let\\\'s let\\'s"));

      await page.setContent("<button>let's hello</button>");
      final iu = RegExp("let's", caseSensitive: false, unicode: true);
      await expectLocator(page.locator('button', hasText: iu))
          .toHaveText("let's hello");
      await expectLocator(page.getByRole('button', name: iu))
          .toHaveText("let's hello");
    });

    test('should filter by regex and regexp flags', () async {
      final page = t.page;
      await page.setContent('<div>Hello "world"</div><div>Hello world</div>');
      await expectLocator(page.locator('div',
              hasText: RegExp('hElLo "world"', caseSensitive: false)))
          .toHaveText('Hello "world"');
    });

    test('should filter by case-insensitive regex in a child', () async {
      final page = t.page;
      await page.setContent('<div class="test"><h5>Title Text</h5></div>');
      await expectLocator(page.locator('div',
              hasText: RegExp(r'^title text$', caseSensitive: false)))
          .toHaveText('Title Text');
    });

    test('should filter by case-insensitive regex in multiple children',
        () async {
      final page = t.page;
      await page.setContent(
          '<div class="test"><h5>Title</h5> <h2><i>Text</i></h2></div>');
      await expectLocator(page.locator('div',
              hasText: RegExp(r'^title text$', caseSensitive: false)))
          .toHaveClass('test');
    });

    test('should filter by regex with special symbols', () async {
      final page = t.page;
      await page.setContent(
          r'<div class="test"><h5>First/"and"</h5><h2><i>Second\</i></h2></div>');
      await expectLocator(page.locator('div',
              hasText: RegExp(r'^first\/".*"second\\$',
                  caseSensitive: false, dotAll: true)))
          .toHaveClass('test');
    });

    test('should support has:locator', () async {
      final page = t.page;
      await page.setContent(
          '<div><span>hello</span></div><div><span>world</span></div>');
      await expectLocator(page.locator('div', has: page.locator('text=world')))
          .toHaveCount(1);
      expect(
          await page
              .locator('div', has: page.locator('text=world'))
              .evaluate('e => e.outerHTML'),
          '<div><span>world</span></div>');
      await expectLocator(
              page.locator('div', has: page.locator('text="hello"')))
          .toHaveCount(1);
      expect(
          await page
              .locator('div', has: page.locator('text="hello"'))
              .evaluate('e => e.outerHTML'),
          '<div><span>hello</span></div>');
      await expectLocator(
              page.locator('div', has: page.locator('xpath=./span')))
          .toHaveCount(2);
      await expectLocator(page.locator('div', has: page.locator('span')))
          .toHaveCount(2);
      await expectLocator(
              page.locator('div', has: page.locator('span', hasText: 'wor')))
          .toHaveCount(1);
      expect(
          await page
              .locator('div', has: page.locator('span', hasText: 'wor'))
              .evaluate('e => e.outerHTML'),
          '<div><span>world</span></div>');
      await expectLocator(
              page.locator('div', has: page.locator('span'), hasText: 'wor'))
          .toHaveCount(1);
    });

    test('should support locator.filter', () async {
      final page = t.page;
      await page.setContent(
          '<section><div><span>hello</span></div><div><span>world</span></div></section>');
      await expectLocator(page.locator('div').filter(hasText: 'hello'))
          .toHaveCount(1);
      await expectLocator(
              page.locator('div', hasText: 'hello').filter(hasText: 'hello'))
          .toHaveCount(1);
      await expectLocator(
              page.locator('div', hasText: 'hello').filter(hasText: 'world'))
          .toHaveCount(0);
      await expectLocator(page
              .locator('section', hasText: 'hello')
              .filter(hasText: 'world'))
          .toHaveCount(1);
      await expectLocator(
              page.locator('div').filter(hasText: 'hello').locator('span'))
          .toHaveCount(1);
      await expectLocator(page
              .locator('div')
              .filter(has: page.locator('span', hasText: 'world')))
          .toHaveCount(1);
      await expectLocator(page.locator('div').filter(has: page.locator('span')))
          .toHaveCount(2);
      await expectLocator(page
              .locator('div')
              .filter(has: page.locator('span'), hasText: 'world'))
          .toHaveCount(1);
      await expectLocator(page
              .locator('div')
              .filter(hasNot: page.locator('span', hasText: 'world')))
          .toHaveCount(1);
      await expectLocator(
              page.locator('div').filter(hasNot: page.locator('section')))
          .toHaveCount(2);
      await expectLocator(
              page.locator('div').filter(hasNot: page.locator('span')))
          .toHaveCount(0);
      await expectLocator(page.locator('div').filter(hasNotText: 'hello'))
          .toHaveCount(1);
      await expectLocator(page.locator('div').filter(hasNotText: 'foo'))
          .toHaveCount(2);
    });

    test('should support locator.and', () async {
      final page = t.page;
      await page.setContent('''
    <div data-testid=foo>hello</div><div data-testid=bar>world</div>
    <span data-testid=foo>hello2</span><span data-testid=bar>world2</span>
  ''');
      await expectLocator(page.locator('div').and(page.locator('div')))
          .toHaveCount(2);
      await expectLocator(page.locator('div').and(page.getByTestId('foo')))
          .toHaveText(['hello']);
      await expectLocator(page.locator('div').and(page.getByTestId('bar')))
          .toHaveText(['world']);
      await expectLocator(page.getByTestId('foo').and(page.locator('div')))
          .toHaveText(['hello']);
      await expectLocator(page.getByTestId('bar').and(page.locator('span')))
          .toHaveText(['world2']);
      await expectLocator(
              page.locator('span').and(page.getByTestId(RegExp('bar|foo'))))
          .toHaveCount(2);
    });

    test('should support locator.or', () async {
      final page = t.page;
      await page.setContent('<div>hello</div><span>world</span>');
      await expectLocator(page.locator('div').or(page.locator('span')))
          .toHaveCount(2);
      await expectLocator(page.locator('div').or(page.locator('span')))
          .toHaveText(['hello', 'world']);
      await expectLocator(page
              .locator('span')
              .or(page.locator('article'))
              .or(page.locator('div')))
          .toHaveText(['hello', 'world']);
      await expectLocator(page.locator('article').or(page.locator('something')))
          .toHaveCount(0);
      await expectLocator(page.locator('article').or(page.locator('div')))
          .toHaveText('hello');
      await expectLocator(page.locator('article').or(page.locator('span')))
          .toHaveText('world');
      await expectLocator(page.locator('div').or(page.locator('article')))
          .toHaveText('hello');
      await expectLocator(page.locator('span').or(page.locator('article')))
          .toHaveText('world');
    });

    test('should support locator.locator with and/or', () async {
      final page = t.page;
      await page.setContent('''
    <div>one <span>two</span> <button>three</button> </div>
    <span>four</span>
    <button>five</button>
  ''');
      await expectLocator(page.locator('div').locator(page.locator('button')))
          .toHaveText(['three']);
      await expectLocator(page
              .locator('div')
              .locator(page.locator('button').or(page.locator('span'))))
          .toHaveText(['two', 'three']);
      await expectLocator(page.locator('button').or(page.locator('span')))
          .toHaveText(['two', 'three', 'four', 'five']);
      await expectLocator(page
              .locator('div')
              .locator(page.locator('button').and(page.getByRole('button'))))
          .toHaveText(['three']);
      await expectLocator(page.locator('button').and(page.getByRole('button')))
          .toHaveText(['three', 'five']);
    });

    test('should allow some, but not all nested frameLocators', () async {
      final page = t.page;
      await page.setContent(
          '<iframe srcdoc="<span id=target>world</span>"></iframe><span>hello</span>');
      await expectLocator(page
              .frameLocator('iframe')
              .locator('span')
              .or(page.frameLocator('iframe').locator('article')))
          .toHaveText('world');
      await expectLocator(page
              .frameLocator('iframe')
              .locator('article')
              .or(page.frameLocator('iframe').locator('span')))
          .toHaveText('world');
      await expectLocator(page
              .frameLocator('iframe')
              .locator('span')
              .and(page.frameLocator('iframe').locator('#target')))
          .toHaveText('world');
      final error1 = await catchError(() => expectLocator(page
              .frameLocator('iframe')
              .locator('div')
              .or(page.frameLocator('#iframe').locator('span')))
          .toHaveText('world'));
      expect(
          messageOf(error1),
          contains(
              'Frame locators are not allowed inside composite locators, while querying "locator(\'iframe\').contentFrame().locator(\'div\').or(locator(\'#iframe\').contentFrame().locator(\'span\'))'));
      final error2 = await catchError(() => expectLocator(page
              .frameLocator('iframe')
              .locator('div')
              .and(page.frameLocator('#iframe').locator('span')))
          .toHaveText('world'));
      expect(
          messageOf(error2),
          contains(
              'Frame locators are not allowed inside composite locators, while querying "locator(\'iframe\').contentFrame().locator(\'div\').and(locator(\'#iframe\').contentFrame().locator(\'span\'))'));
    });

    test('should keep the capture when removing a common frame prefix',
        () async {
      final page = t.page;
      await page.setContent(
          '<iframe id=f srcdoc="<section id=target><span>hi</span></section>"></iframe>');
      final inner = page.frameLocator('#f').locator('*css=section >> span');
      await expectLocator(
              page.frameLocator('#f').locator('body').locator(inner))
          .toHaveAttribute('id', 'target');

      final captureFrame =
          page.locator('*css=#f').contentFrame().locator('span');
      final error = await catchError(() => page
          .frameLocator('#f')
          .locator('body')
          .locator(captureFrame)
          .count());
      expect(
          messageOf(error),
          contains(
              'Can not capture the selector before diving into the frame'));
    });

    test('should enforce same frame for has/leftOf/rightOf/above/below/near',
        () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/frames/two-frames.html');
      final child = page.frames()[1];
      for (final option in ['has']) {
        Object? error;
        try {
          page.locator('div', has: child.locator('span'));
        } catch (e) {
          error = e;
        }
        expect(messageOf(error!),
            contains('Inner "$option" locator must belong to the same frame.'));
      }
    });

    test('alias methods coverage', () async {
      final page = t.page;
      await page.setContent('<div><button>Submit</button></div>');
      await expectLocator(page.locator('button')).toHaveCount(1);
      await expectLocator(page.locator('div').locator('button')).toHaveCount(1);
      await expectLocator(page.locator('div').getByRole('button'))
          .toHaveCount(1);
      await expectLocator(page.mainFrame().locator('button')).toHaveCount(1);
    });

    test('count() should not throw during navigation', () async {
      final page = t.page;
      // Engines are process-wide, as upstream's; the spec runs once per
      // engine in the same process, so the second registration is a no-op.
      try {
        await t.playwright.selectors.register('locatorCountHelper', '''({
    query(root, selector) {
      window.location.href = './frames/one-frame.html';
      return document.querySelector(selector);
    },
    queryAll(root, selector) {
      window.location.href = './frames/one-frame.html';
      return Array.from(document.querySelectorAll(selector));
    }
  })''');
      } on ArgumentError catch (error) {
        if (!'${error.message}'.contains('already registered')) rethrow;
      }
      await page.goto('${t.server.PREFIX}/frames/one-frame.html');
      await page.frames()[1].setContent('<div>A</div>');
      expect(
          await page
              .frameLocator('locatorCountHelper=iframe')
              .locator('locatorCountHelper=div')
              .count(),
          0);
    },
        skip: t.isFirefox
            ? 'corrida: no Firefox a navegacao que o seletor dispara '
                '(location.href, assincrona) as vezes chega depois da contagem '
                'no iframe, que ainda ve o documento antigo (1 em vez de 0); '
                'visto no Windows e no macOS do CI'
            : null);
  });
}
