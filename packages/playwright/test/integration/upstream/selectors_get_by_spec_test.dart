// Ported from upstream tests/page/selectors-get-by.spec.ts.
//
// `playwright.selectors.setTestIdAttribute` is the top-level
// [setTestIdAttribute] in this port.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream.dart';

Future<List<String>> _outer(Locator locator) async =>
    ((await locator.evaluateAll('els => els.map(e => e.outerHTML)')) as List)
        .cast<String>();

Future<List<String>> _texts(Locator locator) async =>
    ((await locator.evaluateAll('els => els.map(e => e.textContent)')) as List)
        .cast<String>();

void main() {
  upstreamSpec('selectors-get-by.spec.ts', (t) {
    tearDown(() => setTestIdAttribute('data-testid'));

    test('getByTestId should work', () async {
      final page = t.page;
      await page
          .setContent('<div><div data-testid="Hello">Hello world</div></div>');
      await expectLocator(page.getByTestId('Hello')).toHaveText('Hello world');
      await expectLocator(page.mainFrame().getByTestId('Hello'))
          .toHaveText('Hello world');
      await expectLocator(page.locator('div').getByTestId('Hello'))
          .toHaveText('Hello world');
    });

    test('getByTestId with custom testId should work', () async {
      final page = t.page;
      await page.setContent(
          '<div><div data-my-custom-testid="Hello">Hello world</div></div>');
      setTestIdAttribute('data-my-custom-testid');
      await expectLocator(page.getByTestId('Hello')).toHaveText('Hello world');
      await expectLocator(page.mainFrame().getByTestId('Hello'))
          .toHaveText('Hello world');
      await expectLocator(page.locator('div').getByTestId('Hello'))
          .toHaveText('Hello world');
    });

    test('getByTestId with comma-separated testIdAttributes should match any',
        () async {
      final page = t.page;
      await page.setContent('''
    <section>
      <div data-pw="Hello">first</div>
      <div data-ti="Hello">second</div>
      <div data-testid="Hello">third</div>
    </section>
  ''');
      setTestIdAttribute('data-pw,data-ti');
      await expectLocator(page.getByTestId('Hello')).toHaveCount(2);
      await expectLocator(page.getByTestId('Hello'))
          .toHaveText(['first', 'second']);
      await expectLocator(page.mainFrame().getByTestId('Hello'))
          .toHaveCount(2);
      await expectLocator(page.locator('section').getByTestId('Hello'))
          .toHaveCount(2);
    });

    test('getByTestId should escape id', () async {
      await t.page.setContent(
          '<div><div data-testid=\'He"llo\'>Hello world</div></div>');
      await expectLocator(t.page.getByTestId('He"llo'))
          .toHaveText('Hello world');
    });

    test('getByTestId should work for regex', () async {
      final page = t.page;
      await page
          .setContent('<div><div data-testid="Hello">Hello world</div></div>');
      await expectLocator(page.getByTestId(RegExp('He[l]*o')))
          .toHaveText('Hello world');
      await expectLocator(page.mainFrame().getByTestId('Hello'))
          .toHaveText('Hello world');
      await expectLocator(page.locator('div').getByTestId('Hello'))
          .toHaveText('Hello world');
    });

    test('getByText should work', () async {
      final page = t.page;
      await page.setContent('<div>yo</div><div>ya</div><div>\nye  </div>');
      expect(await page.getByText('ye').evaluate('e => e.outerHTML'),
          contains('>\nye  </div>'));
      expect(await page.getByText(RegExp('ye')).evaluate('e => e.outerHTML'),
          contains('>\nye  </div>'));
      expect(await page.getByText(RegExp('e')).evaluate('e => e.outerHTML'),
          contains('>\nye  </div>'));

      await page.setContent('<div> ye </div><div>ye</div>');
      expect(
          await page
              .getByText('ye', exact: true)
              .first
              .evaluate('e => e.outerHTML'),
          contains('> ye </div>'));

      await page.setContent('<div>Hello world</div><div>Hello</div>');
      expect(
          await page
              .getByText('Hello', exact: true)
              .evaluate('e => e.outerHTML'),
          contains('>Hello</div>'));
    });

    test('getByLabel should work', () async {
      final page = t.page;
      await page.setContent(
          '<div><label for=target>Name</label><input id=target type=text></div>');
      expect(await page.getByText('Name').evaluate('e => e.nodeName'), 'LABEL');
      expect(
          await page.getByLabel('Name').evaluate('e => e.nodeName'), 'INPUT');
      expect(
          await page
              .mainFrame()
              .getByLabel('Name')
              .evaluate('e => e.nodeName'),
          'INPUT');
      expect(
          await page
              .locator('div')
              .getByLabel('Name')
              .evaluate('e => e.nodeName'),
          'INPUT');
    });

    test('getByLabel should work with nested elements', () async {
      final page = t.page;
      await page.setContent(
          '<label for=target>Last <span>Name</span></label><input id=target type=text>');

      await expectLocator(page.getByLabel('last name'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByLabel('st na'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByLabel('Name'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByLabel('Last Name', exact: true))
          .toHaveAttribute('id', 'target');
      await expectLocator(
              page.getByLabel(RegExp(r'Last\s+name', caseSensitive: false)))
          .toHaveAttribute('id', 'target');

      expect(await page.getByLabel('Last', exact: true).elementHandles(),
          isEmpty);
      expect(await page.getByLabel('last name', exact: true).elementHandles(),
          isEmpty);
      expect(await page.getByLabel('Name', exact: true).elementHandles(),
          isEmpty);
      expect(await page.getByLabel('what?').elementHandles(), isEmpty);
      expect(await page.getByLabel(RegExp('last name')).elementHandles(),
          isEmpty);
    });

    test('getByLabel should work with multiply-labelled input', () async {
      final page = t.page;
      await page.setContent(
          '<label for=target>Name</label><input id=target type=text><label for=target>First or Last</label>');
      expect(await page.getByLabel('Name').evaluate('e => e.id'), 'target');
      expect(await page.getByLabel('First or Last').evaluate('e => e.id'),
          'target');
    });

    test('getByLabel should work with ancestor label and multiple controls',
        () async {
      await t.page.setContent(
          '<label>Name<button id=target>Click me</button><input type=text></label>');
      expect(await t.page.getByLabel('Name').evaluate('e => e.id'), 'target');
    });

    test('getByLabel should work with ancestor label and for', () async {
      await t.page.setContent('''
    <label for=target>Name<input type=text id=nontarget></label>
    <input type=text id=target>
  ''');
      expect(await t.page.getByLabel('Name').evaluate('e => e.id'), 'target');
    });

    test('getByLabel should work with aria-labelledby', () async {
      await t.page.setContent(
          '<label id=name-label>Name</label><button aria-labelledby=name-label>Click me</button>');
      expect(await t.page.getByLabel('Name').evaluate('e => e.textContent'),
          'Click me');
    });

    test('getByLabel should prioritize aria-labelledby over native label',
        () async {
      await t.page.setContent('''
    <label id=name-label>Name</label>
    <label>Wrong<button aria-labelledby=name-label>Click me</button></label>
  ''');
      expect(await t.page.getByLabel('Name').evaluate('e => e.textContent'),
          'Click me');
    });

    test('getByLabel should work with aria-label', () async {
      await t.page.setContent('<input id=target aria-label="Name">');
      expect(await t.page.getByLabel('Name').evaluate('e => e.id'), 'target');
    });

    test('getByLabel should ignore empty aria-label', () async {
      await t.page.setContent(
          '<label for=target>Last Name</label><input id=target type=text aria-label>');
      expect(await t.page.getByLabel('Last Name').evaluate('e => e.id'),
          'target');
    });

    test('getByLabel should prioritize aria-labelledby over aria-label',
        () async {
      await t.page.setContent(
          '<label id=other-label>Other</label><input id=target aria-label="Name" aria-labelledby=other-label>');
      expect(await t.page.getByLabel('Other').evaluate('e => e.id'), 'target');
    });

    for (final (name, attr) in [
      ('getByPlaceholder should work', 'placeholder'),
      ('getByAltText should work', 'alt'),
      ('getByTitle should work', 'title'),
    ]) {
      test(name, () async {
        final page = t.page;
        await page.setContent('''<div>
    <input $attr='Hello'>
    <input $attr='Hello World'>
  </div>''');
        Locator by(LocatorFactory root, Pattern text, {bool exact = false}) =>
            switch (attr) {
              'placeholder' => root.getByPlaceholder(text, exact: exact),
              'alt' => root.getByAltText(text, exact: exact),
              _ => root.getByTitle(text, exact: exact),
            };
        await expectLocator(by(page.mainFrame(), 'hello')).toHaveCount(2);
        await expectLocator(by(page.mainFrame(), 'Hello', exact: true))
            .toHaveCount(1);
        await expectLocator(
                by(page.mainFrame(), RegExp('wor', caseSensitive: false)))
            .toHaveCount(1);
        await expectLocator(by(page.locator('div'), 'hello')).toHaveCount(2);
      });
    }

    test('getBy escaping', () async {
      final page = t.page;
      await page.setContent('''<label id=label for=control>Hello my
wo"rld</label><input id=control />''');
      await t.evalOnSelector('input', r'''input => {
    input.setAttribute('placeholder', 'hello my\nwo"rld');
    input.setAttribute('title', 'hello my\nwo"rld');
    input.setAttribute('alt', 'hello my\nwo"rld');
  }''');
      await expectLocator(page.getByText('hello my\nwo"rld'))
          .toHaveAttribute('id', 'label');
      await expectLocator(page.getByText('hello       my     wo"rld'))
          .toHaveAttribute('id', 'label');
      await expectLocator(page.getByLabel('hello my\nwo"rld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByPlaceholder('hello my\nwo"rld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByAltText('hello my\nwo"rld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByTitle('hello my\nwo"rld'))
          .toHaveAttribute('id', 'control');

      await page.setContent('''<label id=label for=control>Hello my
world</label><input id=control />''');
      await t.evalOnSelector('input', r'''input => {
    input.setAttribute('placeholder', 'hello my\nworld');
    input.setAttribute('title', 'hello my\nworld');
    input.setAttribute('alt', 'hello my\nworld');
  }''');
      await expectLocator(page.getByText('hello my\nworld'))
          .toHaveAttribute('id', 'label');
      await expectLocator(page.getByText('hello        my    world'))
          .toHaveAttribute('id', 'label');
      await expectLocator(page.getByLabel('hello my\nworld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByPlaceholder('hello my\nworld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByAltText('hello my\nworld'))
          .toHaveAttribute('id', 'control');
      await expectLocator(page.getByTitle('hello my\nworld'))
          .toHaveAttribute('id', 'control');

      await page.setContent('<div id=target title="my title">Text here</div>');
      const short = Duration(milliseconds: 500);
      // JS 'my t\itle' is 'my title'; 'my t\\itle' and 'my t\\\itle' are
      // 'my t\itle'; 'my t\\\\itle' is 'my t\\itle'.
      await expectLocator(page.getByTitle('my title', exact: true),
              timeout: short)
          .toHaveCount(1);
      await expectLocator(page.getByTitle(r'my t\itle', exact: true),
              timeout: short)
          .toHaveCount(0);
      await expectLocator(page.getByTitle(r'my t\\itle', exact: true),
              timeout: short)
          .toHaveCount(0);

      await page.setContent(
          '<label for=target>foo &gt;&gt; bar</label><input id=target>');
      await t.evalOnSelector('input', '''input => {
    input.setAttribute('placeholder', 'foo >> bar');
    input.setAttribute('title', 'foo >> bar');
    input.setAttribute('alt', 'foo >> bar');
  }''');
      expect(await page.getByText('foo >> bar').textContent(), 'foo >> bar');
      await expectLocator(page.locator('label')).toHaveText('foo >> bar');
      await expectLocator(page.getByText('foo >> bar'))
          .toHaveText('foo >> bar');
      expect(await page.getByText(RegExp('foo >> bar')).textContent(),
          'foo >> bar');
      await expectLocator(page.getByLabel('foo >> bar'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByLabel(RegExp('foo >> bar')))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByPlaceholder('foo >> bar'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByAltText('foo >> bar'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByTitle('foo >> bar'))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByPlaceholder(RegExp('foo >> bar')))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByAltText(RegExp('foo >> bar')))
          .toHaveAttribute('id', 'target');
      await expectLocator(page.getByTitle(RegExp('foo >> bar')))
          .toHaveAttribute('id', 'target');
    });

    test('getByRole escaping', () async {
      final page = t.page;
      await page.setContent('''
    <a href="https://playwright.dev">issues 123</a>
    <a href="https://playwright.dev">he llo 56</a>
    <button>Click me</button>
  ''');
      expect(await _outer(page.getByRole('button')),
          ['<button>Click me</button>']);
      expect(await _outer(page.getByRole('link')), [
        '<a href="https://playwright.dev">issues 123</a>',
        '<a href="https://playwright.dev">he llo 56</a>',
      ]);
      expect(await _outer(page.getByRole('link', name: 'issues 123')),
          ['<a href="https://playwright.dev">issues 123</a>']);
      expect(await _outer(page.getByRole('link', name: 'sues')),
          ['<a href="https://playwright.dev">issues 123</a>']);
      expect(await _outer(page.getByRole('link', name: '  he    \n  llo ')),
          ['<a href="https://playwright.dev">he llo 56</a>']);
      expect(await _outer(page.getByRole('button', name: 'issues')), isEmpty);

      expect(
          await _outer(page.getByRole('link', name: 'sues', exact: true)),
          isEmpty);
      expect(
          await _outer(
              page.getByRole('link', name: '   he \n llo 56 ', exact: true)),
          ['<a href="https://playwright.dev">he llo 56</a>']);

      expect(
          await _outer(page.getByRole('button', name: 'Click me', exact: true)),
          ['<button>Click me</button>']);
      // JS 'Click \me' is 'Click me'; 'Click \\me' and 'Click \\\me' are
      // 'Click \me'; 'Click \\\\me' is 'Click \\me'.
      expect(
          await _outer(page.getByRole('button', name: r'Click \me', exact: true)),
          isEmpty);
      expect(
          await _outer(
              page.getByRole('button', name: r'Click \\me', exact: true)),
          isEmpty);
    });

    test('getByRole should accept regexp with v flag', () async {},
        skip: 'sem equivalente em Dart: RegExp nao tem a flag v');

    test('getByRole with description', () async {
      final page = t.page;
      await page.setContent('''
    <div role="alert" aria-label="Upload successful" aria-description="File doc-2025.pdf was uploaded successfully">Alert 1</div>
    <div role="alert" aria-label="Upload successful" aria-description="File report-2026.pdf was uploaded successfully">Alert 2</div>
    <div role="alert" aria-label="Invalid file" aria-description="File demo.doc has an invalid file format">Alert 3</div>
  ''');
      expect(await _texts(page.getByRole('alert', description: 'doc-2025')),
          ['Alert 1']);
      expect(await _texts(page.getByRole('alert', description: 'report-2026')),
          ['Alert 2']);
      expect(
          await _texts(page.getByRole('alert',
              name: 'Upload successful', description: 'doc-2025')),
          ['Alert 1']);
      expect(
          await _texts(page.getByRole('alert',
              name: 'Upload successful', description: 'report-2026')),
          ['Alert 2']);
      expect(
          await _texts(page.getByRole('alert',
              name: 'Invalid file', description: 'doc-2025')),
          isEmpty);
      expect(
          await _texts(
              page.getByRole('alert', description: 'doc-2025', exact: true)),
          isEmpty);
      expect(
          await _texts(page.getByRole('alert',
              description: 'File doc-2025.pdf was uploaded successfully',
              exact: true)),
          ['Alert 1']);
      expect(
          await _texts(
              page.getByRole('alert', description: RegExp(r'report-\d+'))),
          ['Alert 2']);
      expect(
          await _texts(page.getByRole('alert',
              description: RegExp(r'uploaded successfully$'))),
          ['Alert 1', 'Alert 2']);
    });

    test('getByRole with description via aria-describedby', () async {
      final page = t.page;
      await page.setContent('''
    <button aria-describedby="desc1">Submit</button>
    <span id="desc1">Submits the form data</span>
    <button aria-describedby="desc2">Submit</button>
    <span id="desc2">Saves as draft</span>
  ''');
      expect(
          await _texts(page.getByRole('button',
              name: 'Submit', description: 'form data')),
          ['Submit']);
      expect(
          await _texts(
              page.getByRole('button', name: 'Submit', description: 'draft')),
          ['Submit']);
    });

    test('getByRole with description via title fallback', () async {
      final page = t.page;
      await page.setContent('''
    <button title="Submits the form">Submit</button>
    <button title="Resets the form">Reset</button>
  ''');
      expect(await _texts(page.getByRole('button', description: 'Submits')),
          ['Submit']);
      expect(await _texts(page.getByRole('button', description: 'Resets')),
          ['Reset']);
    });

    test('getByRole with description whitespace normalization', () async {
      await t.page.setContent('''
    <div role="alert" aria-description="File  doc-2025.pdf   was uploaded   successfully">Alert</div>
  ''');
      expect(
          await _texts(t.page.getByRole('alert',
              description: '  doc-2025.pdf \n was  uploaded ')),
          ['Alert']);
    });
  });
}
