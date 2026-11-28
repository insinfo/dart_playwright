// Ported from upstream tests/page/selectors-misc.spec.ts.
//
// Queries from an element handle (`elementHandle.$eval`, missing from the
// port) go through [handleEval], which runs the port's selector engine
// scoped to the handle.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('selectors-misc.spec.ts', (t) {
    const id = 'e => e.id';
    const length = 'els => els.length';
    const ids = "els => els.map(e => e.id).join(',')";
    const texts = 'els => els.map(e => e.textContent)';
    const outer = 'e => e.outerHTML';

    test('should work for open shadow roots', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(
          await t.$eval('id=target', 'e => e.textContent'), 'Hello from root2');
      expect(await t.$eval('data-testid=foo', 'e => e.textContent'),
          'Hello from root1');
      expect(await t.$$eval('data-testid=foo', length), 3);
      expect(await t.$('id:light=target'), isNull);
      expect(await t.$('data-testid:light=foo'), isNull);
      expect(await t.$$('data-testid:light=foo'), isEmpty);
    });

    test('should click on links in shadow dom', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/shadow-dom-link.html');
      expect(await page.evaluate('() => window.clickCount'), 0);
      await page.click('#inner-link');
      expect(await page.evaluate('() => window.clickCount'), 1);
    });

    for (final (title, selector) in [
      ('should work with :visible', 'div:visible'),
      ('should work with >> visible=', 'div >> visible=true'),
    ]) {
      test(title, () async {
        final page = t.page;
        await page.setContent('''
    <section>
      <div id=target1></div>
      <div id=target2></div>
    </section>
  ''');
        expect(await t.$(selector), isNull);

        final error = await catchError(() => page.waitForSelector(selector,
            timeout: const Duration(seconds: 1)));
        expect(messageOf(error), contains('1000ms'));

        final promise = page.waitForSelector(selector,
            state: WaitForSelectorState.attached);
        await t.$eval('#target2', "div => div.textContent = 'Now visible'");
        final element = await promise;
        expect(await element!.evaluate(id), 'target2');

        expect(await t.$eval(selector, 'div => div.id'), 'target2');
      });
    }

    test('should work with >> visible=false', () async {
      final page = t.page;
      await page.setContent('''
    <section>
      <div id=target1></div>
      <div id=target2></div>
    </section>
  ''');
      await expectLocator(page.locator('div >> visible=false')).toHaveCount(2);
      await page
          .locator('#target2')
          .evaluate("div => div.textContent = 'Now visible'");
      await expectLocator(page.locator('div >> visible=false')).toHaveCount(1);
    });

    test('should work with :nth-match', () async {
      final page = t.page;
      await page.setContent('''
    <section>
      <div id=target1></div>
      <div id=target2></div>
    </section>
  ''');
      expect(await t.$(':nth-match(div, 3)'), isNull);
      expect(await t.$eval(':nth-match(div, 1)', id), 'target1');
      expect(await t.$eval(':nth-match(div, 2)', id), 'target2');
      expect(await t.$eval(':nth-match(section > div, 2)', id), 'target2');
      expect(await t.$eval(':nth-match(section, div, 2)', id), 'target1');
      expect(await t.$eval(':nth-match(div, section, 3)', id), 'target2');
      expect(
          await t.$$eval(':is(:nth-match(div, 1), :nth-match(div, 2))', length),
          2);

      var error = await catchError(() => t.$(':nth-match(div, bar, 0)'));
      expect(
          messageOf(error),
          contains(
              '"nth-match" engine expects a one-based index as the last argument'));
      error = await catchError(() => t.$(':nth-match(2)'));
      expect(
          messageOf(error),
          contains(
              '"nth-match" engine expects non-empty selector list and an index argument'));
      error = await catchError(() => t.$(':nth-match(div, bar, foo)'));
      expect(
          messageOf(error),
          contains(
              '"nth-match" engine expects a one-based index as the last argument'));

      final promise = page.waitForSelector(':nth-match(div, 3)',
          state: WaitForSelectorState.attached);
      await t.$eval('section', '''section => {
    const div = document.createElement('div');
    div.setAttribute('id', 'target3');
    section.appendChild(div);
  }''');
      final element = await promise;
      expect(await element!.evaluate(id), 'target3');
    });

    test('should work with nth=', () async {
      final page = t.page;
      await page.setContent('''
    <section>
      <div id=target1></div>
      <div id=target2></div>
    </section>
  ''');
      expect(await t.$('div >> nth=2'), isNull);
      expect(await t.$eval('div >> nth=0', id), 'target1');
      expect(await t.$eval('div >> nth=1', id), 'target2');
      expect(await t.$eval('section > div >> nth=1', id), 'target2');
      expect(await t.$eval('section, div >> nth=1', id), 'target1');
      expect(await t.$eval('div, section >> nth=2', id), 'target2');

      final promise = page.waitForSelector('div >> nth=2',
          state: WaitForSelectorState.attached);
      await t.$eval('section', '''section => {
    const div = document.createElement('div');
    div.setAttribute('id', 'target3');
    section.appendChild(div);
  }''');
      final element = await promise;
      expect(await element!.evaluate(id), 'target3');

      await page.setContent('''
    <div>
      <div>
        <div>
          <span>hi</span>
          <span>hello</span>
        </div>
      </div>
    </div>
  ''');
      expect(await page.locator('div >> div >> span >> nth=1').textContent(),
          'hello');
    });

    test('should work with strict mode and chaining', () async {
      await t.page.setContent('''
    <div>
      <div>
        <div>
          <span>hi</span>
        </div>
      </div>
    </div>
  ''');
      expect(await t.page.locator('div >> div >> span').textContent(), 'hi');
    });

    test('should work with layout selectors', () async {
      final page = t.page;
      const boxes = [
        [0, 0, 150, 150],
        [100, 200, 50, 50],
        [200, 200, 50, 50],
        [100, 150, 50, 50],
        [201, 150, 50, 50],
        [200, 100, 50, 50],
        [50, 50, 50, 50],
        [150, 50, 50, 50],
        [150, -51, 50, 50],
        [201, -101, 50, 50],
      ];
      await page.setContent(
          '<container style="width: 500px; height: 500px; position: relative;"></container>');
      await t.$eval(
          'container',
          '''(container, boxes) => {
    for (let i = 0; i < boxes.length; i++) {
      const div = document.createElement('div');
      div.style.position = 'absolute';
      div.style.overflow = 'hidden';
      div.style.boxSizing = 'border-box';
      div.style.border = '1px solid black';
      div.id = 'id' + i;
      div.textContent = 'id' + i;
      const box = boxes[i];
      div.style.left = box[0] + 'px';
      div.style.top = (250 - box[1] - box[3]) + 'px';
      div.style.width = box[2] + 'px';
      div.style.height = box[3] + 'px';
      container.appendChild(div);
      const span = document.createElement('span');
      span.textContent = '' + i;
      div.appendChild(span);
    }
  }''',
          boxes);

      expect(await t.$eval('div:right-of(#id6)', id), 'id7');
      expect(await t.$eval('div:right-of(#id1)', id), 'id2');
      expect(await t.$eval('div:right-of(#id3)', id), 'id4');
      expect(await t.$('div:right-of(#id4)'), isNull);
      expect(await t.$eval('div:right-of(#id0)', id), 'id7');
      expect(await t.$eval('div:right-of(#id8)', id), 'id9');
      expect(
          await t.$$eval('div:right-of(#id3)', ids), 'id4,id2,id5,id7,id8,id9');
      expect(await t.$$eval('div:right-of(#id3, 50)', ids), 'id2,id5,id7,id8');
      expect(await t.$$eval('div:right-of(#id3, 49)', ids), 'id7,id8');

      expect(await t.$eval('div:left-of(#id2)', id), 'id1');
      expect(await t.$('div:left-of(#id0)'), isNull);
      expect(await t.$eval('div:left-of(#id5)', id), 'id0');
      expect(await t.$eval('div:left-of(#id9)', id), 'id8');
      expect(await t.$eval('div:left-of(#id4)', id), 'id3');
      expect(
          await t.$$eval('div:left-of(#id5)', ids), 'id0,id7,id3,id1,id6,id8');
      expect(await t.$$eval('div:left-of(#id5, 3)', ids), 'id7,id8');

      expect(await t.$eval('div:above(#id0)', id), 'id3');
      expect(await t.$eval('div:above(#id5)', id), 'id4');
      expect(await t.$eval('div:above(#id7)', id), 'id5');
      expect(await t.$eval('div:above(#id8)', id), 'id0');
      expect(await t.$eval('div:above(#id9)', id), 'id8');
      expect(await t.$('div:above(#id2)'), isNull);
      expect(await t.$$eval('div:above(#id5)', ids), 'id4,id2,id3,id1');
      expect(await t.$$eval('div:above(#id5, 20)', ids), 'id4,id3');

      expect(await t.$eval('div:below(#id4)', id), 'id5');
      expect(await t.$eval('div:below(#id3)', id), 'id0');
      expect(await t.$eval('div:below(#id2)', id), 'id4');
      expect(await t.$eval('div:below(#id6)', id), 'id8');
      expect(await t.$eval('div:below(#id7)', id), 'id8');
      expect(await t.$eval('div:below(#id8)', id), 'id9');
      expect(await t.$('div:below(#id9)'), isNull);
      expect(await t.$$eval('div:below(#id3)', ids), 'id0,id5,id6,id7,id8,id9');
      expect(await t.$$eval('div:below(#id3, 105)', ids), 'id0,id5,id6,id7');

      expect(await t.$eval('div:near(#id0)', id), 'id3');
      expect(await t.$$eval('div:near(#id7)', ids), 'id0,id5,id3,id6');
      expect(await t.$$eval('div:near(#id0)', ids), 'id3,id6,id7,id8,id1,id5');
      expect(await t.$$eval('div:near(#id6)', ids), 'id0,id3,id7');
      expect(await t.$$eval('div:near(#id6, 10)', ids), 'id0');
      expect(await t.$$eval('div:near(#id0, 100)', ids),
          'id3,id6,id7,id8,id1,id5,id4,id2');

      expect(await t.$$eval('div:below(#id5):above(#id8)', ids), 'id7,id6');
      expect(await t.$eval('div:below(#id5):above(#id8)', id), 'id7');

      expect(await t.$$eval('div:right-of(#id0) + div:above(#id8)', ids),
          'id5,id6,id3');

      final error = await catchError(() => t.$(':near(50)'));
      expect(
          messageOf(error),
          contains(
              '"near" engine expects a selector list and optional maximum distance in pixels'));
    });

    test('should escape the scope with >>', () async {
      await t.page
          .setContent("<div><label>Test</label><input id='myinput'></div>");
      expect(await t.$eval('label >> xpath=.. >> input', id), 'myinput');
    });

    test('xpath should be relative', () async {
      await t.page.setContent('''
    <span class="find-me" id=target1>1</span>
    <div>
      <span class="find-me" id=target2>2</span>
    </div>
  ''');
      expect(await t.$eval('//*[@class="find-me"]', id), 'target1');

      final div = (await t.$('div'))!;
      expect(
          await handleEval(div, 'xpath=./*[@class="find-me"]', id), 'target2');
      expect(
          await handleEval(div, 'xpath=.//*[@class="find-me"]', id), 'target2');
      expect(await handleEval(div, '//*[@class="find-me"]', id), 'target2');
      expect(
          await handleEval(div, 'xpath=/*[@class="find-me"]', id), 'target2');

      expect(
          await t.$eval('div >> xpath=./*[@class="find-me"]', id), 'target2');
      expect(
          await t.$eval('div >> xpath=.//*[@class="find-me"]', id), 'target2');
      expect(await t.$eval('div >> //*[@class="find-me"]', id), 'target2');
      expect(await t.$eval('div >> xpath=/*[@class="find-me"]', id), 'target2');
    });

    test('should work with pipe in xpath', () async {
      final page = t.page;
      await page.setContent('''
    <span class="find-me" id=t1>1</span>
    <div>
      <span class="find-me" id=t2>2</span>
    </div>
    <div id=t3>3</span>
  ''');
      expect(await t.$$eval('//*[@id="t1"]|//*[@id="t3"]', length), 2);

      final e1 = await page.waitForSelector('//*[@id="t1"]|//*[@id="t3"]');
      expect(e1, isNotNull);
      expect(await e1!.evaluate(id), 't1');

      final e2 = await page.waitForSelector('//*[@id="unknown"]|//*[@id="t2"]');
      expect(e2, isNotNull);
      expect(await e2!.evaluate(id), 't2');

      await page.click('//code|//span[@id="t2"]');
    });

    test('should print original xpath in error', () async {
      final error = await catchError(
          () => t.page.locator("//*[contains(@Class, 'foo']").isVisible());
      expect(messageOf(error), contains(r"//*[contains(@Class, \'foo\']"));
      expect(messageOf(error), isNot(contains(".//*[contains(@Class, 'foo']")));
    });

    test('data-testid on the handle should be relative', () async {
      await t.page.setContent('''
    <span data-testid="find-me" id=target1>1</span>
    <div>
      <span data-testid="find-me" id=target2>2</span>
    </div>
  ''');
      expect(await t.$eval('data-testid=find-me', id), 'target1');
      final div = (await t.$('div'))!;
      expect(await handleEval(div, 'data-testid=find-me', id), 'target2');
      expect(await t.$eval('div >> data-testid=find-me', id), 'target2');
    });

    test('should properly determine visibility of display:contents elements',
        () async {
      final page = t.page;
      await page.setContent('''
    <div>
      <p style="display:contents">DISPLAY CONTENTS</p>
    </div>''');
      await page.waitForSelector('"DISPLAY CONTENTS"');

      await page.setContent('''
    <div>
      <article style="display:contents"><div>DISPLAY CONTENTS</div></article>
    </div>''');
      await page.waitForSelector('article');

      await page.setContent('''
    <div>
      <article style="display:contents"><div style="display:contents">DISPLAY CONTENTS</div></article>
    </div>''');
      await page.waitForSelector('article');

      await page.setContent('''
    <div>
      <article style="display:contents"><div></div>DISPLAY CONTENTS<span></span></article>
    </div>''');
      await page.waitForSelector('article');

      await page.setContent('''
    <div>
      <article style="display:contents"><div></div></article>
    </div>''');
      await page.waitForSelector('article', state: WaitForSelectorState.hidden);
    });

    test('should work with internal:has=', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(await t.$$eval('div >> internal:has="#target"', length), 2);
      expect(
          await t.$$eval('div >> internal:has="[data-testid=foo]"', length), 3);
      expect(await t.$$eval('div >> internal:has="[attr*=value]"', length), 2);

      await page.setContent(
          '<section><span></span><div></div></section><section><br></section>');
      expect(await t.$$eval('section >> internal:has="span, div"', length), 1);
      expect(await t.$$eval('section >> internal:has="span, div"', length), 1);
      expect(await t.$$eval('section >> internal:has="br"', length), 1);
      expect(await t.$$eval('section >> internal:has="span, br"', length), 2);
      expect(
          await t.$$eval('section >> internal:has="span, br, div"', length), 2);

      await page.setContent(
          '<div><span>hello</span></div><div><span>world</span></div>');
      expect(await t.$$eval('div >> internal:has="text=world"', length), 1);
      expect(await t.$eval('div >> internal:has="text=world"', outer),
          '<div><span>world</span></div>');
      expect(
          await t.$$eval(r'div >> internal:has="text=\"hello\""', length), 1);
      expect(await t.$eval(r'div >> internal:has="text=\"hello\""', outer),
          '<div><span>hello</span></div>');
      expect(await t.$$eval('div >> internal:has="xpath=./span"', length), 2);
      expect(await t.$$eval('div >> internal:has="span"', length), 2);
      expect(
          await t.$$eval('div >> internal:has="span >> text=wor"', length), 1);
      expect(await t.$eval('div >> internal:has="span >> text=wor"', outer),
          '<div><span>world</span></div>');
      expect(
          await t.$eval(
              'div >> internal:has="span >> text=wor" >> span', outer),
          '<span>world</span>');

      final error1 = await catchError(() => t.$('div >> internal:has=abc'));
      expect(
          messageOf(error1), contains('Malformed selector: internal:has=abc'));
      final error2 = await catchError(() => t.$('internal:has="div"'));
      expect(messageOf(error2),
          contains('"internal:has" selector cannot be first'));
      final error3 = await catchError(() => t.$('div >> internal:has=33'));
      expect(
          messageOf(error3), contains('Malformed selector: internal:has=33'));
      final error4 = await catchError(() => t.$('div >> internal:has="span!"'));
      expect(messageOf(error4),
          contains('Unexpected token "!" while parsing css selector "span!"'));
    });

    test('should work with internal:has-not=', () async {
      await t.page.setContent(
          '<section><span></span><div></div></section><section><br></section>');
      expect(await t.$$eval('section >> internal:has-not="span"', length), 1);
      expect(
          await t.$$eval('section >> internal:has-not="span, div, br"', length),
          0);
      expect(await t.$$eval('section >> internal:has-not="br"', length), 1);
      expect(
          await t.$$eval('section >> internal:has-not="span, div"', length), 1);
      expect(
          await t.$$eval('section >> internal:has-not="article"', length), 2);
    });

    test('should work with internal:and=', () async {
      await t.page.setContent('''
    <div class=foo>hello</div><div class=bar>world</div>
    <span class=foo>hello2</span><span class=bar>world2</span>
  ''');
      expect(await t.$$eval('div >> internal:and="span"', texts), isEmpty);
      expect(await t.$$eval('div >> internal:and=".foo"', texts), ['hello']);
      expect(await t.$$eval('div >> internal:and=".bar"', texts), ['world']);
      expect(await t.$$eval('span >> internal:and="span"', texts),
          ['hello2', 'world2']);
      expect(await t.$$eval('.foo >> internal:and="div"', texts), ['hello']);
      expect(await t.$$eval('.bar >> internal:and="span"', texts), ['world2']);
    });

    test('should work with internal:or=', () async {
      final page = t.page;
      await page.setContent('''
    <div>hello</div>
    <span>world</span>
  ''');
      expect(await t.$$eval('div >> internal:or="span"', texts),
          ['hello', 'world']);
      expect(await t.$$eval('span >> internal:or="div"', texts),
          ['hello', 'world']);
      expect(await t.$$eval('article >> internal:or="something"', length), 0);
      expect(await page.locator('article >> internal:or="div"').textContent(),
          'hello');
      expect(await page.locator('article >> internal:or="span"').textContent(),
          'world');
      expect(await page.locator('div >> internal:or="article"').textContent(),
          'hello');
      expect(await page.locator('span >> internal:or="article"').textContent(),
          'world');
    });

    test('should work with internal:chain=', () async {
      await t.page.setContent('''
    <div>one <span>two</span> <button>three</button> </div>
    <span>four</span>
    <button>five</button>
  ''');
      expect(
          await t.$$eval('div >> internal:chain="button"', texts), ['three']);
      expect(
          await t.$$eval(
              r'div >> internal:chain="span >> internal:or=\"button\""', texts),
          ['two', 'three']);
    });

    test('chaining should work with large DOM @smoke', () async {
      await t.page.evaluate('''() => {
    let last = document.body;
    for (let i = 0; i < 100; i++) {
      const e = document.createElement('div');
      last.appendChild(e);
      last = e;
    }
    const target = document.createElement('span');
    target.textContent = 'Found me!';
    last.appendChild(target);
  }''');
      final counts = [];
      for (final selector in [
        'div >> div >> div >> div >> div >> div >> div >> div >> span',
        'div div div div div div div div span',
        'div div >> div div >> div div >> div div >> span',
      ]) {
        counts.add(await t.$$eval(selector, length));
      }
      expect(counts, [1, 1, 1]);
    });
  });
}
