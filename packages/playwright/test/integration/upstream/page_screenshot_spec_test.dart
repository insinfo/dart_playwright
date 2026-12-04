// Porte de tests/page/page-screenshot.spec.ts.
//
// Os testes que comparam com imagens de referencia usam o `toMatchSnapshot`
// de package:playwright_test contra as imagens do upstream, copiadas sem
// mudanca de tests/page/page-screenshot.spec.ts-snapshots; o
// `toHaveScreenshot()` sem nome usa o nome que o upstream gera a partir do
// titulo do teste (`<titulo>-1.png`). O `comparePNGs` de
// tests/config/comparator.ts e o `getComparator('image/png')` do
// playwright_test. Os arquivos de tests/assets que o spec usa (rotate-z.html,
// css-transition.html, webfont/, screenshots/...) foram copiados sem mudanca
// para packages/playwright/test/assets.
//
// Desvios:
// - `page.screenshot` do porte nao tem `timeout`: o teste das fontes usa o
//   `setDefaultTimeout` da pagina, que o upstream usa quando falta a opcao.
// - `window.builtins.Date` vira `Date`: o porte nao instala `builtins`.
// - `testInfo.outputPath` vira um diretorio temporario.
// - Os `it.fail(...)` do upstream (o teste roda e precisa falhar) viram
//   `skip`; nao ha imagem de referencia para esses motores.
import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:playwright/playwright.dart';
import 'package:playwright_test/playwright_test.dart'
    show
        ImageComparatorOptions,
        expectLocator,
        expectPage,
        expectSnapshot,
        getComparator;
import 'package:test/test.dart';

import 'page_specs_server.dart';

bool _equals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// O `comparePNGs` de tests/config/comparator.ts: null quando batem.
Object? _comparePNGs(List<int> actual, List<int> expected,
        {int? maxDiffPixels}) =>
    getComparator('image/png')(
        actual, expected, ImageComparatorOptions(maxDiffPixels: maxDiffPixels));

/// O `utils.isLosslessWebp` de packages/utils/webp/webp.ts.
bool _isLosslessWebp(List<int> buffer) {
  String ascii(int from, int to) =>
      String.fromCharCodes(buffer.sublist(from, to));
  if (buffer.length < 16 || ascii(0, 4) != 'RIFF' || ascii(8, 12) != 'WEBP') {
    return false;
  }
  var offset = 12;
  while (offset + 8 <= buffer.length) {
    final fourcc = ascii(offset, offset + 4);
    if (fourcc == 'VP8L') return true;
    if (fourcc == 'VP8 ') return false;
    final size = ByteData.sublistView(Uint8List.fromList(buffer))
        .getUint32(offset + 4, Endian.little);
    offset += 8 + size + (size & 1);
  }
  return false;
}

