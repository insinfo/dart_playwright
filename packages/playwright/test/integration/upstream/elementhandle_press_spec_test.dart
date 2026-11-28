// Porte de tests/page/elementhandle-press.spec.ts.
//
// O ElementHandle do porte nao tem press; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason = 'API ausente: ElementHandle.press';

void main() {
  pageSpecs('elementhandle-press.spec.ts', (t) {
    test('should work', () {}, skip: _reason);
    test('should not select existing value', () {}, skip: _reason);
    test('should reset selection when not focused', () {}, skip: _reason);
    test('should not modify selection when focused', () {}, skip: _reason);
    test('should work with number input', () {}, skip: _reason);
  });
}
