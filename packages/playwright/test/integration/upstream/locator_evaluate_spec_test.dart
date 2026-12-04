// Porte de tests/page/locator-evaluate.spec.ts.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('locator-evaluate.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      await page().setContent(
          '<html><body><div class="tweet"><div class="like">100</div>'
          '<div class="retweets">10</div></div></body></html>');
      final tweet = page().locator('.tweet .like');
      final content = await tweet.evaluate('node => node.innerText');
      expect(content, '100');
    });

    test('should retrieve content from subtree', () async {
      const htmlContent = '<div class="a">not-a-child-div</div>'
          '<div id="myId"><div class="a">a-child-div</div></div>';
      await page().setContent(htmlContent);
      final elementHandle = page().locator('#myId .a');
      final content = await elementHandle.evaluate('node => node.innerText');
      expect(content, 'a-child-div');
    });

    test('should work for all', () async {
      await page().setContent(
          '<html><body><div class="tweet"><div class="like">100</div>'
          '<div class="like">10</div></div></body></html>');
      final tweet = page().locator('.tweet .like');
      final content =
          await tweet.evaluateAll('nodes => nodes.map(n => n.innerText)');
      expect(content, ['100', '10']);
    });

    test('should retrieve content from subtree for all', () async {
      const htmlContent = '<div class="a">not-a-child-div</div>'
          '<div id="myId"><div class="a">a1-child-div</div>'
          '<div class="a">a2-child-div</div></div>';
      await page().setContent(htmlContent);
      final element = page().locator('#myId .a');
      final content =
          await element.evaluateAll('nodes => nodes.map(n => n.innerText)');
      expect(content, ['a1-child-div', 'a2-child-div']);
    });

    test('should not throw in case of missing selector for all', () async {
      const htmlContent =
          '<div class="a">not-a-child-div</div><div id="myId"></div>';
      await page().setContent(htmlContent);
      final element = page().locator('#myId .a');
      final nodesLength = await element.evaluateAll('nodes => nodes.length');
      expect(nodesLength, 0);
    });
  });
}
