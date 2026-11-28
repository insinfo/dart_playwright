// Porte de tests/page/elementhandle-screenshot.spec.ts.
//
// O ElementHandle do porte nao tem screenshot; todos os testes ficam pulados.
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _reason = 'API ausente: ElementHandle.screenshot';

void main() {
  pageSpecs('elementhandle-screenshot.spec.ts', (t) {
    test('should work', () {}, skip: _reason);
    test('should work with webp', () {}, skip: _reason);
    test('should work when main world busts JSON.stringify', () {},
        skip: _reason);
    test('should take into account padding and border', () {}, skip: _reason);
    test('should capture full element when larger than viewport in parallel',
        () {},
        skip: _reason);
    test('should capture full element when larger than viewport', () {},
        skip: _reason);
    test('should scroll element into view', () {}, skip: _reason);
    test('should scroll 15000px into view', () {}, skip: _reason);
    test('should work with a rotated element', () {}, skip: _reason);
    test('should fail to screenshot a detached element', () {}, skip: _reason);
    test('should timeout waiting for visible', () {}, skip: _reason);
    test('should wait for visible', () {}, skip: _reason);
    test('should work for an element with fractional dimensions', () {},
        skip: _reason);
    test('should work for an element with an offset', () {}, skip: _reason);
    test('should wait for element to stop moving', () {}, skip: _reason);
    test('should take screenshot of disabled button', () {}, skip: _reason);
    test('path option should create subdirectories', () {}, skip: _reason);
    test('should prefer type over extension', () {}, skip: _reason);
    test('should not issue resize event', () {}, skip: _reason);
  });
}
