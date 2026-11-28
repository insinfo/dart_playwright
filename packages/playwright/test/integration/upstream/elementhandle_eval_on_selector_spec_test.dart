// Porte de tests/page/elementhandle-eval-on-selector.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-eval-on-selector.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;

    test('should work', () async {
      await page().setContent('<html><body><div class="tweet">'
          '<div class="like">100</div><div class="retweets">10</div>'
          '</div></body></html>');
      final tweet = await $('.tweet');
      expect(await tweet.evalOnSelector('.like', '(node) => node.innerText'),
          '100');
    });

    test('should retrieve content from subtree', () async {
      await page().setContent('<div class="a">not-a-child-div</div>'
          '<div id="myId"><div class="a">a-child-div</div></div>');
      final elementHandle = await $('#myId');
      expect(
          await elementHandle.evalOnSelector('.a', '(node) => node.innerText'),
          'a-child-div');
    });

    test('should throw in case of missing selector', () async {
      await page().setContent(
          '<div class="a">not-a-child-div</div><div id="myId"></div>');
      final elementHandle = await $('#myId');
      final error = await errorOf(
          elementHandle.evalOnSelector('.a', '(node) => node.innerText'));
      expect(
          '$error', contains('Failed to find element matching selector ".a"'));
    });

    test('should work for all', () async {
      await page().setContent('<html><body><div class="tweet">'
          '<div class="like">100</div><div class="like">10</div>'
          '</div></body></html>');
      final tweet = await $('.tweet');
      expect(
          await tweet.evalOnSelectorAll(
              '.like', '(nodes) => nodes.map(n => n.innerText)'),
          ['100', '10']);
    });

    test('should retrieve content from subtree for all', () async {
      await page().setContent('<div class="a">not-a-child-div</div>'
          '<div id="myId"><div class="a">a1-child-div</div>'
          '<div class="a">a2-child-div</div></div>');
      final elementHandle = await $('#myId');
      expect(
          await elementHandle.evalOnSelectorAll(
              '.a', '(nodes) => nodes.map(n => n.innerText)'),
          ['a1-child-div', 'a2-child-div']);
    });

    test('should not throw in case of missing selector for all', () async {
      await page().setContent(
          '<div class="a">not-a-child-div</div><div id="myId"></div>');
      final elementHandle = await $('#myId');
      expect(
          await elementHandle.evalOnSelectorAll(
              '.a', '(nodes) => nodes.length'),
          0);
    });
  });
}
