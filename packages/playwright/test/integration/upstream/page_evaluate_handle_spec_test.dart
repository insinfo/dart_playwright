// Porte de tests/page/page-evaluate-handle.spec.ts.
//
// O argumento do `page.evaluate` do porte e JSON: os testes que passam
// handles como argumento ficam pulados.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noArg = 'API ausente: handle como argumento de Page.evaluate';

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
    test('should accept same nested object multiple times', () async {
      final foo = {'x': 1};
      expect(
          await page().evaluate('(x) => x', arg: {
            'foo': foo,
            'bar': [foo],
            'baz': {'foo': foo},
          }),
          {
            'foo': {'x': 1},
            'bar': [
              {'x': 1}
            ],
            'baz': {
              'foo': {'x': 1}
            },
          });
    });
    test('should accept object handle to unserializable value', () {},
        skip: _noArg);
    test('should pass configurable args', () async {
      final result = await page().evaluate('''(arg) => {
    if (arg.foo !== 42)
      throw new Error('Not a 42');
    arg.foo = 17;
    if (arg.foo !== 17)
      throw new Error('Not 17');
    delete arg.foo;
    if (arg.foo === 17)
      throw new Error('Still 17');
    return arg;
  }''', arg: {'foo': 42});
      expect(result, <String, dynamic>{});
    });
    test('should work with primitives', () {}, skip: _noArg);
  });
}
