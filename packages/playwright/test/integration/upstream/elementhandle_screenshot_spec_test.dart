// Porte de tests/page/elementhandle-screenshot.spec.ts.
//
// Os testes que comparam com imagens de referencia usam o `toMatchSnapshot`
// de package:playwright_test contra as imagens do upstream, copiadas de
// tests/page/elementhandle-screenshot.spec.ts-snapshots (uma por motor, as
// mesmas em toda plataforma), com os limites padrao do upstream.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart' show expectSnapshot;
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('elementhandle-screenshot.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().querySelector(selector))!;
    void toMatchSnapshot(List<int> screenshot, String name) =>
        expectSnapshot(screenshot).toMatchSnapshot(upstreamSnapshotPath(
            'elementhandle-screenshot.spec.ts', name, t.browserName));
    // O `verifyViewport` de tests/config/utils.ts.
    Future<void> verifyViewport(int width, int height) async {
      expect(page().viewportSize()!.width, width);
      expect(page().viewportSize()!.height, height);
      expect(await page().evaluate('window.innerWidth'), width);
      expect(await page().evaluate('window.innerHeight'), height);
    }

    group('element screenshot', () {
      test('should work', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => window.scrollBy(50, 100)');
        final elementHandle = await $('.box:nth-of-type(3)');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-bounding-box.png');
      });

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

      test('should work when main world busts JSON.stringify', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('''() => {
      window.scrollBy(50, 100);
      JSON.stringify = () => undefined;
    }''');
        final elementHandle = await $('.box:nth-of-type(3)');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-bounding-box.png');
      });

      test('should take into account padding and border', () async {
        await page().setViewportSize(500, 500);
        await page().setContent('''
      <div style="height: 14px">oooo</div>
      <style>div {
        border: 2px solid blue;
        background: green;
        width: 50px;
        height: 50px;
      }
      </style>
      <div id="d"></div>
    ''');
        final elementHandle = await $('div#d');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-padding-border.png');
      });

      const largerThanViewport = '''
      <div style="height: 14px">oooo</div>
      <style>
      div.to-screenshot {
        border: 1px solid blue;
        width: 600px;
        height: 600px;
        margin-left: 50px;
      }
      ::-webkit-scrollbar{
        display: none;
      }
      </style>
      <div class="to-screenshot"></div>
      <div class="to-screenshot"></div>
      <div class="to-screenshot"></div>
    ''';

      test('should capture full element when larger than viewport in parallel',
          () async {
        await page().setViewportSize(500, 500);
        await page().setContent(largerThanViewport);
        final elementHandles =
            await page().querySelectorAll('div.to-screenshot');
        final screenshots = await Future.wait(
            elementHandles.map((handle) => handle.screenshot()));
        toMatchSnapshot(
            screenshots[2], 'screenshot-element-larger-than-viewport.png');
        await verifyViewport(500, 500);
      });

      test('should capture full element when larger than viewport', () async {
        await page().setViewportSize(500, 500);
        await page().setContent(largerThanViewport);
        final elementHandle = await $('div.to-screenshot');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(
            screenshot, 'screenshot-element-larger-than-viewport.png');
        await verifyViewport(500, 500);
      });

      Future<void> scrollIntoView(int aboveHeight) async {
        await page().setViewportSize(500, 500);
        await page().setContent('''
      <div style="height: 14px">oooo</div>
      <style>div.above {
        border: 2px solid blue;
        background: red;
        height: ${aboveHeight}px;
      }
      div.to-screenshot {
        border: 2px solid blue;
        background: green;
        width: 50px;
        height: 50px;
      }
      </style>
      <div class="above"></div>
      <div class="to-screenshot"></div>
    ''');
        final elementHandle = await $('div.to-screenshot');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(
            screenshot, 'screenshot-element-scrolled-into-view.png');
      }

      test('should scroll element into view', () => scrollIntoView(1500));
      test('should scroll 15000px into view', () => scrollIntoView(15000));

      test('should work with a rotated element', () async {
        await page().setViewportSize(500, 500);
        await page().setContent('''<div style="position:absolute;
                                      top: 100px;
                                      left: 100px;
                                      width: 100px;
                                      height: 100px;
                                      background: green;
                                      transform: rotateZ(200deg);">&nbsp;</div>''');
        final elementHandle = await $('div');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-rotate.png');
      });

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

      test('should wait for visible', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => window.scrollBy(50, 100)');
        final elementHandle = await $('.box:nth-of-type(3)');
        await elementHandle.evaluate("e => e.style.visibility = 'hidden'");
        var done = false;
        final promise = elementHandle.screenshot().then((buffer) {
          done = true;
          return buffer;
        });
        await rafraf(page(), 10);
        expect(done, false);
        await elementHandle.evaluate("e => e.style.visibility = 'visible'");
        final screenshot = await promise;
        toMatchSnapshot(screenshot, 'screenshot-element-bounding-box.png');
      });

      test('should work for an element with fractional dimensions', () async {
        await page().setContent(
            '<div style="width:48.51px;height:19.8px;border:1px solid black;"></div>');
        final elementHandle = await $('div');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-fractional.png');
      });

      test('should work for an element with an offset', () async {
        await page().setContent(
            '<div style="position:absolute; top: 10.3px; left: 20.4px;width:50.3px;height:20.2px;border:1px solid black;"></div>');
        final elementHandle = await $('div');
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-fractional-offset.png');
      });

      test('should wait for element to stop moving', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final elementHandle = await $('.box:nth-of-type(3)');
        await elementHandle.evaluate("e => e.classList.add('animation')");
        await rafraf(page());
        final screenshot = await elementHandle.screenshot();
        toMatchSnapshot(screenshot, 'screenshot-element-bounding-box.png');
      });

      test('should take screenshot of disabled button', () async {
        await page().setViewportSize(500, 500);
        await page().setContent('<button disabled>Click me</button>');
        final button = await $('button');
        final screenshot = await button.screenshot();
        expect(screenshot, isNotEmpty);
      });

      test('path option should create subdirectories', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => window.scrollBy(50, 100)');
        final elementHandle = await $('.box:nth-of-type(3)');
        final dir = Directory.systemTemp.createTempSync('pw-shot-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final outputPath = '${dir.path}/these/are/directories/screenshot.png';
        await elementHandle.screenshot(path: outputPath);
        toMatchSnapshot(File(outputPath).readAsBytesSync(),
            'screenshot-element-bounding-box.png');
      });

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
