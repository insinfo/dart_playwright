// Porte de tests/page/page-evaluate-handle.spec.ts.
//
// Quase todo o spec passa handles e objetos como argumento de
// `page.evaluate`, que o porte nao recebe; so o primeiro teste roda.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noArg = 'API ausente: argumento em Page.evaluate';

void main() {
  pageSpecs('page-evaluate-handle.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      final windowHandle = await page().evaluateHandle('() => window');
      expect(windowHandle, isNotNull);
    });

    test('should accept object handle as an argument', () {}, skip: _noArg);
    test('should accept object handle to primitive types', () {}, skip: _noArg);
    test('should accept nested handle', () {}, skip: _noArg);
    test('should accept nested window handle', () {}, skip: _noArg);
    test('should accept multiple nested handles', () {}, skip: _noArg);
    test('should accept same handle multiple times', () {}, skip: _noArg);
    test('should accept same nested object multiple times', () {},
        skip: _noArg);
    test('should accept object handle to unserializable value', () {},
        skip: _noArg);
    test('should pass configurable args', () {}, skip: _noArg);
    test('should work with primitives', () {}, skip: _noArg);
  });
}
