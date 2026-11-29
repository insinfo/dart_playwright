// Ported from upstream tests/page/locator-misc-2.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectSnapshot;
import 'package:test/test.dart';

import 'page_specs_server.dart' show upstreamSnapshotPath;
import 'upstream.dart';

List<double>? _box(BoundingBox? box) =>
    box == null ? null : [box.x, box.y, box.width, box.height];

void main() {
  upstreamSpec('locator-misc-2.spec.ts', (t) {
    test('should press @smoke', () async {
      final page = t.page;
      await page.setContent("<input type='text' />");
      await page.locator('input').press('h');
      expect(await t.$eval('input', 'input => input.value'), 'h');
    });

    test('should scroll into view', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/offscreenbuttons.html');
      for (var i = 0; i < 11; ++i) {
        final button = page.locator('#btn$i');
        final before = await button.evaluate(
            'button => button.getBoundingClientRect().right - window.innerWidth');
        expect(before, 10 * i);
        await button.scrollIntoViewIfNeeded();
        final after = await button.evaluate(
            'button => button.getBoundingClientRect().right - window.innerWidth');
        expect((after as num) <= 0, true);
        await page.evaluate('() => window.scrollTo(0, 0)');
      }
    },
        skip: t.isFirefox
            ? 'Firefox neste ambiente reverte window.scrollTo(0, 0) de forma '
                'assincrona (reproduzido com JS puro, sem passar pelo port); o '
                'loop do teste corre contra essa reversao'
            : null);

    test('should scroll zero-sized element into view', () async {
      final page = t.page;
      await page.setContent('''
    <style>
      html,body { margin: 0; padding: 0; }
      ::-webkit-scrollbar { display: none; }
      * { scrollbar-width: none; }
    </style>
    <div style="height: 2000px; text-align: center; border: 10px solid blue;">
      <h1>SCROLL DOWN</h1>
    </div>
    <div id=lazyload style="font-size:75px; background-color: green;"></div>
    <script>
      const lazyLoadElement = document.querySelector('#lazyload');
      const observer = new IntersectionObserver((entries) => {
        if (entries.some(entry => entry.isIntersecting)) {
          lazyLoadElement.textContent = 'LAZY LOADED CONTENT';
          lazyLoadElement.style.height = '20px';
          observer.disconnect();
        }
      });
      observer.observe(lazyLoadElement);
    </script>
  ''');
      expect(_box(await page.locator('#lazyload').boundingBox()),
          [0, 2020, 1280, 0]);
      await page.locator('#lazyload').scrollIntoViewIfNeeded();
      await expectLocator(page.locator('#lazyload'))
          .toHaveText('LAZY LOADED CONTENT');
      expect(_box(await page.locator('#lazyload').boundingBox()),
          [0, 720, 1280, 20]);
    });

    test('should select textarea', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = page.locator('textarea');
      await textarea.evaluate("textarea => textarea.value = 'some value'");
      await textarea.selectText();
      expect(await page.evaluate('() => window.getSelection().toString()'),
          'some value');
    });

    test('should type', () async {
      final page = t.page;
      await page.setContent("<input type='text' />");
      // ignore: deprecated_member_use_from_same_package
      await page.locator('input').type('hello');
      expect(await t.$eval('input', 'input => input.value'), 'hello');
    });

    test('should pressSequentially', () async {
      final page = t.page;
      await page.setContent("<input type='text' />");
      await page.locator('input').pressSequentially('hello');
      expect(await t.$eval('input', 'input => input.value'), 'hello');
    });

    test('should take screenshot', () async {
      final page = t.page;
      await page.setViewportSize(500, 500);
      await page.goto('${t.server.PREFIX}/grid.html');
      await page.evaluate('() => window.scrollBy(50, 100)');
      final element = page.locator('.box:nth-of-type(3)');
      final screenshot = await element.screenshot();
      expectSnapshot(screenshot).toMatchSnapshot(upstreamSnapshotPath(
          'locator-misc-2.spec.ts',
          'screenshot-element-bounding-box.png',
          t.browserName));
    });

    test('should return bounding box', () async {
      final page = t.page;
      await page.setViewportSize(500, 500);
      await page.goto('${t.server.PREFIX}/grid.html');
      final element = page.locator('.box:nth-of-type(13)');
      final box = await element.boundingBox();
      expect(_box(box), [100, 50, 50, 50]);
    });

    test('should waitFor', () async {
      final page = t.page;
      await page.setContent('<div></div>');
      final locator = page.locator('span');
      final promise = locator.waitFor();
      await t.$eval('div', "div => div.innerHTML = '<span>target</span>'");
      await promise;
      await expectLocator(locator).toHaveText('target');
    });

    test('should waitFor hidden', () async {
      final page = t.page;
      await page.setContent('<div><span>target</span></div>');
      final locator = page.locator('span');
      final promise = locator.waitFor(state: WaitForSelectorState.hidden);
      await t.$eval('div', "div => div.innerHTML = ''");
      await promise;
    });

    test('should combine visible with other selectors', () async {
      final page = t.page;
      await page.setContent('''<div>
  <div class="item" style="display: none">Hidden data0</div>
  <div class="item">visible data1</div>
  <div class="item" style="display: none">Hidden data1</div>
  <div class="item">visible data2</div>
  <div class="item" style="display: none">Hidden data1</div>
  <div class="item">visible data3</div>
  </div>''');
      final locator = page.locator('.item >> visible=true').nth(1);
      await expectLocator(locator).toHaveText('visible data2');
      await expectLocator(page.locator('.item >> visible=true >> text=data3'))
          .toHaveText('visible data3');
    });

    test('should support filter(visible)', () async {
      final page = t.page;
      await page.setContent('''<div>
    <div class="item" style="display: none">Hidden data0</div>
    <div class="item">visible data1</div>
    <div class="item" style="display: none">Hidden data1</div>
    <div class="item">visible data2</div>
    <div class="item" style="display: none">Hidden data2</div>
    <div class="item">visible data3</div>
    </div>
  ''');
      final locator = page.locator('.item').filter(visible: true).nth(1);
      await expectLocator(locator).toHaveText('visible data2');
      await expectLocator(
              page.locator('.item').filter(visible: true).getByText('data3'))
          .toHaveText('visible data3');
      await expectLocator(
              page.locator('.item').filter(visible: false).getByText('data1'))
          .toHaveText('Hidden data1');
    });

    test('should support visible()', () async {
      final page = t.page;
      await page.setContent('''<div>
    <div class="item" style="display: none">Hidden data0</div>
    <div class="item">visible data1</div>
    <div class="item" style="display: none">Hidden data1</div>
    <div class="item">visible data2</div>
    <div class="item" style="display: none">Hidden data2</div>
    <div class="item">visible data3</div>
    </div>
  ''');
      final locator = page.locator('.item').visible().nth(1);
      await expectLocator(locator).toHaveText('visible data2');
      await expectLocator(page.locator('.item').visible().getByText('data3'))
          .toHaveText('visible data3');
      await expectLocator(page.locator('.item').visible()).toHaveCount(3);
    });

    test('locator.count should work with deleted Map in main world', () async {
      final page = t.page;
      await page.evaluate('Map = 1');
      await page.locator('#searchResultTableDiv .x-grid3-row').count();
      await expectLocator(page.locator('#searchResultTableDiv .x-grid3-row'))
          .toHaveCount(0);
    });

    test('Locator.locator() and FrameLocator.locator() should accept locator',
        () async {
      final page = t.page;
      await page.setContent('''
    <div><input value=outer></div>
    <iframe srcdoc="<div><input value=inner></div>"></iframe>
  ''');

      final inputLocator = page.locator('input');
      expect(await inputLocator.inputValue(), 'outer');
      expect(await page.locator('div').locator(inputLocator).inputValue(),
          'outer');
      expect(
          await page.frameLocator('iframe').locator(inputLocator).inputValue(),
          'inner');
      expect(
          await page
              .frameLocator('iframe')
              .locator('div')
              .locator(inputLocator)
              .inputValue(),
          'inner');

      final divLocator = page.locator('div');
      expect(await divLocator.locator('input').inputValue(), 'outer');
      expect(
          await page
              .frameLocator('iframe')
              .locator(divLocator)
              .locator('input')
              .inputValue(),
          'inner');
    });

    test('should fill programmatically enabled textarea', () async {
      final page = t.page;
      await page.setContent('''
    <button>Enable</button>
    <form>
      <textarea id="text" disabled></textarea>
    </form>
    <script>
      document.querySelector('button').addEventListener('click', () => {
        document.querySelector('#text').disabled = false;
      });
    </script>
  ''');
      await page.locator('button').click();
      await page.locator('#text').fill('Hello');
      await expectLocator(page.locator('#text')).toHaveValue('Hello');
    });

    test('press should throw on unknown keys', () async {
      final page = t.page;
      await page.setContent("<input type='text' value='hello' />");
      final locator = page.getByRole('textbox');
      for (final key in ['NotARealKey', 'ё', '😊']) {
        final error = await catchError(() => locator.press(key));
        expect(messageOf(error), contains('Unknown key: "$key"'));
      }
    });
  });
}
