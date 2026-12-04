// Porte de tests/page/eval-on-selector.spec.ts.
//
// O `page.$eval` do upstream e `page.evalOnSelector` no porte, e o `page.$`
// e `page.querySelector`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('eval-on-selector.spec.ts', (t) {
    Page page() => t.page;

    Future<dynamic> outerHTML(String selector) =>
        page().evalOnSelector(selector, 'e => e.outerHTML');

    test('should work with css selector', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('css=section', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with id selector', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('id=testAttribute', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with data-test selector', () async {
      await page().setContent(
          '<section data-test=foo id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('data-test=foo', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with data-testid selector', () async {
      await page().setContent(
          '<section data-testid=foo id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('data-testid=foo', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with data-test-id selector', () async {
      await page().setContent(
          '<section data-test-id=foo id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('data-test-id=foo', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with text selector in quotes', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('text="43543"', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with xpath selector', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('xpath=/html/body/section', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should work with text selector', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('text=43543', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should auto-detect css selector', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute = await page().evalOnSelector('section', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should auto-detect css selector with attributes', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute = await page()
          .evalOnSelector('section[id="testAttribute"]', 'e => e.id');
      expect(idAttribute, 'testAttribute');
    });

    test('should auto-detect nested selectors', () async {
      await page().setContent('<div foo=bar><section>43543<span>Hello'
          '<div id=target></div></span></section></div>');
      final idAttribute = await page().evalOnSelector(
          'div[foo=bar] > section >> "Hello" >> div', 'e => e.id');
      expect(idAttribute, 'target');
    });

    test('should accept arguments', () async {
      await page().setContent('<section>hello</section>');
      final text = await page().evalOnSelector(
          'section', '(e, suffix) => e.textContent + suffix',
          arg: ' world!');
      expect(text, 'hello world!');
    });

    test('should accept ElementHandles as arguments', () async {
      await page().setContent('<section>hello</section><div> world</div>');
      final divHandle = await page().querySelector('div');
      final text = await page().evalOnSelector(
          'section', '(e, div) => e.textContent + div.textContent',
          arg: divHandle);
      expect(text, 'hello world');
    });

    test('should throw error if no element is found', () async {
      final error =
          await errorOf(page().evalOnSelector('section', 'e => e.id'));
      expect(error.toString(),
          contains('Failed to find element matching selector "section"'));
    });

    test('should support >> syntax', () async {
      await page().setContent('<section><div>hello</div></section>');
      final text = await page().evalOnSelector(
          'css=section >> css=div', '(e, suffix) => e.textContent + suffix',
          arg: ' world!');
      expect(text, 'hello world!');
    });

    test('should support >> syntax with different engines', () async {
      await page()
          .setContent('<section><div><span>hello</span></div></section>');
      final text = await page().evalOnSelector(
          'xpath=/html/body/section >> css=div >> text="hello"',
          '(e, suffix) => e.textContent + suffix',
          arg: ' world!');
      expect(text, 'hello world!');
    });

    test('should support spaces with >> syntax', () async {
      await page().goto('${t.server.PREFIX}/deep-shadow.html');
      final text = await page().evalOnSelector(
          ' css = div >>css=div>>css   = span  ', 'e => e.textContent');
      expect(text, 'Hello from root2');
    });

    test('should not stop at first failure with >> syntax', () async {
      await page().setContent('<div><span>Next</span><button>Previous</button>'
          '<button>Next</button></div>');
      final html = await outerHTML('button >> "Next"');
      expect(html, '<button>Next</button>');
    });

    test('should support * capture', () async {
      await page().setContent('<section><div><span>a</span></div></section>'
          '<section><div><span>b</span></div></section>');
      expect(await outerHTML('*css=div >> "b"'), '<div><span>b</span></div>');
      expect(await outerHTML('section >> *css=div >> "b"'),
          '<div><span>b</span></div>');
      expect(await outerHTML('css=div >> *text="b"'), '<span>b</span>');
      expect(await page().querySelector('*'), isNotNull);
    });

    test('should throw on multiple * captures', () async {
      final error = await errorOf(outerHTML('*css=div >> *css=span'));
      expect(error.toString(),
          contains('Only one of the selectors can capture using * modifier'));
    });

    test('should throw on malformed * capture', () async {
      final error = await errorOf(outerHTML('*=div'));
      expect(error.toString(),
          contains('Unknown engine "" while parsing selector *=div'));
    });

    test('should work with spaces in css attributes', () async {
      await page().setContent('<div><input placeholder="Select date"></div>');
      expect(await page().waitForSelector('[placeholder="Select date"]'),
          isNotNull);
      expect(await page().waitForSelector("[placeholder='Select date']"),
          isNotNull);
      expect(await page().waitForSelector('input[placeholder="Select date"]'),
          isNotNull);
      expect(await page().waitForSelector("input[placeholder='Select date']"),
          isNotNull);
      expect(
          await page().querySelector('[placeholder="Select date"]'), isNotNull);
      expect(
          await page().querySelector("[placeholder='Select date']"), isNotNull);
      expect(await page().querySelector('input[placeholder="Select date"]'),
          isNotNull);
      expect(await page().querySelector("input[placeholder='Select date']"),
          isNotNull);
      const input = '<input placeholder="Select date">';
      expect(await outerHTML('[placeholder="Select date"]'), input);
      expect(await outerHTML("[placeholder='Select date']"), input);
      expect(await outerHTML('input[placeholder="Select date"]'), input);
      expect(await outerHTML("input[placeholder='Select date']"), input);
      expect(await outerHTML('css=[placeholder="Select date"]'), input);
      expect(await outerHTML("css=[placeholder='Select date']"), input);
      expect(await outerHTML('css=input[placeholder="Select date"]'), input);
      expect(await outerHTML("css=input[placeholder='Select date']"), input);
      expect(await outerHTML('div >> [placeholder="Select date"]'), input);
      expect(await outerHTML("div >> [placeholder='Select date']"), input);
    });

    test('should work with quotes in css attributes', () async {
      await page()
          .setContent('<div><input placeholder="Select&quot;date"></div>');
      expect(await page().querySelector(r'[placeholder="Select\"date"]'),
          isNotNull);
      expect(await page().querySelector('[placeholder=\'Select"date\']'),
          isNotNull);
      await page()
          .setContent('<div><input placeholder="Select &quot; date"></div>');
      expect(await page().querySelector(r'[placeholder="Select \" date"]'),
          isNotNull);
      expect(await page().querySelector('[placeholder=\'Select " date\']'),
          isNotNull);
      await page()
          .setContent('<div><input placeholder="Select&apos;date"></div>');
      expect(await page().querySelector('[placeholder="Select\'date"]'),
          isNotNull);
      expect(await page().querySelector(r"[placeholder='Select\'date']"),
          isNotNull);
      await page()
          .setContent('<div><input placeholder="Select &apos; date"></div>');
      expect(await page().querySelector('[placeholder="Select \' date"]'),
          isNotNull);
      expect(await page().querySelector(r"[placeholder='Select \' date']"),
          isNotNull);
    });

    test('should work with spaces in css attributes when missing', () async {
      final inputPromise =
          page().waitForSelector('[placeholder="Select date"]');
      expect(await page().querySelector('[placeholder="Select date"]'), isNull);
      await page().setContent('<div><input placeholder="Select date"></div>');
      await inputPromise;
    });

    test('should work with quotes in css attributes when missing', () async {
      final inputPromise =
          page().waitForSelector(r'[placeholder="Select\"date"]');
      expect(
          await page().querySelector(r'[placeholder="Select\"date"]'), isNull);
      await page()
          .setContent('<div><input placeholder="Select&quot;date"></div>');
      await inputPromise;
    });

    test('should return complex values', () async {
      await page().setContent('<section id="testAttribute">43543</section>');
      final idAttribute =
          await page().evalOnSelector('css=section', 'e => [{ id: e.id }]');
      expect(idAttribute, [
        {'id': 'testAttribute'}
      ]);
    });
  });
}
