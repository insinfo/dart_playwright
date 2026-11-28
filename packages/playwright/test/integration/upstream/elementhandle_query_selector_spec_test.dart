// Porte de tests/page/elementhandle-query-selector.spec.ts.
//
// O ElementHandle do porte nao tem $ nem $$; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason =
    r'API ausente: ElementHandle.querySelector/querySelectorAll ($, $$)';

void main() {
  pageSpecs('elementhandle-query-selector.spec.ts', (t) {
    test('should query existing element', () {}, skip: _reason);
    test('should return null for non-existing element', () {}, skip: _reason);
    test('should work for adopted elements', () {}, skip: _reason);
    test('should query existing elements', () {}, skip: _reason);
    test('should return empty array for non-existing elements', () {},
        skip: _reason);
    test('xpath should query existing element', () {}, skip: _reason);
    test('xpath should return null for non-existing element', () {},
        skip: _reason);
  });
}
