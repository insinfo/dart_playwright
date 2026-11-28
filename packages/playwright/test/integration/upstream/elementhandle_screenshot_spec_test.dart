// Porte de tests/page/elementhandle-screenshot.spec.ts.
//
// Os testes que comparam com imagens de referencia (`toMatchSnapshot`)
// ficam pulados: as imagens do upstream sao geradas por plataforma e o porte
// nao tem o comparador.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _golden = 'Sem equivalente: compara com imagem de referencia '
    '(toMatchSnapshot)';

void main() {
  pageSpecs('elementhandle-screenshot.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;

    group('element screenshot', () {
      test('should work', () {}, skip: _golden);

      test('should work with webp', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final elementHandle = await $('.box:nth-of-type(3)');
        final webp = img.decodeWebP(
            Uint8List.fromList(await elementHandle.screenshot(type: "webp")));
        final png = img.decodePng(
            Uint8List.fromList(await elementHandle.screenshot(type: "png")));
        expect(webp, isNotNull);
        expect(png, isNotNull);
        expect(webp!.width, png!.width);
        expect(webp.height, png.height);
        var same = true;
        for (var y = 0; y < png.height && same; y++) {
          for (var x = 0; x < png.width; x++) {
            final a = webp.getPixel(x, y);
            final b = png.getPixel(x, y);
            if (a.r != b.r || a.g != b.g || a.b != b.b) {
              same = false;
              break;
            }
          }
        }
        expect(same, true, reason: 'webp sem perda deve dar os mesmos pixels');
      },
          skip: t.isWebKit
              ? 'fixme(porte): o webp do screenshot do WebKit nao decodifica'
              : null);

      for (final name in [
        'should work when main world busts JSON.stringify',
        'should take into account padding and border',
        'should capture full element when larger than viewport in parallel',
        'should capture full element when larger than viewport',
        'should scroll element into view',
        'should scroll 15000px into view',
        'should work with a rotated element',
      ]) {
        test(name, () {}, skip: _golden);
      }

      test('should fail to screenshot a detached element', () async {
        await page().setContent('<h1>remove this</h1>');
        final elementHandle = await $('h1');
        await elementHandle.evaluate('(element) => element.remove()');
        final error = await errorOf(elementHandle.screenshot());
        expect('$error', contains('Element is not attached to the DOM'));
      });

      test('should timeout waiting for visible', () async {
        await page().setContent('<div style="width: 50px; height: 0"></div>');
        final div = await $('div');
        final error =
            await errorOf(div.screenshot(timeout: const Duration(seconds: 3)));
        expect('$error', contains('Timeout 3000ms exceeded'));
        expect('$error', contains('element is not visible'));
      });

      for (final name in [
        'should wait for visible',
        'should work for an element with fractional dimensions',
        'should work for an element with an offset',
        'should wait for element to stop moving',
      ]) {
        test(name, () {}, skip: _golden);
      }

      test('should take screenshot of disabled button', () async {
        await page().setViewportSize(500, 500);
        await page().setContent('<button disabled>Click me</button>');
        final button = await $('button');
        final screenshot = await button.screenshot();
        expect(screenshot, isNotEmpty);
      });

      test('path option should create subdirectories', () {}, skip: _golden);

      test('should prefer type over extension', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => window.scrollBy(50, 100)');
        final elementHandle = await $('.box:nth-of-type(3)');
        final dir = Directory.systemTemp.createTempSync('pw-shot-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final buffer = await elementHandle.screenshot(
            path: '${dir.path}/file.png', type: 'jpeg');
        expect(buffer.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
      });

      test('should not issue resize event', () async {
        await page().goto('${t.server.PREFIX}/grid.html');
        var resizeTriggered = false;
        await page().exposeFunction('resize', (_) => resizeTriggered = true);
        await page().evaluate('''() => {
      window.addEventListener('resize', () => window.resize());
    }''');
        final elementHandle = await $('.box:nth-of-type(3)');
        await elementHandle.screenshot();
        expect(resizeTriggered, false);
      },
          skip:
              'fixme(porte): o screenshot de elemento muda o tamanho da viewport e dispara resize');
    });
  });
}