void main() {
  pageSpecs('page-screenshot.spec.ts', (t) {
    // O `newContext` do upstream tem viewport padrao de 1280x720, e as
    // imagens dos testes que nao mudam o viewport tem esse tamanho; o do
    // porte nao tem viewport padrao.
    t.contextFactory =
        (browser) => browser.newContext(viewport: (width: 1280, height: 720));
    Page page() => t.page;
    void toMatchSnapshot(List<int> screenshot, String name,
            {int? maxDiffPixels}) =>
        expectSnapshot(screenshot).toMatchSnapshot(
            upstreamSnapshotPath(
                'page-screenshot.spec.ts', name, t.browserName),
            maxDiffPixels: maxDiffPixels);
    // O `verifyViewport` de tests/config/utils.ts.
    Future<void> verifyViewport(int width, int height) async {
      expect(page().viewportSize()!.width, width);
      expect(page().viewportSize()!.height, height);
      expect(await page().evaluate('window.innerWidth'), width);
      expect(await page().evaluate('window.innerHeight'), height);
    }

    String outputPath(String name) {
      final dir = Directory.systemTemp.createTempSync('pw-shot-');
      addTearDown(() => dir.deleteSync(recursive: true));
      return '${dir.path}/$name';
    }

    group('page screenshot', () {
      test('should work @smoke', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page().screenshot();
        toMatchSnapshot(screenshot, 'screenshot-sanity.png');
      });

      String caretContent() => '''
      <!-- Refer to stylesheet from other origin. Accessing this
           stylesheet rules will throw.
      -->
      <link rel=stylesheet href="${t.server.CROSS_PROCESS_PREFIX + '/injectedstyle.css'}">
      <!-- make life harder: define caret color in stylesheet -->
      <style>
        div {
          caret-color: #000 !important;
        }
      </style>
      <div contenteditable="true"></div>
    ''';

      test('should not capture blinking caret by default', () async {
        await page().setContent(caretContent());
        final div = page().locator('div');
        await div.pressSequentially('foo bar');
        final screenshot = await div.screenshot();
        for (var i = 0; i < 10; ++i) {
          // Caret blinking time is set to 500ms.
          // Try to capture variety of screenshots to make
          // sure we don't capture blinking caret.
          await Future<void>.delayed(const Duration(milliseconds: 150));
          final newScreenshot = await div.screenshot();
          expect(_equals(newScreenshot, screenshot), true);
        }
      });

      test('should capture blinking caret if explicitly asked for', () async {
        await page().setContent(caretContent());
        final div = page().locator('div');
        await div.pressSequentially('foo bar');
        final screenshot = await div.screenshot();
        var hasDifferentScreenshots = false;
        for (var i = 0; !hasDifferentScreenshots && i < 10; ++i) {
          // Caret blinking time is set to 500ms.
          // Try to capture variety of screenshots to make
          // sure we capture blinking caret.
          await Future<void>.delayed(const Duration(milliseconds: 150));
          final newScreenshot = await div.screenshot(caret: 'initial');
          hasDifferentScreenshots = !_equals(newScreenshot, screenshot);
        }
        expect(hasDifferentScreenshots, true);
      },
          skip: t.isFirefox
              ? 'browser-level screenshot API in firefox does not capture caret'
              : null);

      test('should capture blinking caret in shadow dom', () async {
        await page().addScriptTag(content: '''
      class CustomElementContainer extends HTMLElement {
        #shadowRoot;
        constructor() {
          super();
          this.#shadowRoot = this.attachShadow({ mode: 'open' });
          this.#shadowRoot.innerHTML = '<custom-element-input-wrapper><input type="text"/></custom-element-input-wrapper>';
        }
      }
      class CustomElementInputWrapper extends HTMLElement {
        #shadowRoot;
        constructor() {
          super();
          this.#shadowRoot = this.attachShadow({ mode: 'open' });
          this.#shadowRoot.innerHTML = '<style>:host { all: initial; }</style><slot/>';
        }
      }
      customElements.define('custom-element-input-wrapper', CustomElementInputWrapper);
      customElements.define('custom-element-container', CustomElementContainer);

      const container = document.createElement('custom-element-container');
      document.body.appendChild(container);''');

        final input = page().locator('input');
        // TODO: click fails in webkit
        await input.focus();

        final screenshot = await input.screenshot();
        var hasDifferentScreenshots = false;
        for (var i = 0; !hasDifferentScreenshots && i < 10; ++i) {
          // Caret blinking time is set to 500ms.
          // Try to capture variety of screenshots to make
          // sure we capture blinking caret.
          await Future<void>.delayed(const Duration(milliseconds: 150));
          final newScreenshot = await input.screenshot(caret: 'hide');
          hasDifferentScreenshots = !_equals(newScreenshot, screenshot);
        }
        expect(hasDifferentScreenshots, false);
      });

      test('should clip rect', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page()
            .screenshot(clip: (x: 50, y: 100, width: 150, height: 100));
        toMatchSnapshot(screenshot, 'screenshot-clip-rect.png');
      });

      test('should clip rect with fullPage', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => window.scrollBy(150, 200)');
        final screenshot = await page().screenshot(
            fullPage: true, clip: (x: 50, y: 100, width: 150, height: 100));
        toMatchSnapshot(screenshot, 'screenshot-clip-rect.png');
      });

      test('should clip elements to the viewport', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page()
            .screenshot(clip: (x: 50, y: 450, width: 1000, height: 100));
        toMatchSnapshot(screenshot, 'screenshot-offscreen-clip.png');
      });

      test('should throw on clip outside the viewport', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshotError = await errorOf(
            page().screenshot(clip: (x: 50, y: 650, width: 100, height: 100)));
        expect(
            '$screenshotError',
            contains(
                'Clipped area is either empty or outside the resulting image'));
      });

      test('should throw on a negative clip size', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshotError = await errorOf(
            page().screenshot(clip: (x: 50, y: 50, width: -100, height: 100)));
        expect('$screenshotError',
            contains('Expected options.clip.width to be greater than 0'));
      });

      test('should run in parallel', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final promises = <Future<List<int>>>[];
        for (var i = 0; i < 3; ++i) {
          promises.add(page()
              .screenshot(clip: (x: 50.0 * i, y: 0, width: 50, height: 50)));
        }
        final screenshots = await Future.wait(promises);
        toMatchSnapshot(screenshots[1], 'grid-cell-1.png');
      });

      test('should take fullPage screenshots', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page().screenshot(fullPage: true);
        toMatchSnapshot(screenshot, 'screenshot-grid-fullpage.png');
      });

      test('should take fullPage screenshots and mask elements outside of it',
          () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page().screenshot(
            fullPage: true, mask: [page().locator('.box').nth(144)]);
        toMatchSnapshot(
            screenshot, 'screenshot-grid-fullpage-mask-outside-viewport.png');
      });

      test('should restore viewport after fullPage screenshot', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final screenshot = await page().screenshot(fullPage: true);
        expect(screenshot, isA<List<int>>());
        await verifyViewport(500, 500);
      });

      const transparencyContent = '''
      <style>
        body { margin: 0 }
        div { width: 300px; height: 100px; }
      </style>
      <div style="background:black"></div>
      <div style="background:white"></div>
      <div style="background:transparent"></div>
    ''';

      test('should allow transparency', () async {
        await page().setViewportSize(300, 300);
        await page().setContent(transparencyContent);
        final screenshot = await page().screenshot(omitBackground: true);
        toMatchSnapshot(screenshot, 'transparent.png');
      }, skip: t.isFirefox ? 'it.fail no upstream (firefox)' : null);

      test('should render white background on jpeg file', () async {
        await page().setViewportSize(300, 300);
        await page().goto(t.server.EMPTY_PAGE);
        final screenshot =
            await page().screenshot(omitBackground: true, type: 'jpeg');
        toMatchSnapshot(screenshot, 'white.jpg');
      });

      test('should produce a valid webp screenshot', () async {
        await page().setViewportSize(300, 300);
        await page().goto(t.server.EMPTY_PAGE);
        await page().evaluate(
            "() => (document.body.style.background = 'rgb(255, 0, 0)')");
        final screenshot = await page().screenshot(type: 'webp');
        toMatchSnapshot(screenshot, 'red.webp');
      });

      test('path option should detect webp', () async {
        await page().setViewportSize(300, 300);
        await page().goto(t.server.EMPTY_PAGE);
        await page().evaluate(
            "() => (document.body.style.background = 'rgb(255, 0, 0)')");
        final path = outputPath('screenshot.webp');
        final screenshot = await page().screenshot(path: path);
        toMatchSnapshot(File(path).readAsBytesSync(), 'red.webp');
        toMatchSnapshot(screenshot, 'red.webp');
      });

      test('quality option should work for webp', () async {
        await page().goto('${t.server.PREFIX}/grid.html');
        final lowQuality = await page().screenshot(type: 'webp', quality: 0);
        final highQuality = await page().screenshot(type: 'webp', quality: 100);
        expect(lowQuality.length, lessThan(highQuality.length));
      },
          skip: t.isWebKit && t.isMac
              ? 'BUG: WebKit no macOS sempre recodifica webp sem perda e ignora quality'
              : null);

      test('webp screenshots should be lossless by default', () async {
        await page().goto('${t.server.PREFIX}/grid.html');
        expect(_isLosslessWebp(await page().screenshot(type: 'webp')), true);
        expect(
            _isLosslessWebp(await page().screenshot(type: 'webp', quality: 80)),
            false);
      },
          skip: t.isWebKit && t.isMac
              ? 'BUG: WebKit no macOS sempre recodifica webp sem perda e ignora quality'
              : null);

      test('should allow transparency with webp', () async {
        await page().setViewportSize(300, 300);
        await page().setContent(transparencyContent);
        final screenshot =
            await page().screenshot(omitBackground: true, type: 'webp');
        final image = img.decodeWebP(Uint8List.fromList(screenshot))!;
        expect(image.width, 300);
        expect(image.height, 300);
        List<int> pixel(int x, int y) {
          final p = image.getPixel(x, y);
          return [p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt()];
        }

        expect(pixel(150, 50), [0, 0, 0, 255]);
        expect(pixel(150, 150), [255, 255, 255, 255]);
        expect(pixel(150, 250)[3], 0);
      }, skip: t.isFirefox ? 'it.fail no upstream (firefox)' : null);

      test('quality option should throw for webp when out of range', () async {
        final error =
            await errorOf(page().screenshot(type: 'webp', quality: 101));
        expect('$error',
            contains('Expected options.quality to be between 0 and 100'));
      });

      test('should work with odd clip size on Retina displays', () async {
        final screenshot =
            await page().screenshot(clip: (x: 0, y: 0, width: 11, height: 11));
        toMatchSnapshot(screenshot, 'screenshot-clip-odd-size.png');
      });

      test('should work for canvas', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/screenshots/canvas.html');
        final screenshot = await page().screenshot();
        // Allow 4 corners to be rendered differently on various platforms/browsers.
        toMatchSnapshot(screenshot, 'screenshot-canvas.png', maxDiffPixels: 4);
      });

      test('should capture canvas changes', () async {
        await page().goto('data:text/html,<canvas></canvas>');
        await page().evaluate('''() => {
      const canvas = document.querySelector('canvas');
      canvas.width = 600;
      canvas.height = 600;
    }''');

        Future<void> addLine(int step) async {
          await page().evaluate('''n => {
        const canvas = document.querySelector('canvas');
        const ctx = canvas.getContext('2d');
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(0, n * 100);
        ctx.lineTo(300, n * 100);
        ctx.stroke();
      }''', arg: step);
        }

        for (var i = 0; i < 3; i++) {
          await addLine(i);
          // With the slight delay WebKit stops reflecting changes in the screenshots on macOS.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final screenshot = await page().screenshot();
          toMatchSnapshot(screenshot, 'canvas-changes-$i.png');
        }
      });

      test('should work for webgl', () async {
        await page().setViewportSize(640, 480);
        await page().goto('${t.server.PREFIX}/screenshots/webgl.html');
        final screenshot = await page().screenshot();
        toMatchSnapshot(screenshot, 'screenshot-webgl.png');
      },
          skip: t.isWebKit && Abi.current() == Abi.macosX64
              ? 'WebGL is not available on Intel macOS - https://bugs.webkit.org/show_bug.cgi?id=278277'
              : t.isFirefox
                  ? 'BUG (intermitente): no Firefox, na suite completa, a captura as '
                      'vezes sai toda branca, antes de o canvas WebGL ser '
                      'composto; passa isolado'
                  : null);

      test('should work for translateZ', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/screenshots/translateZ.html');
        final screenshot = await page().screenshot();
        toMatchSnapshot(screenshot, 'screenshot-translateZ.png');
      });

      test('should work while navigating', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/redirectloop1.html');
        for (var i = 0; i < 10; i++) {
          List<int> screenshot;
          try {
            screenshot = await page().screenshot(fullPage: true);
          } catch (e) {
            if (!'$e'.contains(
                'Cannot take a screenshot while page is navigating')) {
              rethrow;
            }
            screenshot = <int>[];
          }
          expect(screenshot, isA<List<int>>());
        }
      });

      test('should work with iframe in shadow', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid-iframe-in-shadow.html');
        toMatchSnapshot(await page().screenshot(), 'screenshot-iframe.png');
      });

      test('path option should work', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final path = outputPath('screenshot.png');
        await page().screenshot(path: path);
        toMatchSnapshot(File(path).readAsBytesSync(), 'screenshot-sanity.png');
      });

      test('path option should create subdirectories', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        final path = outputPath('these/are/directories/screenshot.png');
        await page().screenshot(path: path);
        toMatchSnapshot(File(path).readAsBytesSync(), 'screenshot-sanity.png');
      });

      test('path option should detect jpeg', () async {
        await page().setViewportSize(300, 300);
        await page().goto(t.server.EMPTY_PAGE);
        final path = outputPath('screenshot.jpg');
        final screenshot =
            await page().screenshot(omitBackground: true, path: path);
        toMatchSnapshot(File(path).readAsBytesSync(), 'white.jpg');
        toMatchSnapshot(screenshot, 'white.jpg');
      });

      test('path option should throw for unsupported mime type', () async {
        // O upstream passa o caminho relativo 'file.txt'; aqui vai para um
        // diretorio temporario, para nao deixar o arquivo no pacote se a
        // captura for gravada.
        final error =
            await errorOf(page().screenshot(path: outputPath('file.txt')));
        expect('$error', contains('path: unsupported mime type "text/plain"'));
      });

      test('quality option should throw for png', () async {
        final error = await errorOf(page().screenshot(quality: 10));
        expect(
            '$error', contains('options.quality is unsupported for the png'));
      });

      test('zero quality option should throw for png', () async {
        final error = await errorOf(page().screenshot(quality: 0, type: 'png'));
        expect(
            '$error', contains('options.quality is unsupported for the png'));
      });

      test('quality option should work for jpeg', () async {
        await page().goto('${t.server.PREFIX}/grid.html');
        final zeroQuality = await page().screenshot(type: 'jpeg', quality: 0);
        final highQuality = await page().screenshot(type: 'jpeg', quality: 100);
        expect(zeroQuality.length, lessThan(highQuality.length));
      });

      test('should prefer type over extension', () async {
        final path = outputPath('file.png');
        final buffer = await page().screenshot(path: path, type: 'jpeg');
        expect([buffer[0], buffer[1], buffer[2]], [0xFF, 0xD8, 0xFF]);
      });

      test('should not issue resize event', () async {
        await page().goto('${t.server.PREFIX}/grid.html');
        var resizeTriggered = false;
        await page().exposeFunction('resize', (_) {
          resizeTriggered = true;
        });
        await page().evaluate('''() => {
      window.addEventListener('resize', () => window.resize());
    }''');
        await page().screenshot();
        expect(resizeTriggered, false);
      });

      test('should work with Array deleted', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        await page().evaluate('() => delete window.Array');
        final screenshot = await page().screenshot(fullPage: true);
        toMatchSnapshot(screenshot, 'screenshot-grid-fullpage.png');
      });

      test('should take fullPage screenshots during navigation', () async {
        await page().setViewportSize(500, 500);
        await page().goto('${t.server.PREFIX}/grid.html');
        Future<void> reloadSeveralTimes() async {
          for (var i = 0; i < 5; ++i) {
            await page().reload();
          }
        }

        Future<void> screenshotSeveralTimes() async {
          for (var i = 0; i < 5; ++i) {
            await page().screenshot(fullPage: true);
          }
        }

        await Future.wait([reloadSeveralTimes(), screenshotSeveralTimes()]);
      }, timeout: const Timeout.factor(3));

      group('mask option', () {
        test('should work', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          toMatchSnapshot(
              await page().screenshot(mask: [page().locator('div').nth(5)]),
              'mask-should-work.png');
        });

        test('should work with locator', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          final bodyLocator = page().locator('body');
          toMatchSnapshot(
              await bodyLocator
                  .screenshot(mask: [page().locator('div').nth(5)]),
              'mask-should-work-with-locator.png');
        });

        test('should work with elementhandle', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          final bodyHandle = (await page().querySelector('body'))!;
          toMatchSnapshot(
              await bodyHandle.screenshot(mask: [page().locator('div').nth(5)]),
              'mask-should-work-with-elementhandle.png');
        });

        test('should mask multiple elements', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          toMatchSnapshot(
              await page().screenshot(mask: [
                page().locator('div').nth(5),
                page().locator('div').nth(12),
              ]),
              'should-mask-multiple-elements.png');
        });

        test('should mask inside iframe', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          await attachFrame(page(), 'frame1', '${t.server.PREFIX}/grid.html');
          await page().addStyleTag(content: 'iframe { border: none; }');
          toMatchSnapshot(
              await page().screenshot(mask: [
                page().locator('div').nth(5),
                page().frameLocator('#frame1').locator('div').nth(12),
              ]),
              'should-mask-inside-iframe.png');
        });

        test('should mask in parallel', () async {
          await page().setViewportSize(500, 500);
          await attachFrame(page(), 'frame1', '${t.server.PREFIX}/grid.html');
          await attachFrame(page(), 'frame2', '${t.server.PREFIX}/grid.html');
          await page().addStyleTag(content: 'iframe { border: none; }');
          final screenshots = await Future.wait([
            page().screenshot(
                mask: [page().frameLocator('#frame1').locator('div').nth(1)]),
            page().screenshot(
                mask: [page().frameLocator('#frame2').locator('div').nth(3)]),
          ]);
          toMatchSnapshot(screenshots[0], 'should-mask-in-parallel-1.png');
          toMatchSnapshot(screenshots[1], 'should-mask-in-parallel-2.png');
        });

        test('should remove mask after screenshot', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          final screenshot1 = await page().screenshot();
          await page().screenshot(mask: [page().locator('div').nth(1)]);
          final screenshot2 = await page().screenshot();
          expect(_equals(screenshot1, screenshot2), true);
        });

        test('should work when subframe has stalled navigation', () async {
          final routeReady = Completer<Route>();
          await page().route('**/subframe.html', (route) {
            // Stalling subframe.
            if (!routeReady.isCompleted) routeReady.complete(route);
          });

          await page().goto(t.server.EMPTY_PAGE);
          final done =
              page().setContent("<iframe src='/subframe.html'></iframe>");
          final route = await routeReady.future;

          await page().screenshot(mask: [page().locator('non-existent')]);
          await route.fulfill(body: '');
          await done;
        });

        test('should work when subframe used document.open after a weird url',
            () async {
          await page().goto(t.server.EMPTY_PAGE);
          await page().evaluate('''() => {
        const iframe = document.createElement('iframe');
        iframe.src = 'javascript:hi';
        document.body.appendChild(iframe);
        iframe.contentDocument.open();
        iframe.contentDocument.write('Hello');
        iframe.contentDocument.close();
      }''');
          await page().screenshot(mask: [page().locator('non-existent')]);
        });

        test('should work when mask color is not pink #F0F', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          toMatchSnapshot(
              await page().screenshot(
                  mask: [page().locator('div').nth(5)], maskColor: '#00FF00'),
              'mask-color-should-work.png');
        });

        test('should hide elements based on attr', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          await page().locator('div').nth(5).evaluate('''element => {
        element.setAttribute('data-test-screenshot', 'hide');
      }''');
          toMatchSnapshot(
              await page().screenshot(style: '''[data-test-screenshot="hide"] {
          visibility: hidden;
        }'''), 'hide-should-work.png');
          final visibility = await page()
              .locator('div')
              .nth(5)
              .evaluate('element => element.style.visibility');
          expect(visibility, '');
        });

        test('should remove elements based on attr', () async {
          await page().setViewportSize(500, 500);
          await page().goto('${t.server.PREFIX}/grid.html');
          await page().locator('div').nth(5).evaluate('''element => {
        element.setAttribute('data-test-screenshot', 'remove');
      }''');
          toMatchSnapshot(
              await page()
                  .screenshot(style: '''[data-test-screenshot="remove"] {
          display: none;
        }'''),
              'remove-should-work.png');
          final display = await page()
              .locator('div')
              .nth(5)
              .evaluate('element => element.style.display');
          expect(display, '');
        });
      });
    });

    group('page screenshot animations', () {
      test('should not capture infinite css animation', () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        final div = page().locator('div');
        final screenshot = await div.screenshot(animations: 'disabled');
        for (var i = 0; i < 10; ++i) {
          await rafraf(page());
          final newScreenshot = await div.screenshot(animations: 'disabled');
          expect(_equals(newScreenshot, screenshot), true);
        }
      });

      test('should not capture pseudo element css animation', () async {
        await page().goto('${t.server.PREFIX}/rotate-pseudo.html');
        final div = page().locator('div');
        final screenshot = await div.screenshot(animations: 'disabled');
        for (var i = 0; i < 10; ++i) {
          await rafraf(page());
          final newScreenshot = await div.screenshot(animations: 'disabled');
          expect(_equals(newScreenshot, screenshot), true);
        }
      });

      test('should not capture css animations in shadow DOM', () async {
        await page().goto('${t.server.PREFIX}/rotate-z-shadow-dom.html');
        final screenshot = await page().screenshot(animations: 'disabled');
        for (var i = 0; i < 4; ++i) {
          await rafraf(page());
          final newScreenshot = await page().screenshot(animations: 'disabled');
          expect(_equals(newScreenshot, screenshot), true);
        }
      });

      test('should stop animations that happen right before screenshot',
          () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        // Stop rotating bar.
        await page().evalOnSelector(
            'div', "el => el.style.setProperty('animation', 'none')");
        // O upstream passa `__testHookBeforeScreenshot`, que tira o
        // `animation: none` logo antes da captura; o porte nao tem o gancho.
        final buffer1 = await page().screenshot(animations: 'disabled');
        await rafraf(page());
        final buffer2 = await page().screenshot(animations: 'disabled');
        expect(_comparePNGs(buffer1, buffer2), isNull);
      },
          skip: 'API: page.screenshot nao tem o gancho de teste '
              '__testHookBeforeScreenshot');

      test('should resume infinite animations', () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        await page().screenshot(animations: 'disabled');
        final buffer1 = await page().screenshot();
        await rafraf(page());
        final buffer2 = await page().screenshot();
        expect(_comparePNGs(buffer1, buffer2, maxDiffPixels: 50), isNotNull);
      });

      test('should not capture infinite web animations', () async {
        await page().goto('${t.server.PREFIX}/web-animation.html');
        final div = page().locator('div');
        final screenshot = await div.screenshot(animations: 'disabled');
        for (var i = 0; i < 10; ++i) {
          await rafraf(page());
          final newScreenshot = await div.screenshot(animations: 'disabled');
          expect(_equals(newScreenshot, screenshot), true);
        }
        // Should resume infinite web animation.
        final buffer1 = await page().screenshot();
        await rafraf(page());
        final buffer2 = await page().screenshot();
        expect(_comparePNGs(buffer1, buffer2, maxDiffPixels: 50), isNotNull);
      });

      test('should fire transitionend for finite transitions', () async {
        await page().goto('${t.server.PREFIX}/css-transition.html');
        final div = page().locator('div');
        await div.evaluate('''el => {
      el.addEventListener('transitionend', () => window['__TRANSITION_END'] = true, false);
    }''');

        // make sure transition is actually running
        {
          final screenshot1 = await page().screenshot();
          await rafraf(page());
          final screenshot2 = await page().screenshot();
          expect(_equals(screenshot1, screenshot2), false);
        }

        // Make a screenshot that finishes all finite animations.
        final screenshot1 = await div.screenshot(animations: 'disabled');
        await rafraf(page());
        // Make sure finite transition is not restarted.
        final screenshot2 = await div.screenshot(animations: 'allow');
        expect(_equals(screenshot1, screenshot2), true);

        expect(await page().evaluate("() => window['__TRANSITION_END']"), true);
      });

      test(
          'should capture screenshots after layoutchanges in transitionend event',
          () async {
        await page().goto('${t.server.PREFIX}/css-transition.html');
        final div = page().locator('div');
        await div.evaluate('''el => {
      el.addEventListener('transitionend', () => {
        const time = Date.now();
        // Block main thread for 200ms, emulating heavy layout.
        while (Date.now() - time < 200) {}
        const h1 = document.createElement('h1');
        h1.textContent = 'woof-woof';
        document.body.append(h1);
      }, false);
    }''');

        // make sure transition is actually running
        {
          final screenshot1 = await page().screenshot();
          await rafraf(page());
          final screenshot2 = await page().screenshot();
          expect(_equals(screenshot1, screenshot2), false);
        }

        // 1. Make a screenshot that finishes all finite animations
        //    and triggers layout.
        final screenshot1 = await page().screenshot(animations: 'disabled');

        // 2. Make a second screenshot after h1 is on screen.
        await expectLocator(page().locator('h1')).toBeVisible();
        await expectLocator(page().locator('h1')).toHaveText('woof-woof');
        final screenshot2 = await page().screenshot();

        // 3. Make sure both screenshots are equal, meaning that
        //    first screenshot actually was taken after transitionend
        //    changed layout.
        expect(_equals(screenshot1, screenshot2), true);
      });

      test('should not change animation with playbackRate equal to 0',
          () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        await page().evaluate('''async () => {
      window.animation = document.getAnimations()[0];
      await window.animation.ready;
      window.animation.updatePlaybackRate(0);
      await window.animation.ready;
      window.animation.currentTime = 500;
    }''');
        final screenshot1 = await page().screenshot(animations: 'disabled');
        await rafraf(page());
        final screenshot2 = await page().screenshot(animations: 'disabled');
        expect(_equals(screenshot1, screenshot2), true);
        expect(await page().evaluate('''() => ({
      playbackRate: window.animation.playbackRate,
      currentTime: window.animation.currentTime,
    })'''), {'playbackRate': 0, 'currentTime': 500});
      });

      test('should trigger particular events for css transitions', () async {
        await page().goto('${t.server.PREFIX}/css-transition.html');
        final div = page().locator('div');
        await div.evaluate('''async el => {
      window._EVENTS = [];
      el.addEventListener('transitionend', () => {
        window._EVENTS.push('transitionend');
        console.log('transitionend');
      }, false);
      const animation = el.getAnimations()[0];
      animation.oncancel = () => window._EVENTS.push('oncancel');
      animation.onfinish = () => window._EVENTS.push('onfinish');
      animation.onremove = () => window._EVENTS.push('onremove');
      await animation.ready;
    }''');
        await Future.wait([
          page().screenshot(animations: 'disabled'),
          page().waitForConsoleMessage(
              predicate: (msg) => msg.text() == 'transitionend'),
        ]);
        expect(await page().evaluate('() => window._EVENTS'),
            ['onfinish', 'transitionend']);
      });

      test('should trigger particular events for INfinite css animation',
          () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        final div = page().locator('div');
        await div.evaluate('''async el => {
      window._EVENTS = [];
      el.addEventListener('animationcancel', () => {
        window._EVENTS.push('animationcancel');
        console.log('animationcancel');
      }, false);
      const animation = el.getAnimations()[0];
      animation.oncancel = () => window._EVENTS.push('oncancel');
      animation.onfinish = () => window._EVENTS.push('onfinish');
      animation.onremove = () => window._EVENTS.push('onremove');
      await animation.ready;
    }''');
        await Future.wait([
          page().screenshot(animations: 'disabled'),
          page().waitForConsoleMessage(
              predicate: (msg) => msg.text() == 'animationcancel'),
        ]);
        expect(await page().evaluate('() => window._EVENTS'),
            ['oncancel', 'animationcancel']);
      });

      test('should trigger particular events for finite css animation',
          () async {
        await page().goto('${t.server.PREFIX}/rotate-z.html');
        final div = page().locator('div');
        await div.evaluate('''async el => {
      window._EVENTS = [];
      // Make CSS animation to be finite.
      el.style.setProperty('animation-iteration-count', '1000');
      el.addEventListener('animationend', () => {
        window._EVENTS.push('animationend');
        console.log('animationend');
      }, false);
      const animation = el.getAnimations()[0];
      animation.oncancel = () => window._EVENTS.push('oncancel');
      animation.onfinish = () => window._EVENTS.push('onfinish');
      animation.onremove = () => window._EVENTS.push('onremove');
      await animation.ready;
    }''');
        // Ensure CSS animation is finite.
        expect(
            await div.evaluate(
                'async el => Number.isFinite(el.getAnimations()[0].effect.getComputedTiming().endTime)'),
            true);
        await Future.wait([
          page().waitForConsoleMessage(
              predicate: (msg) => msg.text() == 'animationend'),
          page().screenshot(animations: 'disabled'),
        ]);
        expect(await page().evaluate('() => window._EVENTS'),
            ['onfinish', 'animationend']);
      });

      test('should wait for fonts to load', () async {
        await page().setViewportSize(500, 500);
        final fontRequest = Completer<void>();
        final release = Completer<void>();
        // Stall font loading.
        t.server.setRoute('/webfont/iconfont.woff2', (request, response) async {
          if (!fontRequest.isCompleted) fontRequest.complete();
          await release.future;
          await t.server.serveFile(request.raw);
        });
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        await page().goto('${t.server.PREFIX}/webfont/webfont.html',
            // 'load' will not happen if webfont is pending
            waitUntil: WaitUntilState.domcontentloaded);

        // Make sure screenshot times out while webfont is stalled.
        final error = await errorOf(
            page().screenshot(timeout: const Duration(milliseconds: 200)));
        expect('$error', contains('waiting for fonts to load...'));
        expect('$error', contains('Timeout 200ms exceeded'));

        await fontRequest.future;
        release.complete();
        final iconsScreenshot = await page().screenshot();
        toMatchSnapshot(iconsScreenshot, 'screenshot-web-font.png',
            maxDiffPixels: 50);
      },
          skip: t.isWindows
              ? 'fixme no upstream (windows): requer imagens proprias do Windows'
              : null);
    });

    test('should throw if screenshot size is too large', () async {
      const maxSize = 32767;
      {
        await page().setContent(
            "<style>body {margin: 0; padding: 0;}</style><div style='min-height: ${maxSize}px; background: red;'></div>");
        final result = await page().screenshot(fullPage: true);
        expect(result, isNotEmpty);
      }
      {
        await page().setContent(
            "<style>body {margin: 0; padding: 0;}</style><div style='min-height: ${maxSize + 1}px; background: red;'></div>");
        Object? exception;
        try {
          await page().screenshot(fullPage: true);
        } catch (e) {
          exception = e;
        }
        if (t.isFirefox || (t.isWebKit && !t.isMac)) {
          expect('$exception',
              contains('Cannot take screenshot larger than 32767'));
        }
      }
    });

    test('page screenshot should capture css transform', () async {
      await page().setContent('''
    <style>
    .container {
      width: 150px;
      height: 150px;
      margin: 75px 0 0 75px;
      border: none;
    }

    .cube {
      width: 100%;
      height: 100%;
      perspective: 550px;
      perspective-origin: 150% 150%;
    }

    .face {
      display: block;
      position: absolute;
      width: 100px;
      height: 100px;
      border: none;
    }

    .right {
      background: rgba(196, 0, 0, 0.7);
      transform: rotateY(70deg);
    }

    </style>
    <div class="container">
      <div class="cube showbf">
        <div class="face right"></div>
      </div>
    </div>
  ''');

      await expectPage(page()).toHaveScreenshot(upstreamSnapshotPath(
          'page-screenshot.spec.ts',
          'page-screenshot-should-capture-css-transform-1.png',
          t.browserName));
    }, skip: t.isWebKit ? 'fixme no upstream (webkit)' : null);

    test('should capture css box-shadow', () async {
      await page().setContent(
          '<div style="box-shadow: red 10px 10px 10px; width: 50px; height: 50px;"></div>');
      await expectPage(page()).toHaveScreenshot(upstreamSnapshotPath(
          'page-screenshot.spec.ts',
          'should-capture-css-box-shadow-1.png',
          t.browserName));
    });
  });
}
