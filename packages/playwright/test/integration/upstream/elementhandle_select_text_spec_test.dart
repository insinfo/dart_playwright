// Porte de tests/page/elementhandle-select-text.spec.ts.
//
// O ElementHandle do porte nao tem selectText; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason = 'API ausente: ElementHandle.selectText';

void main() {
  pageSpecs('elementhandle-select-text.spec.ts', (t) {
    test('should select textarea', () {}, skip: _reason);
    test('should select input', () {}, skip: _reason);
    test('should select plain div', () {}, skip: _reason);
    test('should timeout waiting for invisible element', () {}, skip: _reason);
    test('should wait for visible', () {}, skip: _reason);
  });
}
