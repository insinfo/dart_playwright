// Porte de tests/page/elementhandle-wait-for-element-state.spec.ts.
//
// O ElementHandle do porte nao tem waitForElementState; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason = 'API ausente: ElementHandle.waitForElementState';

void main() {
  pageSpecs('elementhandle-wait-for-element-state.spec.ts', (t) {
    test('should wait for visible', () {}, skip: _reason);
    test('should wait for already visible', () {}, skip: _reason);
    test('should timeout waiting for visible', () {}, skip: _reason);
    test('should throw waiting for visible when detached', () {},
        skip: _reason);
    test('should wait for hidden', () {}, skip: _reason);
    test('should wait for already hidden', () {}, skip: _reason);
    test('should wait for hidden when detached', () {}, skip: _reason);
    test('should throw waiting for enabled when detached', () {},
        skip: _reason);
    test('should wait for aria enabled button', () {}, skip: _reason);
    test('should wait for button with an aria-disabled parent', () {},
        skip: _reason);
    test('should wait for stable position', () {}, skip: _reason);
    test('should wait for editable input', () {}, skip: _reason);
  });
}
