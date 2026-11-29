// Porte de tests/page/page-evaluate-handle.spec.ts.
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-evaluate-handle.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      final windowHandle = await page().evaluateHandle('() => window');
      expect(windowHandle, isNotNull);
    });

    test('should accept object handle as an argument', () async {
      final navigatorHandle = await page().evaluateHandle('() => navigator');
      final text =
          await page().evaluate('(e) => e.userAgent', arg: navigatorHandle);
      expect(text, contains('Mozilla'));
    });

    test('should accept object handle to primitive types', () async {
      final aHandle = await page().evaluateHandle('() => 5');
      expect(
          await page().evaluate('(e) => Object.is(e, 5)', arg: aHandle), true);
    });

    test('should accept nested handle', () async {
      final foo = await page().evaluateHandle("() => ({ x: 1, y: 'foo' })");
      final result =
          await page().evaluate('({ foo }) => foo', arg: {'foo': foo});
      expect(result, {'x': 1, 'y': 'foo'});
    });

    test('should accept nested window handle', () async {
      final foo = await page().evaluateHandle('() => window');
      final result = await page()
          .evaluate('({ foo }) => foo === window', arg: {'foo': foo});
      expect(result, true);
    });

    test('should accept multiple nested handles', () async {
      final foo = await page().evaluateHandle("() => ({ x: 1, y: 'foo' })");
      final bar = await page().evaluateHandle('() => 5');
      final baz = await page().evaluateHandle("() => (['baz'])");
      final result = await page().evaluate('(x) => JSON.stringify(x)', arg: {
        'a1': {'foo': foo},
        'a2': {
          'bar': bar,
          'arr': [
            {'baz': baz}
          ]
        },
      });
      expect(jsonDecode(result as String), {
        'a1': {
          'foo': {'x': 1, 'y': 'foo'}
        },
        'a2': {
          'bar': 5,
          'arr': [
            {
              'baz': ['baz']
            }
          ]
        },
      });
    });

    test('should accept same handle multiple times', () async {
      final foo = await page().evaluateHandle('() => 1');
      expect(
          await page().evaluate('(x) => x', arg: {
            'foo': foo,
            'bar': [foo],
            'baz': {'foo': foo},
          }),
          {
            'foo': 1,
            'bar': [1],
            'baz': {'foo': 1},
          });
    });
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
    test('should accept object handle to unserializable value', () async {
      final aHandle = await page().evaluateHandle('() => Infinity');
      expect(
          await page().evaluate('(e) => Object.is(e, Infinity)', arg: aHandle),
          true);
    });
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
    test('should work with primitives', () async {
      final aHandle = await page().evaluateHandle('''() => {
    window['FOO'] = 123;
    return window;
  }''');
      expect(await page().evaluate("(e) => e['FOO']", arg: aHandle), 123);
    });
  });
}
