// Porte de tests/page/elementhandle-type.spec.ts.
//
// O ElementHandle do porte nao tem type; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason = 'API ausente: ElementHandle.type';

void main() {
  pageSpecs('elementhandle-type.spec.ts', (t) {
    test('should work', () {}, skip: _reason);
    test('should not select existing value', () {}, skip: _reason);
    test('should reset selection when not focused', () {}, skip: _reason);
    test('should not modify selection when focused', () {}, skip: _reason);
    test('should work with number input', () {}, skip: _reason);
  });
}
