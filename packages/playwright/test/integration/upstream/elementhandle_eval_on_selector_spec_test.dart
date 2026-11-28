// Porte de tests/page/elementhandle-eval-on-selector.spec.ts.
//
// O ElementHandle do porte nao tem $eval nem $$eval; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason =
    r'API ausente: ElementHandle.evalOnSelector/evalOnSelectorAll ($eval, $$eval)';

void main() {
  pageSpecs('elementhandle-eval-on-selector.spec.ts', (t) {
    test('should work', () {}, skip: _reason);
    test('should retrieve content from subtree', () {}, skip: _reason);
    test('should throw in case of missing selector', () {}, skip: _reason);
    test('should work for all', () {}, skip: _reason);
    test('should retrieve content from subtree for all', () {}, skip: _reason);
    test('should not throw in case of missing selector for all', () {},
        skip: _reason);
  });
}
