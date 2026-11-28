// Ported from upstream tests/page/selectors-text.spec.ts.
//
// Upstream's template literals become Dart raw strings: a `\\` in the
// TypeScript source is a single backslash in the selector, written `\` here.
import 'package:test/test.dart';

import 'upstream.dart';

void main() {
  upstreamSpec('selectors-text.spec.ts', (t) {
    const outer = 'e => e.outerHTML';

    test('should work @smoke', () async {
      final page = t.page;
      await page.setContent('<div>yo</div><div>ya</div><div>\nye  </div>');
      expect(await t.$eval('text=ya', outer), '<div>ya</div>');
      expect(await t.$eval('text="ya"', outer), '<div>ya</div>');
      expect(await t.$eval(r'text=/^[ay]+$/', outer), '<div>ya</div>');
      expect(await t.$eval('text=/Ya/i', outer), '<div>ya</div>');
      expect(await t.$eval('text=ye', outer), '<div>\nye  </div>');
      expect(await page.getByText('ye').evaluate(outer),
          contains('>\nye  </div>'));

      await page.setContent('<div> ye </div><div>ye</div>');
      expect(await t.$eval('text="ye"', outer), '<div> ye </div>');
      expect(await page.getByText('ye', exact: true).first.evaluate(outer),
          contains('> ye </div>'));

      await page
          .setContent('<div>yo</div><div>"ya</div><div> hello world! </div>');
      expect(await t.$eval(r'text="\"ya"', outer), '<div>"ya</div>');
      expect(await t.$eval('text=/hello/', outer), '<div> hello world! </div>');
      expect(await t.$eval(r'text=/^\s*heLLo/i', outer),
          '<div> hello world! </div>');

      await page.setContent('<div>yo<div>ya</div>hey<div>hey</div></div>');
      expect(await t.$eval('text=hey', outer), '<div>hey</div>');
      expect(await t.$eval('text=yo>>text="ya"', outer), '<div>ya</div>');
      expect(await t.$eval('text=yo>> text="ya"', outer), '<div>ya</div>');
      expect(await t.$eval("text=yo >>text='ya'", outer), '<div>ya</div>');
      expect(await t.$eval("text=yo >> text='ya'", outer), '<div>ya</div>');
      expect(await t.$eval("'yo'>>\"ya\"", outer), '<div>ya</div>');
      expect(await t.$eval("\"yo\" >> 'ya'", outer), '<div>ya</div>');

      await page.setContent(
          '<div>yo<span id="s1"></span></div><div>yo<span id="s2"></span><span id="s3"></span></div>');
      expect(
          await t.$$eval(
              'text=yo', r"es => es.map(e => e.outerHTML).join('\n')"),
          '<div>yo<span id="s1"></span></div>\n<div>yo<span id="s2"></span><span id="s3"></span></div>');

      await page
          .setContent(r'''<div>'</div><div>"</div><div>\</div><div>x</div>''');
      expect(await t.$eval(r"text='\''", outer), "<div>'</div>");
      expect(await t.$eval("text='\"'", outer), '<div>"</div>');
      expect(await t.$eval(r'text="\""', outer), '<div>"</div>');
      expect(await t.$eval('text="\'"', outer), "<div>'</div>");
      expect(await t.$eval(r'text="\x"', outer), '<div>x</div>');
      expect(await t.$eval(r"text='\x'", outer), '<div>x</div>');
      expect(await t.$eval(r"text='\\'", outer), r'<div>\</div>');
      expect(await t.$eval(r'text="\\"', outer), r'<div>\</div>');
      expect(await t.$eval('text="', outer), '<div>"</div>');
      expect(await t.$eval("text='", outer), "<div>'</div>");
      expect(await t.$eval('"x"', outer), '<div>x</div>');
      expect(await t.$eval("'x'", outer), '<div>x</div>');
      await catchError(() => t.$('"'));
      await catchError(() => t.$("'"));

      await page.setContent("<div> ' </div><div> \" </div>");
      expect(await t.$eval('text="', outer), '<div> " </div>');
      expect(await t.$eval("text='", outer), "<div> ' </div>");

      await page.setContent("<div>Hi''&gt;&gt;foo=bar</div>");
      expect(await t.$eval("text=\"Hi''>>foo=bar\"", outer),
          "<div>Hi''&gt;&gt;foo=bar</div>");
      await page.setContent("<div>Hi'\"&gt;&gt;foo=bar</div>");
      expect(await t.$eval(r'''text="Hi'\">>foo=bar"''', outer),
          "<div>Hi'\"&gt;&gt;foo=bar</div>");

      await page.setContent('<div>Hi&gt;&gt;<span></span></div>');
      expect(await t.$eval('text="Hi>>">>span', outer), '<span></span>');
      expect(await t.$eval(r'text=/Hi\>\>/ >> span', outer), '<span></span>');

      await page.setContent('<div>a<br>b</div><div>a</div>');
      expect(await t.$eval('text=a', outer), '<div>a<br>b</div>');
      expect(await t.$eval('text=b', outer), '<div>a<br>b</div>');
      expect(await t.$eval('text=ab', outer), '<div>a<br>b</div>');
      expect(await t.$('text=abc'), isNull);
      expect(await t.$$eval('text=a', 'els => els.length'), 2);
      expect(await t.$$eval('text=b', 'els => els.length'), 1);
      expect(await t.$$eval('text=ab', 'els => els.length'), 1);
      expect(await t.$$eval('text=abc', 'els => els.length'), 0);

      await page.setContent('<div></div><span></span>');
      await t.$eval('div', '''div => {
    div.appendChild(document.createTextNode('hello'));
    div.appendChild(document.createTextNode('world'));
  }''');
      await t.$eval('span', '''span => {
    span.appendChild(document.createTextNode('hello'));
    span.appendChild(document.createTextNode('world'));
  }''');
      expect(await t.$eval('text=lowo', outer), '<div>helloworld</div>');
      expect(
          await t.$$eval(
              'text=lowo', "els => els.map(e => e.outerHTML).join('')"),
          '<div>helloworld</div><span>helloworld</span>');

      await page
          .setContent('<span>Sign&nbsp;in</span><span>Hello\n \nworld</span>');
      expect(await t.$eval('text=Sign in', outer), '<span>Sign&nbsp;in</span>');
      expect((await t.$$('text=Sign \tin')).length, 1);
      expect((await t.$$('text="Sign in"')).length, 1);
      expect(
          await t.$eval('text=lo wo', outer), '<span>Hello\n \nworld</span>');
      expect(await t.$eval('text="Hello world"', outer),
          '<span>Hello\n \nworld</span>');
      expect(await t.$('text="lo wo"'), isNull);
      expect((await t.$$('text=lo \nwo')).length, 1);
      expect((await t.$$('text="lo \nwo"')).length, 0);

      await page.setContent("<div>let's<span>hello</span></div>");
      expect(
          await t.$eval("text=/let's/i >> span", outer), '<span>hello</span>');
      expect(await t.$eval(r"text=/let\'s/i >> span", outer),
          '<span>hello</span>');
    });

    test('should work with :text', () async {
      final page = t.page;
      await page.setContent(
          '<div>yo</div><div>ya</div><div>\nHELLO   \n world  </div>');
      expect(await t.$eval(':text("ya")', outer), '<div>ya</div>');
      expect(await t.$eval(':text-is("ya")', outer), '<div>ya</div>');
      expect(await t.$eval(':text("y")', outer), '<div>yo</div>');
      expect(await t.$(':text-is("Y")'), isNull);
      expect(await t.$eval(':text("hello world")', outer),
          '<div>\nHELLO   \n world  </div>');
      expect(await t.$eval(':text-is("HELLO world")', outer),
          '<div>\nHELLO   \n world  </div>');
      expect(await t.$eval(':text("lo wo")', outer),
          '<div>\nHELLO   \n world  </div>');
      expect(await t.$(':text-is("lo wo")'), isNull);
      expect(
          await t.$eval(r':text-matches("^[ay]+$")', outer), '<div>ya</div>');
      expect(await t.$eval(':text-matches("y", "g")', outer), '<div>yo</div>');
      expect(await t.$eval(':text-matches("Y", "i")', outer), '<div>yo</div>');
      expect(await t.$(r':text-matches("^y$")'), isNull);

      final error1 = await catchError(() => t.$(':text("foo", "bar")'));
      expect(
          messageOf(error1), contains('"text" engine expects a single string'));
      final error2 = await catchError(() => t.$(':text(foo > bar)'));
      expect(
          messageOf(error2), contains('"text" engine expects a single string'));
    });

    test('should support empty string', () async {
      final page = t.page;
      await page.setContent(
          '<div></div><div>ya</div><div>\nHELLO   \n world  </div>');
      expect(await t.$eval('div:text-is("")', outer), '<div></div>');
      expect(await t.$$eval('div:text-is("")', 'els => els.length'), 1);
      expect(await t.$eval('div:text("")', outer), '<div></div>');
      expect(await t.$$eval('div:text("")', 'els => els.length'), 3);
      expect(await t.$eval('div >> text=""', outer), '<div></div>');
      expect(await t.$$eval('div >> text=""', 'els => els.length'), 1);
      expect(await t.$eval(r'div >> text=/^$/', outer), '<div></div>');
      expect(await t.$$eval(r'div >> text=/^$/', 'els => els.length'), 1);
      expect(await t.$eval('div:text-matches("")', outer), '<div></div>');
      expect(await t.$$eval('div:text-matches("")', 'els => els.length'), 3);
    });

    test('should work across nodes', () async {
      final page = t.page;
      await page.setContent(
          '<div id=target1>Hello<i>,</i> <span id=target2>world</span><b>!</b></div>');
      const id = 'e => e.id';
      const length = 'els => els.length';

      expect(await t.$eval(':text("Hello, world!")', id), 'target1');
      expect(await t.$eval(':text("Hello")', id), 'target1');
      expect(await t.$eval(':text("world")', id), 'target2');
      expect(await t.$$eval(':text("world")', length), 1);
      expect(await t.$(':text("hello world")'), isNull);
      expect(await t.$('div:text("world")'), isNull);
      expect(await t.$eval('text=Hello, world!', id), 'target1');
      expect(await t.$eval('text=Hello', id), 'target1');
      expect(await t.$eval('text=world', id), 'target2');
      expect(await t.$$eval('text=world', length), 1);
      expect(await t.$('text=hello world'), isNull);

      expect(await t.$(':text-is("Hello, world!")'), isNull);
      expect(await t.$eval(':text-is("Hello")', id), 'target1');
      expect(await t.$eval(':text-is("world")', id), 'target2');
      expect(await t.$$eval(':text-is("world")', length), 1);
      expect(await t.$('text="Hello, world!"'), isNull);
      expect(await t.$eval('text="Hello"', id), 'target1');
      expect(await t.$eval('text="world"', id), 'target2');
      expect(await t.$$eval('text="world"', length), 1);

      expect(await t.$eval(':text-matches(".*")', 'e => e.nodeName'), 'I');
      expect(await t.$eval(':text-matches("world?")', id), 'target2');
      expect(await t.$$eval(':text-matches("world")', length), 1);
      expect(await t.$('div:text(".*")'), isNull);
      expect(await t.$eval('text=/.*/', 'e => e.nodeName'), 'I');
      expect(await t.$eval('text=/world?/', id), 'target2');
      expect(await t.$$eval('text=/world/', length), 1);
    });

    test('text-is() should ignore comments', () async {
      final page = t.page;
      await page.setContent('''<div id=me>hel<!-- comment -->lo
  <!-- comment -->
  world</div>''');
      expect(await t.$eval(':text-is("hello world")', 'e => e.id'), 'me');
      expect(
          await page.locator('div', hasText: 'hello world').getAttribute('id'),
          'me');
      expect(
          await page.getByText('hello world', exact: true).getAttribute('id'),
          'me');
    });

    test('should work with text nodes in quoted mode', () async {
      await t.page.setContent(
          '<div id=target1>Hello<span id=target2>wo  rld  </span>  Hi again  </div>');
      const id = 'e => e.id';
      expect(await t.$eval('text="Hello"', id), 'target1');
      expect(await t.$eval('text="Hi again"', id), 'target1');
      expect(await t.$eval('text="wo rld"', id), 'target2');
      expect(await t.$('text="Hellowo rld Hi again"'), isNull);
      expect(await t.$('text="Hellowo"'), isNull);
      expect(await t.$('text="Hellowo rld"'), isNull);
      expect(await t.$('text="wo rld Hi ag"'), isNull);
      expect(await t.$('text="again"'), isNull);
      expect(await t.$('text="hi again"'), isNull);
      expect(await t.$eval('text=hi again', id), 'target1');
    });

    test('should clear caches', () async {
      await t.page
          .setContent('<div id=target1>text</div><div id=target2>text</div>');
      final div = (await t.$('#target1'))!;
      const id = 'e => e.id';
      const length = 'els => els.length';

      await div.evaluate("div => div.textContent = 'text'");
      expect(await t.$eval('text=text', id), 'target1');
      await div.evaluate("div => div.textContent = 'foo'");
      expect(await t.$eval('text=text', id), 'target2');

      await div.evaluate("div => div.textContent = 'text'");
      expect(await t.$eval(':text("text")', id), 'target1');
      await div.evaluate("div => div.textContent = 'foo'");
      expect(await t.$eval(':text("text")', id), 'target2');

      await div.evaluate("div => div.textContent = 'text'");
      expect(await t.$$eval('text=text', length), 2);
      await div.evaluate("div => div.textContent = 'foo'");
      expect(await t.$$eval('text=text', length), 1);

      await div.evaluate("div => div.textContent = 'text'");
      expect(await t.$$eval(':text("text")', length), 2);
      await div.evaluate("div => div.textContent = 'foo'");
      expect(await t.$$eval(':text("text")', length), 1);
    });

    test('should work with :has-text', () async {
      final page = t.page;
      await page.setContent('''
    <input id=input2>
    <div id=div1>
      <span>  Find me  </span>
      or
      <wrap><span id=span2>maybe me  </span></wrap>
      <div><input id=input1></div>
    </div>
  ''');
      const id = 'e => e.id';
      expect(await t.$eval(':has-text("find me")', 'e => e.tagName'), 'HTML');
      expect(await t.$eval('span:has-text("find me")', outer),
          '<span>  Find me  </span>');
      expect(await t.$eval('div:has-text("find me")', id), 'div1');
      expect(await t.$eval('div:has-text("find me") input', id), 'input1');
      expect(await t.$eval(':has-text("find me") input', id), 'input2');
      expect(await t.$eval('div:has-text("find me or maybe me")', id), 'div1');
      expect(await t.$('div:has-text("find noone")'), isNull);
      expect(
          await t.$$eval(':is(div,span):has-text("maybe")',
              "els => els.map(e => e.id).join(';')"),
          'div1;span2');
      expect(
          await t.$eval('div:has-text("find me") :has-text("maybe me")',
              'e => e.tagName'),
          'WRAP');
      expect(
          await t.$eval(
              'div:has-text("find me") span:has-text("maybe me")', id),
          'span2');

      await page.setContent('''<div id=me>hello
  wo"r>>ld</div>''');
      expect(await t.$eval(r'div:has-text("hello wo\"r>>ld")', id), 'me');
      expect(await t.$eval(r'div:has-text("hello\a wo\"r>>ld")', id), 'me');
      expect(
          await page
              .locator('div', hasText: 'hello\nwo"r>>ld')
              .getAttribute('id'),
          'me');

      final error1 = await catchError(() => t.$(':has-text("foo", "bar")'));
      expect(messageOf(error1),
          contains('"has-text" engine expects a single string'));
      final error2 = await catchError(() => t.$(':has-text(foo > bar)'));
      expect(messageOf(error2),
          contains('"has-text" engine expects a single string'));
    });

    test('should work with large DOM', () async {
      await t.page.evaluate('''() => {
    let id = 0;
    const next = (tag) => {
      const e = document.createElement(tag);
      const eid = ++id;
      e.textContent = 'id' + eid;
      e.id = 'id' + eid;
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
        ':has-text("id18")',
        ':has-text("id12345")',
        ':has-text("id")',
        ':text("id18")',
        ':text("id12345")',
        ':text("id")',
        ':text-matches("id12345", "i")',
        'text=id18',
        'text=id12345',
        'text=id',
        '#id18',
        '#id12345',
        '*',
      ]) {
        await t.$$eval(selector, 'els => els.length');
      }
    });

    test('should be case sensitive if quotes are specified', () async {
      await t.page.setContent('<div>yo</div><div>ya</div><div>\nye  </div>');
      expect(await t.$eval('text=yA', outer), '<div>ya</div>');
      expect(await t.$('text="yA"'), isNull);
      expect(await t.$('text= "ya"'), isNull);
    });

    test('should search for a substring without quotes', () async {
      await t.page.setContent('<div>textwithsubstring</div>');
      expect(await t.$eval('text=with', outer), '<div>textwithsubstring</div>');
      expect(await t.$('text="with"'), isNull);
    });

    test('should skip head, script and style', () async {
      await t.page.setContent('''
    <head>
      <title>title</title>
      <script>var script</script>
      <style>.style {}</style>
    </head>
    <body>
      <script>var script</script>
      <style>.style {}</style>
      <div>title script style</div>
    </body>''');
      final head = (await t.$('head'))!;
      final title = (await t.$('title'))!;
      final script = (await t.$('body script'))!;
      final style = (await t.$('body style'))!;
      for (final text in ['title', 'script', 'style']) {
        expect(await t.$eval('text=$text', 'e => e.nodeName'), 'DIV');
        expect(
            await t.$$eval(
                'text=$text', "els => els.map(e => e.nodeName).join('|')"),
            'DIV');
        for (final root in [head, title, script, style]) {
          expect(await root.querySelector('text=$text'), isNull);
          expect(
              await root.evalOnSelectorAll('text=$text', 'els => els.length'),
              0);
        }
      }
    });

    test('should match input[type=button|submit|reset]', () async {
      await t.page.setContent(
          '<input type="submit" value="hello"><input type="button" value="world"><input type="reset" value="clear">');
      expect(await t.$eval('text=hello', outer),
          '<input type="submit" value="hello">');
      expect(await t.$eval('text=world', outer),
          '<input type="button" value="world">');
      expect(await t.$eval('text=clear', outer),
          '<input type="reset" value="clear">');
    });

    test('should work for open shadow roots', () async {
      await t.page.goto('${t.server.PREFIX}/deep-shadow.html');
      const text = 'e => e.textContent';
      expect(await t.$eval('text=root1', text), 'Hello from root1');
      expect(await t.$eval('text=root2', text), 'Hello from root2');
      expect(await t.$eval('text=root3', text), 'Hello from root3');
      expect(
          await t.$eval('#root1 >> text=from root3', text), 'Hello from root3');
      expect(await t.$eval('#target >> text=from root2', text),
          'Hello from root2');
      expect(await t.$('text:light=root1'), isNull);
      expect(await t.$('text:light=root2'), isNull);
      expect(await t.$('text:light=root3'), isNull);
    });

    test('should prioritize light dom over shadow dom in the same parent',
        () async {
      await t.page.evaluate('''() => {
    const div = document.createElement('div');
    document.body.appendChild(div);

    div.attachShadow({ mode: 'open' });
    const shadowSpan = document.createElement('span');
    shadowSpan.textContent = 'Hello from shadow';
    div.shadowRoot.appendChild(shadowSpan);

    const lightSpan = document.createElement('span');
    lightSpan.textContent = 'Hello from light';
    div.appendChild(lightSpan);
  }''');
      expect(await t.$eval('div >> text=Hello', 'e => e.textContent'),
          'Hello from light');
    });

    test('should waitForSelector with distributed elements', () async {
      final page = t.page;
      final promise = page.waitForSelector('div >> text=Hello');
      await page.evaluate('''() => {
    const div = document.createElement('div');
    document.body.appendChild(div);

    div.attachShadow({ mode: 'open' });
    const shadowSpan = document.createElement('span');
    shadowSpan.textContent = 'Hello from shadow';
    div.shadowRoot.appendChild(shadowSpan);
    div.shadowRoot.appendChild(document.createElement('slot'));

    const lightSpan = document.createElement('span');
    lightSpan.textContent = 'Hello from light';
    div.appendChild(lightSpan);
  }''');
      final handle = await promise;
      expect(await handle!.textContent(), 'Hello from light');
    });

    test('should match root after >>', () async {
      await t.page.setContent('<section>test</section>');
      expect(await t.$('css=section >> text=test'), isNotNull);
      expect(await t.$('text=test >> text=test'), isNotNull);
    });

    test('should match root after >> with *', () async {
      await t.page.setContent(
          '<button> hello world </button> <button> hellow <span> world </span> </button>');
      expect(
          await t.$$eval(
              '*css=button >> text=hello >> text=world', 'els => els.length'),
          2);
    });

    test('should work with leading and trailing spaces', () async {
      await t.page.setContent('<button> Add widget </button>');
      await expectLocator(t.page.locator('text=Add widget')).toBeVisible();
      await expectLocator(t.page.locator('text= Add widget ')).toBeVisible();
    });

    test('should work with unpaired quotes when not at the start', () async {
      final page = t.page;
      await page.setContent('''
    <div>hello"world<span>yay</span></div>
    <div>hello'world<span>nay</span></div>
    <div>hello`world<span>oh</span></div>
    <div>hello`world<span>oh2</span></div>
  ''');
      expect(await t.$eval('text=lo" >> span', outer), '<span>yay</span>');
      expect(await t.$eval('  text=lo" >> span', outer), '<span>yay</span>');
      expect(await t.$eval('text  =lo" >> span', outer), '<span>yay</span>');
      expect(await t.$eval('text=  lo" >> span', outer), '<span>yay</span>');
      expect(await t.$eval(' text = lo" >> span', outer), '<span>yay</span>');
      expect(await t.$eval('text=o"wor >> span', outer), '<span>yay</span>');

      expect(await t.$eval("text=lo'wor >> span", outer), '<span>nay</span>');
      expect(await t.$eval("text=o' >> span", outer), '<span>nay</span>');

      expect(await t.$eval('text=ello`wor >> span', outer), '<span>oh</span>');
      await expectLocator(page.locator('text=ello`wor').locator('span').first)
          .toHaveText('oh');
      await expectLocator(page.locator('text=ello`wor').locator('span').nth(1))
          .toHaveText('oh2');

      expect(await t.$("text='wor >> span"), isNull);
      expect(await t.$('text=" >> span'), isNull);
      expect(await t.$('text=` >> span'), isNull);
    });

    test('should work with paired quotes in the middle of selector', () async {
      final page = t.page;
      await page.setContent(r'<div>pattern "^-?\d+$"</div>');
      expect(await page.locator(r'div >> text=pattern "^-?\d+$').isVisible(),
          true);
      expect(await page.locator(r'div >> text=pattern "^-?\d+$"').isVisible(),
          true);
      // Should double escape inside quoted text.
      expect(
          await page
              .locator(r"""div >> text='pattern "^-?\\d+$"'""").isVisible(),
          true);
      await expectLocator(page.locator(r'div >> text=pattern "^-?\d+$'))
          .toBeVisible();
      await expectLocator(page.locator(r'div >> text=pattern "^-?\d+$"'))
          .toBeVisible();
      await expectLocator(page.locator(r"""div >> text='pattern "^-?\\d+$"'"""))
          .toBeVisible();
    });

    test('hasText and internal:text should match full node text in strict mode',
        () async {
      final page = t.page;
      await page.setContent('''
    <div id=div1>hello<span>world</span></div>
    <div id=div2>hello</div>
  ''');
      await expectLocator(page.getByText('helloworld', exact: true))
          .toHaveId('div1');
      await expectLocator(page.getByText('hello', exact: true))
          .toHaveId('div2');
      await expectLocator(page.locator('div', hasText: RegExp(r'^helloworld$')))
          .toHaveId('div1');
      await expectLocator(page.locator('div', hasText: RegExp(r'^hello$')))
          .toHaveId('div2');

      await page.setContent('''
    <div id=div1><span id=span1>hello</span>world</div>
    <div id=div2><span id=span2>hello</span></div>
  ''');
      await expectLocator(page.getByText('helloworld', exact: true))
          .toHaveId('div1');
      expect(
          await page
              .getByText('hello', exact: true)
              .evaluateAll('els => els.map(e => e.id)'),
          ['span1', 'span2']);
      await expectLocator(page.locator('div', hasText: RegExp(r'^helloworld$')))
          .toHaveId('div1');
      await expectLocator(page.locator('div', hasText: RegExp(r'^hello$')))
          .toHaveId('div2');
    });
  });
}
