// Porte de tests/page/expect-with-snapshot.spec.ts.
//
// Os `expect(locator).toX(..., { timeout })` do upstream sao os
// `expectLocator`/`expectPage` de package:playwright_test; o erro de uma
// assertion e o `ExpectError`, e o `error.matcherResult.ariaSnapshot` do
// upstream e o `matcherResult.ariaSnapshot` dele.
import 'package:playwright_test/playwright_test.dart'
    show ExpectError, expectLocator, expectPage;
import 'package:test/test.dart';

import 'page_specs_server.dart';

Future<ExpectError> expectErrorOf(Future<void> future) async =>
    await errorOf(future) as ExpectError;

const ms1000 = Duration(milliseconds: 1000);

void main() {
  pageSpecs('expect-with-snapshot.spec.ts', (t) {
    group('containment matchers print full element subtree', () {
      test('toHaveText failure includes full element subtree', () async {
        final page = t.page;
        await page
            .setContent('<section id=node><h1>Title</h1><p>Body</p></section>');
        final error = await expectErrorOf(expectLocator(page.locator('#node'))
            .toHaveText('nope', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('heading "Title"'));
        expect(snapshot, contains('paragraph'));
        expect(snapshot, contains('Body'));
      });

      test('toContainText failure includes full element subtree', () async {
        final page = t.page;
        await page
            .setContent('<section id=node><h1>Title</h1><p>Body</p></section>');
        final error = await expectErrorOf(expectLocator(page.locator('#node'))
            .toContainText('nope', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('heading "Title"'));
        expect(snapshot, contains('Body'));
      });
    });

    group('property matchers print only the element line', () {
      test('toBeChecked failure prints just the input', () async {
        final page = t.page;
        await page.setContent(
            '<label><input id=cb type=checkbox> a checkbox</label>');
        final error = await expectErrorOf(
            expectLocator(page.locator('#cb')).toBeChecked(timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('checkbox'));
      });

      test('toHaveAttribute failure clips descendant subtree', () async {
        final page = t.page;
        await page.setContent('<ul id=lst><li><h2>HeadingMarker</h2>'
            '<p>BodyMarker</p></li></ul>');
        final error = await expectErrorOf(expectLocator(page.locator('#lst'))
            .toHaveAttribute('data-x', 'yes', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('list'));
        expect(snapshot, contains('listitem'));
        // Property matcher caps depth at 1 — content inside the listitem
        // (depth 2) must not appear.
        expect(snapshot, isNot(contains('HeadingMarker')));
        expect(snapshot, isNot(contains('BodyMarker')));
      });

      test('toHaveRole failure prints just the element line', () async {
        final page = t.page;
        await page.setContent('<button id=btn>Hi<span>nested</span></button>');
        final error = await expectErrorOf(expectLocator(page.locator('#btn'))
            .toHaveRole('link', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('button'));
      });

      test('toHaveValue failure prints the input element', () async {
        final page = t.page;
        await page.setContent('<input id=inp value="actual">');
        final error = await expectErrorOf(expectLocator(page.locator('#inp'))
            .toHaveValue('expected', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('textbox'));
      });

      test('toHaveCSS failure prints the element line', () async {
        final page = t.page;
        await page
            .setContent('<button id=btn style="color: red">Press</button>');
        final error = await expectErrorOf(expectLocator(page.locator('#btn'))
            .toHaveCSS('color', 'rgb(0, 0, 0)', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('button'));
      });
    });

    group('hidden or missing elements print full page snapshot', () {
      test('toBeVisible on hidden element prints full page snapshot', () async {
        final page = t.page;
        await page.setContent('''
      <div id=hidden style="display: none"><span>secret</span></div>
      <main><h1>Page Heading</h1></main>
    ''');
        final error = await expectErrorOf(expectLocator(page.locator('#hidden'))
            .toBeVisible(timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        // Page-wide context, not the empty hidden element snapshot.
        expect(snapshot, contains('heading "Page Heading"'));
      });

      test('toBeVisible on missing element prints full page snapshot',
          () async {
        final page = t.page;
        await page.setContent('<header><h1>Hello</h1></header>');
        final error = await expectErrorOf(
            expectLocator(page.locator('#nope')).toBeVisible(timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('heading "Hello"'));
      });

      test('toHaveText on missing element prints full page snapshot', () async {
        final page = t.page;
        await page.setContent('<main><h1>Hello</h1></main>');
        final error = await expectErrorOf(
            expectLocator(page.locator('#missing'))
                .toHaveText('x', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('heading "Hello"'));
      });

      test('toHaveTitle failure prints full page snapshot', () async {
        final page = t.page;
        await page.setContent(
            '<title>Right</title><main><h1>Body Heading</h1></main>');
        final error = await expectErrorOf(
            expectPage(page).toHaveTitle('Wrong', timeout: ms1000));
        final snapshot = error.matcherResult.ariaSnapshot;
        expect(snapshot, contains('heading "Body Heading"'));
      });
    });

    group('matchers that should not include an aria snapshot', () {
      test('toHaveCount failure has no aria snapshot', () async {
        final page = t.page;
        await page.setContent('<ul><li>a</li><li>b</li></ul>');
        final error = await expectErrorOf(
            expectLocator(page.locator('li')).toHaveCount(5, timeout: ms1000));
        expect(error.matcherResult.ariaSnapshot, isNull);
      });

      test('toHaveText with array has no aria snapshot', () async {
        final page = t.page;
        await page.setContent('<ul><li>x</li><li>y</li></ul>');
        final error = await expectErrorOf(expectLocator(page.locator('li'))
            .toHaveText(['a', 'b', 'c'], timeout: ms1000));
        expect(error.matcherResult.ariaSnapshot, isNull);
      });

      test('toMatchAriaSnapshot failure has no extra aria snapshot', () async {
        final page = t.page;
        await page.setContent('<button id=btn>Y</button>');
        final error = await expectErrorOf(expectLocator(page.locator('#btn'))
            .toMatchAriaSnapshot('- button "X"', timeout: ms1000));
        expect(error.matcherResult.ariaSnapshot, isNull);
      });
    });
  });
}
