// Porte de tests/page/wheel.spec.ts.
//
// O `it.skip(isAndroid)` do upstream nao se aplica: o porte nao roda no
// Android.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `listenForWheelEvents` do upstream.
Future<void> _listenForWheelEvents(Page page, String selector) =>
    page.evaluate('''selector => {
    document.querySelector(selector).addEventListener('wheel', event => {
      const e = event;
      window['lastEvent'] = {
        deltaX: e.deltaX,
        deltaY: e.deltaY,
        clientX: e.clientX,
        clientY: e.clientY,
        deltaMode: e.deltaMode,
        ctrlKey: e.ctrlKey,
        shiftKey: e.shiftKey,
        altKey: e.altKey,
        metaKey: e.metaKey,
      };
    }, { passive: false });
  }''', arg: selector);

Map<String, Object> _event({
  num deltaX = 0,
  num deltaY = 0,
  required num clientX,
  required num clientY,
  bool shiftKey = false,
}) =>
    {
      'deltaX': deltaX,
      'deltaY': deltaY,
      'clientX': clientX,
      'clientY': clientY,
      'deltaMode': 0,
      'ctrlKey': false,
      'shiftKey': shiftKey,
      'altKey': false,
      'metaKey': false,
    };

void main() {
  pageSpecs('wheel.spec.ts', (t) {
    Page page() => t.page;

    // O `beforeAll` do upstream: o Chromium no macOS escala deltaX/deltaY pelo
    // fator de escala do host (crbug.com/1324819, playwright#7362), entao os
    // deltas nao sao comparados ali.
    bool ignoreDelta() => t.isChromium && t.isMac;

    Future<void> expectEvent(Map<String, Object> expected) async {
      Object? received;
      await expectPoll(() async {
        received = await page().evaluate('window.lastEvent');
        return received;
      }, isNotNull);
      final actual = Map<String, Object?>.from(received! as Map);
      final wanted = Map<String, Object?>.from(expected);
      if (ignoreDelta()) {
        for (final m in [actual, wanted]) {
          m.remove('deltaX');
          m.remove('deltaY');
        }
      }
      expect(actual, equals(wanted));
    }

    test('should dispatch wheel events @smoke', () async {
      await page()
          .setContent('<div style="width: 5000px; height: 5000px;"></div>');
      await page().mouse.move(50, 60);
      await _listenForWheelEvents(page(), 'div');
      await page().mouse.wheel(0, 100);
      await page().waitForFunction('window.scrollY === 100');
      await expectEvent(_event(deltaY: 100, clientX: 50, clientY: 60));
    });

    test('should dispatch wheel events after popup was opened @smoke',
        () async {
      await page().setContent('''
    <div style="width: 5000px; height: 5000px;"></div>
  ''');
      await page().mouse.move(50, 60);
      await _listenForWheelEvents(page(), 'div');
      await Future.wait([
        page().waitForPopup(),
        page().evaluate("() => window.open('')"),
      ]);
      await page().mouse.wheel(0, 100);
      await page().waitForFunction('window.scrollY === 100');
      await expectEvent(_event(deltaY: 100, clientX: 50, clientY: 60));
    });

    test('should dispatch wheel event on svg element', () async {
      // https://github.com/microsoft/playwright/issues/15566
      await page().setContent('''
    <body>
      <svg class="scroll-box"></svg>
    </body>
    <style>
      .scroll-box {
        position: absolute;
        top: 0px;
        left: 0px;
        background-color: brown;
        width: 200px;
        height: 200px;
      }
    </style>''');
      await _listenForWheelEvents(page(), 'svg');
      await page().mouse.move(100, 100);
      await page().mouse.wheel(0, 100);
      await page().waitForFunction('!!window.lastEvent');
      await expectEvent(_event(deltaY: 100, clientX: 100, clientY: 100));
    });

    test('should scroll when nobody is listening', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await page().mouse.move(50, 60);
      await page().mouse.wheel(0, 100);
      await page().waitForFunction('window.scrollY === 100');
    });

    test('should set the modifiers', () async {
      await page()
          .setContent('<div style="width: 5000px; height: 5000px;"></div>');
      await page().mouse.move(50, 60);
      await _listenForWheelEvents(page(), 'div');
      await page().keyboard.down('Shift');
      await page().mouse.wheel(0, 100);
      await expectEvent(
          _event(deltaY: 100, clientX: 50, clientY: 60, shiftKey: true));
    });

    test('should scroll horizontally', () async {
      await page()
          .setContent('<div style="width: 5000px; height: 5000px;"></div>');
      await page().mouse.move(50, 60);
      await _listenForWheelEvents(page(), 'div');
      await page().mouse.wheel(100, 0);
      await expectEvent(_event(deltaX: 100, clientX: 50, clientY: 60));
      await page().waitForFunction('window.scrollX === 100');
    });

    test('should work when the event is canceled', () async {
      await page()
          .setContent('<div style="width: 5000px; height: 5000px;"></div>');
      await page().mouse.move(50, 60);
      await _listenForWheelEvents(page(), 'div');
      await page().evaluate('''() => {
    document.querySelector('div').addEventListener('wheel', e => e.preventDefault());
  }''');
      // Give wheel listener a chance to propagate through all the layers in
      // Firefox.
      await rafraf(page(), 10);
      await page().mouse.wheel(0, 100);
      await expectEvent(_event(deltaY: 100, clientX: 50, clientY: 60));
      // Give the page a chance to scroll.
      await page().waitForFunction("!!window['lastEvent']");
      // Ensure that it did not.
      expect(await page().evaluate('window.scrollY'), 0);
    });
  });
}
