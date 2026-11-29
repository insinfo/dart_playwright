// Porte de tests/page/elementhandle-bounding-box.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

Map<String, num> _box(BoundingBox? b) =>
    {'x': b!.x, 'y': b.y, 'width': b.width, 'height': b.height};

void main() {
  pageSpecs('elementhandle-bounding-box.spec.ts', (t) {
    Page page() => t.page;
    Future<ElementHandle> $(String selector) async =>
        (await page().mainFrame().querySelector(selector))!;

    test('should work', () async {
      await page().setViewportSize(500, 500);
      await page().goto('${t.server.PREFIX}/grid.html');
      final elementHandle = await $('.box:nth-of-type(13)');
      expect(_box(await elementHandle.boundingBox()),
          {'x': 100, 'y': 50, 'width': 50, 'height': 50});
    });

    test('should handle nested frames', () async {
      await page().setViewportSize(616, 500);
      await page().goto('${t.server.PREFIX}/frames/nested-frames.html');
      final nestedFrame =
          page().frameLocator('[name="2frames"]').frameLocator('[name=dos]');
      final elementHandle = await nestedFrame.locator('div').elementHandle();
      expect(_box(await elementHandle.boundingBox()),
          {'x': 24, 'y': 224, 'width': 268, 'height': 18});
    });

    test('should get frame box', () async {
      await page().setViewportSize(250, 250);
      await page().setContent('''<style>
  body {
      display: flex;
      height: 500px;
      margin: 0px;
  }
  body iframe {
      flex-shrink: 1;
      border: 0;
      background-color: green;
  }
  </style>
  <iframe></iframe>
  ''');
      final elementHandle = await $('iframe');
      expect(_box(await elementHandle.boundingBox()),
          {'x': 0, 'y': 0, 'width': 300, 'height': 500});
    });

    test('should handle scroll offset and click', () async {
      await page().setContent('''
    <style>* { margin: 0; padding: 0; }</style>
    <div style="width:8000px; height:8000px;">
      <div id=target style="width:20px; height:20px; margin-left:230px; margin-top:340px;"
        onclick="window.__clicked = true">
      </div>
    </div>
  ''');
      final elementHandle = await $('#target');
      final box1 = await elementHandle.boundingBox();
      await page().evaluate('() => window.scrollBy(200, 300)');
      final box2 = await elementHandle.boundingBox();
      expect(_box(box1), {'x': 230, 'y': 340, 'width': 20, 'height': 20});
      expect(_box(box2), {'x': 30, 'y': 40, 'width': 20, 'height': 20});
      await page().mouse.click(box2!.x + 10, box2.y + 10);
      expect(await page().evaluate('() => window["__clicked"]'), true);
    });

    test('should return null for invisible elements', () async {
      await page().setContent('<div style="display:none">hi</div>');
      final element = await $('div');
      expect(await element.boundingBox(), isNull);
    });

    test('should get bounding box of element inside a cross-origin iframe',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <div style="height:120px"></div>
    <iframe style="border:0;margin-left:30px;width:300px;height:200px" src="${t.server.CROSS_PROCESS_PREFIX}/input/button.html"></iframe>
  ''');
      final frame = page().frames()[1];
      final button = (await frame.waitForSelector('button'))!;
      final iframeBox = (await (await $('iframe')).boundingBox())!;
      final inner = await button.evaluate(
              '(b) => { const r = b.getBoundingClientRect(); return { x: r.left, y: r.top }; }')
          as Map;
      final box = (await button.boundingBox())!;
      expect(box.x.round(), (iframeBox.x + (inner['x'] as num)).round());
      expect(box.y.round(), (iframeBox.y + (inner['y'] as num)).round());
    });

    test('should force a layout', () async {
      await page().setViewportSize(500, 500);
      await page()
          .setContent('<div style="width: 100px; height: 100px">hello</div>');
      final elementHandle = await $('div');
      await elementHandle
          .evaluate("(element) => element.style.height = '200px'");
      expect(_box(await elementHandle.boundingBox()),
          {'x': 8, 'y': 8, 'width': 100, 'height': 200});
    });

    test('should work with SVG nodes', () async {
      await page().setContent('''
      <svg xmlns="http://www.w3.org/2000/svg" width="500" height="500">
        <rect id="theRect" x="30" y="50" width="200" height="300"></rect>
      </svg>
    ''');
      final element = await $('#therect');
      final pwBoundingBox = await element.boundingBox();
      final webBoundingBox = await element.evaluate('''(e) => {
    const rect = e.getBoundingClientRect();
    return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
  }''');
      expect(_box(pwBoundingBox), webBoundingBox);
    });

    test('should work when inline box child is outside of viewport', () async {
      await page().setContent('''
      <style>
      i {
        position: absolute;
        top: -1000px;
      }
      body {
        margin: 0;
        font-size: 12px;
      }
      </style>
      <span><i>woof</i><b>doggo</b></span>
    ''');
      final handle = await $('span');
      final box = await handle.boundingBox();
      final web = await handle.evaluate('''(e) => {
    const rect = e.getBoundingClientRect();
    return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
  }''') as Map;
      Map<String, int> round(Map<String, num> b) =>
          b.map((k, v) => MapEntry(k, (v * 100).round()));
      expect(round(_box(box)),
          round(web.map((k, v) => MapEntry(k as String, v as num))));
    });
  });
}
