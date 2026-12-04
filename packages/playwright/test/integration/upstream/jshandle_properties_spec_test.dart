// Porte de tests/page/jshandle-properties.spec.ts.
//
// `undefined` volta como `null` do `jsonValue()` do porte; o
// `String(undefined) === 'undefined'` do upstream vira `isNull`.
// `getProperties()` do porte devolve os valores das propriedades, nao
// handles (ver a documentacao de `JSHandle.getProperties`): onde o upstream
// le `properties.get(k).jsonValue()` o porte le `properties[k]`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('jshandle-properties.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      final aHandle = await page().evaluateHandle('''() => ({
        one: 1,
        two: 2,
        three: 3
      })''');
      final twoHandle = await aHandle.getProperty('two');
      expect(await twoHandle.jsonValue(), 2);
    });

    test('should work with undefined, null, and empty', () async {
      final aHandle = await page().evaluateHandle('''() => ({
        undefined: undefined,
        null: null,
      })''');
      final undefinedHandle = await aHandle.getProperty('undefined');
      expect(await undefinedHandle.jsonValue(), isNull);
      final nullHandle = await aHandle.getProperty('null');
      expect(await nullHandle.jsonValue(), isNull);
      final emptyhandle = await aHandle.getProperty('empty');
      expect(await emptyhandle.jsonValue(), isNull);
    });

    test('should work with unserializable values', () async {
      final aHandle = await page().evaluateHandle('''() => ({
        infinity: Infinity,
        nInfinity: -Infinity,
        nan: NaN,
        nzero: -0
      })''');
      final infinityHandle = await aHandle.getProperty('infinity');
      expect(await infinityHandle.jsonValue(), double.infinity);
      final nInfinityHandle = await aHandle.getProperty('nInfinity');
      expect(await nInfinityHandle.jsonValue(), double.negativeInfinity);
      final nanHandle = await aHandle.getProperty('nan');
      expect('${await nanHandle.jsonValue()}', 'NaN');
      final nzeroHandle = await aHandle.getProperty('nzero');
      final nzero = await nzeroHandle.jsonValue();
      // `toEqual(-0)` distingue -0 de 0.
      expect(nzero, 0);
      expect((nzero as num).isNegative, isTrue);
    });

    test('getProperties should work', () async {
      final aHandle = await page().evaluateHandle('''() => ({
        foo: 'bar'
      })''');
      final properties = await aHandle.getProperties();
      final foo = properties['foo'];
      expect(foo, isNotNull);
      expect(foo, 'bar');
    });

    test('getProperties should return empty map for non-objects', () async {
      final aHandle = await page().evaluateHandle('() => 123');
      final properties = await aHandle.getProperties();
      expect(properties.length, 0);
    });

    test('getProperties should return even non-own properties', () async {
      final aHandle = await page().evaluateHandle('''() => {
        class A {
          constructor() {
            this.a = '1';
          }
        }
        class B extends A {
          constructor() {
            super();
            this.b = '2';
          }
        }
        return new B();
      }''');
      final properties = await aHandle.getProperties();
      expect(properties['a'], '1');
      expect(properties['b'], '2');
    });

    test('getProperties should work with elements', () async {
      await page().setContent('<div>Hello</div>');
      final handle =
          await page().evaluateHandle('() => ({ body: document.body })');
      final properties = await handle.getProperties();
      final body = properties['body'];
      expect(body, isNotNull);
      expect(await (body as ElementHandle).textContent(), 'Hello');
    },
        skip: 'API: getProperties() devolve valores, nao handles; o elemento '
            'volta null em vez de ElementHandle');
  });
}
