// Porte de tests/page/jshandle-json-value.spec.ts.
//
// A data volta como `DateTime`; o `toJSON()` do upstream e o
// `toUtc().toIso8601String()` dela.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('jshandle-json-value.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      final aHandle = await page().evaluateHandle("() => ({ foo: 'bar' })");
      final json = await aHandle.jsonValue();
      expect(json, {'foo': 'bar'});
    });

    test('should work with dates', () async {
      final dateHandle = await page()
          .evaluateHandle("() => new Date('2017-09-26T00:00:00.000Z')");
      final date = await dateHandle.jsonValue();
      expect((date as DateTime).toUtc().toIso8601String(),
          '2017-09-26T00:00:00.000Z');
    });

    test('should handle circular objects', () async {
      final handle = await page().evaluateHandle('const a = {}; a.b = a; a');
      final value = await handle.jsonValue();
      // `toEqual` de um objeto que aponta para si mesmo: `a.b` e o proprio
      // `a`.
      expect(value, isA<Map>());
      expect(identical((value as Map)['b'], value), isTrue);
      expect(value.keys, ['b']);
    });
  });
}
