// Ported from upstream tests/page/selectors-css.spec.ts.
//
// `elementHandle.$eval`/`$$eval` are missing from the port; the parts that
// query from a handle go through [handleEval]/[handleEvalAll], which run the
// port's selector engine scoped to the handle.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('selectors-css.spec.ts', (t) {
    const length = 'els => els.length';
    const outer = 'e => e.outerHTML';
    const text = 'e => e.textContent';
    const names = "els => els.map(e => e.nodeName).join(',')";
    const ids = 'els => els.map(e => e.id)';

    test('should work with large DOM @smoke', () async {
      final page = t.page;
      await page.evaluate('''() => {
    let id = 0;
    const next = (tag) => {
      const e = document.createElement(tag);
      const eid = ++id;
      e.textContent = 'id' + eid;
      e.id = '' + eid;
      return e;
    };
    const generate = (depth) => {
      const div = next('div');
      const span1 = next('span');
      const span2 = next('span');
      div.appendChild(span1);
      div.appendChild(span2);
      if (depth > 0) {
        div.appendChild(generate(depth - 1));
        div.appendChild(generate(depth - 1));
      }
      return div;
    };
    document.body.appendChild(generate(12));
  }''');
      for (final selector in [
        'div div div span',
        'div > div div > span',
        'div + div div div span + span',
        'div ~ div div > span ~ span',
        'div > div > div + div > div + div > span ~ span',
        'div div div div div div div div div div span',
        'div > div > div > div > div > div > div > div > div > div > span',
        'div ~ div div ~ div div ~ div div ~ div div ~ div span',
        'span',
      ]) {
        final counts1 = await t.$$eval(selector, length);
        final counts2 = await t.evaluate(
            'selector => document.querySelectorAll(selector).length', selector);
        expect(counts1, counts2, reason: selector);
      }
    });

    test('should work for open shadow roots', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(await t.$eval('css=span', text), 'Hello from root1');
      expect(await t.$eval(r'css=[attr="value\ space"]', text),
          'Hello from root3 #2');
      expect(await t.$eval(r"css=[attr='value\ \space']", text),
          'Hello from root3 #2');
      expect(await t.$eval('css=div div span', text), 'Hello from root2');
      expect(await t.$eval('css=div span + span', text), 'Hello from root3 #2');
      expect(await t.$eval('css=span + [attr*="value"]', text),
          'Hello from root3 #2');
      expect(await t.$eval('css=[data-testid="foo"] + [attr*="value"]', text),
          'Hello from root3 #2');
      expect(await t.$eval('css=#target', text), 'Hello from root2');
      expect(await t.$eval('css=div #target', text), 'Hello from root2');
      expect(await t.$eval('css=div div #target', text), 'Hello from root2');
      expect(await t.$('css=div div div #target'), isNull);
      expect(await t.$eval('css=section > div div span', text),
          'Hello from root2');
      expect(await t.$eval('css=section > div div span:nth-child(2)', text),
          'Hello from root3 #2');
      expect(await t.$('css=section div div div div'), isNull);

      final root2 = (await t.$('css=div div'))!;
      expect(await handleEval(root2, 'css=#target', text), 'Hello from root2');
      expect(await handleEval(root2, 'css:light=#target', text), isNull);
      expect(
          await handleEval(root2, 'css:light=#target', text,
              root: 'h => h.shadowRoot'),
          'Hello from root2');
      final root3 = (await t.$$('css=div div'))[1];
      expect(await handleEval(root3, 'text=root3', text), 'Hello from root3');
      expect(await handleEval(root3, 'css=[attr*="value"]', text),
          'Hello from root3 #2');
      expect(
          await handleEval(root3, 'css:light=[attr*="value"]', text), isNull);
    });

    test('should work with > combinator and spaces', () async {
      await t.page.setContent('<div foo="bar" bar="baz"><span></span></div>');
      for (final selector in [
        'div[foo="bar"] > span',
        'div[foo="bar"]> span',
        'div[foo="bar"] >span',
        'div[foo="bar"]>span',
        'div[foo="bar"]   >    span',
        'div[foo="bar"]>    span',
        'div[foo="bar"]     >span',
        'div[foo="bar"][bar="baz"] > span',
        'div[foo="bar"][bar="baz"]> span',
        'div[foo="bar"][bar="baz"] >span',
        'div[foo="bar"][bar="baz"]>span',
        'div[foo="bar"][bar="baz"]   >    span',
        'div[foo="bar"][bar="baz"]>    span',
        'div[foo="bar"][bar="baz"]     >span',
      ]) {
        expect(await t.$eval(selector, outer), '<span></span>',
            reason: selector);
      }
    });

    test('should work with comma separated list', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(await t.$$eval('css=span,section #root1', length), 5);
      expect(await t.$$eval('css=section #root1, div span', length), 5);
      expect(await t.$eval('css=doesnotexist , section #root1', 'e => e.id'),
          'root1');
      expect(await t.$$eval('css=doesnotexist ,section #root1', length), 1);
      expect(await t.$$eval('css=span,div span', length), 4);
      expect(await t.$$eval('css=span,div span,div div span', length), 4);
      expect(await t.$$eval(r'css=#target,[attr="value\ space"]', length), 2);
      expect(
          await t.$$eval(
              r'css=#target,[data-testid="foo"],[attr="value\ space"]', length),
          4);
      expect(
          await t.$$eval(
              r'css=#target,[data-testid="foo"],[attr="value\ space"],span',
              length),
          4);
    });

    test('should keep dom order with comma separated list', () async {
      await t.page.setContent(
          '<section><span><div><x></x><y></y></div></span></section>');
      expect(await t.$$eval('css=span,div', names), 'SPAN,DIV');
      expect(await t.$$eval('css=div,span', names), 'SPAN,DIV');
      expect(await t.$$eval('css=span div, div', names), 'DIV');
      expect(await t.$$eval('*css=section >> css=div,span', names), 'SECTION');
      expect(
          await t.$$eval('css=section >> *css=div >> css=x,y', names), 'DIV');
      expect(await t.$$eval('css=section >> *css=div,span >> css=x,y', names),
          'SPAN,DIV');
      expect(await t.$$eval('css=section >> *css=div,span >> css=y', names),
          'SPAN,DIV');
    });

    test('should return multiple captures for the same node', () async {
      await t.page.setContent('<div><div><div><span></span></div></div></div>');
      expect(await t.$$eval('*css=div >> span', names), 'DIV,DIV,DIV');
    });

    test('should return multiple captures when going up the hierarchy',
        () async {
      await t.page
          .setContent('<section>Hello<ul><li></li><li></li></ul></section>');
      expect(await t.$$eval('*css=li >> ../.. >> text=Hello', names), 'LI,LI');
    });

    test('should work with comma separated list in various positions',
        () async {
      await t.page.setContent(
          '<section><span><div><x></x><y></y></div></span></section>');
      expect(await t.$$eval('css=span,div >> css=x,y', names), 'X,Y');
      expect(await t.$$eval('css=span,div >> css=x', names), 'X');
      expect(await t.$$eval('css=div >> css=x,y', names), 'X,Y');
      expect(await t.$$eval('css=div >> css=x', names), 'X');

      expect(await t.$$eval('css=section >> css=div >> css=x', names), 'X');
      expect(
          await t.$$eval('css=section >> css=span >> css=div >> css=y', names),
          'Y');
      expect(await t.$$eval('css=section >> css=div >> css=x,y', names), 'X,Y');
      expect(await t.$$eval('css=section >> css=div,span >> css=x,y', names),
          'X,Y');
      expect(
          await t.$$eval('css=section >> css=span >> css=x,y', names), 'X,Y');
    });

    test('should work with comma inside text', () async {
      await t.page.setContent('<span></span><div attr="hello,world!"></div>');
      const div = '<div attr="hello,world!"></div>';
      expect(await t.$eval('css=div[attr="hello,world!"]', outer), div);
      expect(await t.$eval('css=[attr="hello,world!"]', outer), div);
      expect(await t.$eval("css=div[attr='hello,world!']", outer), div);
      expect(await t.$eval("css=[attr='hello,world!']", outer), div);
      expect(await t.$eval('css=div[attr="hello,world!"],span', outer),
          '<span></span>');
    });

    test('should work with attribute selectors', () async {
      final page = t.page;
      await page.setContent(
          '<div attr="hello world" attr2="hello-\'\'>>foo=bar[]" attr3="] span"><span></span></div>');
      await page
          .evaluate("() => window['div'] = document.querySelector('div')");
      for (final selector in [
        '[attr="hello world"]',
        '[attr = "hello world"]',
        '[attr ~= world]',
        '[attr ^=hello ]',
        r'[attr $= world ]',
        '[attr *= "llo wor" ]',
        '[attr2 |= hello]',
        '[attr = "Hello World" i ]',
        '[attr *= "llo WOR"i]',
        r'[attr $= woRLD i]',
        '[attr2 = "hello-\'\'>>foo=bar[]"]',
        r'[attr2 $="foo=bar[]"]',
      ]) {
        expect(await t.$eval(selector, "e => e === window['div']"), true,
            reason: selector);
      }
      expect(
          await t.$eval(
              '[attr*=hello] span', "e => e.parentNode === window['div']"),
          true);
      expect(
          await t.$eval(
              '[attr*=hello] >> span', "e => e.parentNode === window['div']"),
          true);
      expect(
          await t.$eval('[attr3="] span"] >> span',
              "e => e.parentNode === window['div']"),
          true);
    });

    test('should not match root after >>', () async {
      await t.page.setContent('<section><div>test</div></section>');
      expect(await t.$('css=section >> css=section'), isNull);
    });

    test('should work with numerical id', () async {
      await t.page.setContent('<section id="123"></section>');
      expect(await t.$(r'#\31\32\33'), isNotNull);
    });

    test('should work with wrong-case id', () async {
      await t.page.setContent('<section id="Hello"></section>');
      for (final selector in ['#Hello', '#hello', '#HELLO', '#helLO']) {
        expect(await t.$eval(selector, 'e => e.tagName'), 'SECTION',
            reason: selector);
      }
    });

    test('should work with *', () async {
      await t.page.setContent(
          '<div id=div1></div><div id=div2><span><span></span></span></div>');
      // Includes html, head and body.
      expect(await t.$$eval('*', length), 7);
      expect(await t.$$eval('*#div1', length), 1);
      expect(await t.$$eval('*:not(#div1)', length), 6);
      expect(await t.$$eval('*:not(div)', length), 5);
      expect(await t.$$eval('*:not(span)', length), 5);
      expect(await t.$$eval('*:not(*)', length), 0);
      expect(await t.$$eval('*:is(*)', length), 7);
      expect(await t.$$eval('* *', length), 6);
      expect(await t.$$eval('* *:not(span)', length), 4);
      expect(await t.$$eval('div > *', length), 1);
      expect(await t.$$eval('div *', length), 2);
      expect(await t.$$eval('* > *', length), 6);

      final body = (await t.$('body'))!;
      // Does not include html, head or body.
      expect(await handleEvalAll(body, '*', length), 4);
      expect(await handleEvalAll(body, '*#div1', length), 1);
      expect(await handleEvalAll(body, '*:not(#div1)', length), 3);
      expect(await handleEvalAll(body, '*:not(div)', length), 2);
      expect(await handleEvalAll(body, '*:not(span)', length), 2);
      expect(await handleEvalAll(body, '*:not(*)', length), 0);
      expect(await handleEvalAll(body, '*:is(*)', length), 4);
      expect(await handleEvalAll(body, 'div > *', length), 1);
      expect(await handleEvalAll(body, 'div *', length), 2);
      expect(await handleEvalAll(body, '* > *', length), 2);
      expect(await handleEvalAll(body, ':scope * > *', length), 2);
      expect(await handleEvalAll(body, '* *', length), 2);
      expect(await handleEvalAll(body, '* *:not(span)', length), 0);
    });

    test('should work with :nth-child', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      for (final (selector, count) in [
        ('css=span:nth-child(odd)', 3),
        ('css=span:nth-child(even)', 1),
        ('css=span:nth-child(n+1)', 4),
        ('css=span:nth-child(n+2)', 1),
        ('css=span:nth-child(2n)', 1),
        ('css=span:nth-child(2n+1)', 3),
        ('css=span:nth-child(-n)', 0),
        ('css=span:nth-child(-n+1)', 3),
        ('css=span:nth-child(-n+2)', 4),
        ('css=span:nth-child(23n+2)', 1),
      ]) {
        expect(await t.$$eval(selector, length), count, reason: selector);
      }
    });

    test('should work with :nth-child(of) notation with nested functions',
        () async {
      await t.page.setContent('''
    <div>
      <span>span1</span>
      <span class=foo>span2<dd></dd></span>
      <span class=foo>span3<dd class=marker></dd></span>
      <span class=foo>span4<dd class=marker></dd></span>
      <span class=foo>span5<dd></dd></span>
      <span>span6</span>
    </div>
  ''');
      const texts = 'els => els.map(e => e.textContent)';
      expect(await t.$$eval('css=span:nth-child(1)', texts), ['span1']);
      expect(await t.$$eval('css=span:nth-child(1 of .foo)', texts), ['span2']);
      expect(
          await t.$$eval('css=span:nth-child(1 of .foo:has(dd.marker))', texts),
          ['span3']);
      expect(
          await t.$$eval(
              'css=span:nth-last-child(1 of .foo:has(dd.marker))', texts),
          ['span4']);
      expect(await t.$$eval('css=span:nth-last-child(1 of .foo)', texts),
          ['span5']);
      expect(
          await t.$$eval('css=span:nth-last-child(  1  )', texts), ['span6']);
      expect(
          await t.$$eval('css=span:nth-child(1 of .foo:nth-child(3))', texts),
          ['span3']);
      expect(
          await t.$$eval('css=span:nth-child(1 of .foo:nth-child(6))', texts),
          isEmpty);
    });

    test('should work with :not', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(await t.$$eval('css=div:not(#root1)', length), 2);
      expect(await t.$$eval('css=body :not(span)', length), 4);
      expect(await t.$$eval('css=div > :not(span):not(div)', length), 0);
    });

    test('should work with ~', () async {
      await t.page.setContent('''
    <div id=div1></div>
    <div id=div2></div>
    <div id=div3></div>
    <div id=div4></div>
    <div id=div5></div>
    <div id=div6></div>
  ''');
      const rest = ['div4', 'div5', 'div6'];
      expect(await t.$$eval('#div3 >> :scope ~ div', ids), rest);
      expect(await t.$$eval('#div3 >> :scope ~ *', ids), rest);
      expect(await t.$$eval('#div3 >> ~ div', ids), rest);
      expect(await t.$$eval('#div3 >> ~ *', ids), rest);
      expect(await t.$$eval('#div3 >> #div1 ~ :scope', ids), ['div3']);
      expect(await t.$$eval('#div3 >> #div4 ~ :scope', ids), isEmpty);
      expect(await t.$$eval('css=#div1 ~ div ~ #div6', length), 1);
      expect(await t.$$eval('css=#div1 ~ div ~ div', length), 4);
      expect(await t.$$eval('css=#div3 ~ div ~ div', length), 2);
      expect(await t.$$eval('css=#div4 ~ div ~ div', length), 1);
      expect(await t.$$eval('css=#div5 ~ div ~ div', length), 0);
      expect(await t.$$eval('css=#div3 ~ #div2 ~ #div6', length), 0);
      expect(await t.$$eval('css=#div3 ~ #div4 ~ #div5', length), 1);
    });

    test('should work with +', () async {
      await t.page.setContent('''
    <section>
      <div id=div1></div>
      <div id=div2></div>
      <div id=div3></div>
      <div id=div4></div>
      <div id=div5></div>
      <div id=div6></div>
    </section>
  ''');
      expect(await t.$$eval('#div1 >> :scope+div', ids), ['div2']);
      expect(await t.$$eval('#div1 >> :scope+*', ids), ['div2']);
      expect(await t.$$eval('#div1 >> + div', ids), ['div2']);
      expect(await t.$$eval('#div1 >> + *', ids), ['div2']);
      expect(await t.$$eval('#div3 >> div + :scope', ids), ['div3']);
      expect(await t.$$eval('#div3 >> #div1 + :scope', ids), isEmpty);
      expect(await t.$$eval('css=#div1 ~ div + #div6', length), 1);
      expect(await t.$$eval('css=#div1 ~ div + div', length), 4);
      expect(await t.$$eval('css=#div3 + div + div', length), 1);
      expect(await t.$$eval('css=#div4 ~ #div5 + div', length), 1);
      expect(await t.$$eval('css=#div5 + div + div', length), 0);
      expect(await t.$$eval('css=#div3 ~ #div2 + #div6', length), 0);
      expect(await t.$$eval('css=#div3 + #div4 + #div5', length), 1);
      expect(await t.$$eval('css=div + #div1', length), 0);
      expect(await t.$$eval('css=section > div + div ~ div', length), 4);
      expect(await t.$$eval('css=section > div + #div4 ~ div', length), 2);
      expect(
          await t.$$eval('css=section:has(:scope > div + #div2)', length), 1);
      expect(
          await t.$$eval('css=section:has(:scope > div + #div1)', length), 0);
      expect(await t.$eval('css=div:has(:scope + #div5)', 'e => e.id'), 'div4');
    });

    test('should work with spaces in :nth-child and :not', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      for (final (selector, count) in [
        ('css=span:nth-child(23n +2)', 1),
        ('css=span:nth-child(23n+ 2)', 1),
        ('css=span:nth-child( 23n + 2 )', 1),
        ('css=span:not(#root1 #target)', 3),
        ('css=span:not(:not(#root1 #target))', 1),
        ('css=span:not(span:not(#root1 #target))', 1),
        ('css=div > :not(span)', 2),
        ('css=body :not(span, div)', 1),
        ('css=span, section:not(span, div)', 5),
        ('span:nth-child(23n+ 2) >> xpath=.', 1),
      ]) {
        expect(await t.$$eval(selector, length), count, reason: selector);
      }
    });

    test('should work with :is', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      for (final (selector, count) in [
        ('css=div:is(#root1)', 1),
        ('css=div:is(#root1, #target)', 1),
        ('css=div:is(span, #target)', 0),
        ('css=div:is(span, #root1 > *)', 2),
        ('css=div:is(section div)', 3),
        ('css=:is(div, span)', 7),
        ('css=section:is(section) div:is(section div)', 3),
        ('css=:is(div, span) > *', 6),
        ('css=#root1:has(:is(#root1))', 0),
        ('css=#root1:has(:is(:scope, #root1))', 1),
      ]) {
        expect(await t.$$eval(selector, length), count, reason: selector);
      }
    });

    test('should work with :has', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      expect(await t.$$eval('css=div:has(#target)', length), 2);
      expect(await t.$$eval('css=div:has([data-testid=foo])', length), 3);
      expect(await t.$$eval('css=div:has([attr*=value])', length), 2);

      await t.page.setContent(
          '<section><span></span><div></div></section><section><br></section>');
      expect(await t.$$eval('section:has(span, div)', length), 1);
      expect(await t.$$eval('section:has(span, div)', length), 1);
      expect(await t.$$eval('section:has(br)', length), 1);
      expect(await t.$$eval('section:has(span, br)', length), 2);
      expect(await t.$$eval('section:has(span, br, div)', length), 2);
    });

    test('should work with :scope', () async {
      final page = t.page;
      await page.goto('${t.server.PREFIX}/deep-shadow.html');
      // 'is' does not change the scope, so it remains 'html'.
      expect(await t.$$eval('css=div:is(:scope#root1)', length), 0);
      expect(await t.$$eval('css=div:is(:scope #root1)', length), 1);
      // 'has' does change the scope, so it becomes the 'div' we are querying.
      expect(await t.$$eval('css=div:has(:scope > #target)', length), 1);

      final handle = (await t.$('css=span'))!;
      for (final selector in [
        'css=:scope',
        'css=* :scope',
        'css=* + :scope',
        'css=* > :scope',
        'css=* ~ :scope',
      ]) {
        final expected = selector == 'css=:scope' ? 1 : 0;
        expect(await t.$$eval(selector, length), expected, reason: selector);
        expect(await handleEvalAll(handle, selector, length), expected,
            reason: 'handle $selector');
      }

      await page.setContent(
          '<article><div class=target>hello<span></span></div></article>');
      // 'scope' should allow additional native css modifiers
      expect(await t.$eval('div >> :scope.target', text), 'hello');
      expect(await t.$eval('div >> :scope:nth-child(1)', text), 'hello');
      expect(await t.$eval('div >> :scope.target:has(span)', text), 'hello');
      expect(await t.$eval('html:scope', 'e => e.nodeName'), 'HTML');

      await page.setContent(
          '<section><span id=span1><span id=inner></span></span><span id=span2></span></section>');
      expect(await t.$$eval('#span1 >> span:not(:has(:scope > div))', ids),
          ['inner']);
      expect(
          await t.$$eval('#span1 >> #inner,:scope', ids), ['span1', 'inner']);
      expect(await t.$$eval('#span1 >> span,:scope', ids), ['span1', 'inner']);
      expect(await t.$$eval('#span1 >> span:not(:scope)', ids), ['inner']);
    });

    test('should work with :scope and class', () async {
      await t.page.setContent('''<div class="apple"></div>
                         <div class="apple selected"></div>''');
      final apples = t.page.locator('.apple');
      final selectedApples = apples.locator(':scope.selected');
      await expectLocator(selectedApples).toHaveCount(1);
    });

    test('should absolutize relative selectors', () async {
      await t.page.setContent('<div><span>Hi</span></div>');
      expect(await t.$eval('div >> >span', text), 'Hi');
      expect(await t.page.locator('div').locator('>span').textContent(), 'Hi');
      expect(await t.$eval('div:has(> span)', outer),
          '<div><span>Hi</span></div>');
      expect(await t.$('div:has(> div)'), isNull);
    });

    test('css on the handle should be relative', () async {
      await t.page.setContent('''
    <span class="find-me" id=target1>1</span>
    <div>
      <span class="find-me" id=target2>2</span>
    </div>
  ''');
      expect(await t.$eval('.find-me', 'e => e.id'), 'target1');
      final div = (await t.$('div'))!;
      expect(await handleEval(div, '.find-me', 'e => e.id'), 'target2');
      expect(await t.$eval('div >> .find-me', 'e => e.id'), 'target2');
    });

    test(
        'should use light DOM structure for child combinator with slotted content',
        () async {
      await t.page.setContent('''
    <my-button>
      <template shadowrootmode="open">
        <button><slot></slot></button>
      </template>
      <div class="content">Foo</div>
    </my-button>
  ''');
      expect(await t.$eval('my-button > div', 'e => e.className'), 'content');
      expect(await t.$eval('my-button > .content', text), 'Foo');
    });
  });
}
