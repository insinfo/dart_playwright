// Porte de tests/page/page-mouse.spec.ts.
//
// `page.hover`/`page.click`/`page.focus`/`page.$eval` do upstream passam pelo
// frame principal, que tem a mesma semantica (o `Page.hover`/`Page.click` do
// porte nao passa pelo motor de seletores nem pela espera de acionabilidade).
import 'dart:math' as math;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _dimensions = '''() => {
  const rect = document.querySelector('textarea').getBoundingClientRect();
  return {
    x: rect.left,
    y: rect.top,
    width: rect.width,
    height: rect.height
  };
}''';

String _capture(String target, String type, String promise,
        {String extra = ''}) =>
    '''() => {
    window['$promise'] = new Promise(resolve => {
      $target.addEventListener('$type', event => {
        resolve({
          type: event.type,
          detail: event.detail,
          clientX: event.clientX,
          clientY: event.clientY,
          isTrusted: event.isTrusted,
          button: event.button,
          $extra
        });
      });
    });
  }''';

void main() {
  pageSpecs('page-mouse.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    mouse() => t.page.mouse;

    test('should click the document @smoke', () async {
      await page().evaluate(_capture('document', 'click', 'clickPromise'));
      await mouse().click(50, 60);
      final event = await page().evaluate('() => window["clickPromise"]');
      expect(event['type'], 'click');
      expect(event['detail'], 1);
      expect(event['clientX'], 50);
      expect(event['clientY'], 60);
      expect(event['isTrusted'], true);
      expect(event['button'], 0);
    });

    test('should dblclick the div', () async {
      await page().setContent(
          "<div style='width: 100px; height: 100px;'>Click me</div>");
      await page().evaluate(_capture(
          "document.querySelector('div')", 'dblclick', 'dblclickPromise'));
      await mouse().dblclick(50, 60);
      final event = await page().evaluate('() => window["dblclickPromise"]');
      expect(event['type'], 'dblclick');
      expect(event['detail'], 2);
      expect(event['clientX'], 50);
      expect(event['clientY'], 60);
      expect(event['isTrusted'], true);
      expect(event['button'], 0);
    });

    test('down and up should generate click', () async {
      await page().evaluate(_capture('document', 'click', 'clickPromise'));
      await mouse().move(50, 60);
      await mouse().down();
      await mouse().up();
      final event = await page().evaluate('() => window["clickPromise"]');
      expect(event['type'], 'click');
      expect(event['detail'], 1);
      expect(event['clientX'], 50);
      expect(event['clientY'], 60);
      expect(event['isTrusted'], true);
      expect(event['button'], 0);
    });

    test('should pointerdown the div with a custom button', () async {
      await page().setContent(
          "<div style='width: 100px; height: 100px;'>Click me</div>");
      await page().evaluate(_capture(
          "document.querySelector('div')", 'pointerdown', 'pointerdownPromise',
          extra: 'buttons: event.buttons, pointerId: event.pointerId,'));
      await mouse().click(50, 60, button: 'middle');
      final event = await page().evaluate('() => window["pointerdownPromise"]');
      expect(event['type'], 'pointerdown');
      expect(event['detail'], t.isWebKit ? 1 : 0);
      expect(event['clientX'], 50);
      expect(event['clientY'], 60);
      expect(event['isTrusted'], true);
      expect(event['button'], 1);
      expect(event['buttons'], 4);
      expect(event['pointerId'], t.isFirefox ? 0 : 1);
    });

    test('should report correct buttons property', () async {
      await page().evaluate('''() => {
    window.__EVENTS = [];
    const handler = event => {
      window.__EVENTS.push({
        type: event.type,
        button: event.button,
        buttons: event.buttons,
      });
    };
    window.addEventListener('mousedown', handler, false);
    window.addEventListener('mouseup', handler, false);
  }''');
      await mouse().move(50, 60);
      await mouse().down(button: 'middle');
      await mouse().down(button: 'left');
      await mouse().up(button: 'middle');
      await mouse().up(button: 'left');
      expect(await page().evaluate('() => window.__EVENTS'), [
        {'type': 'mousedown', 'button': 1, 'buttons': 4},
        {'type': 'mousedown', 'button': 0, 'buttons': 5},
        {'type': 'mouseup', 'button': 1, 'buttons': 1},
        {'type': 'mouseup', 'button': 0, 'buttons': 0},
      ]);
    });

    test('should report correct pointerType property', () async {
      await mouse().move(50, 60);
      await page().evaluate('''() => {
    window.__EVENTS = [];
    const handler = event => {
      window.__EVENTS.push({
        type: event.type,
        pointerType: event.pointerType,
      });
    };
    window.addEventListener('pointerdown', handler, false);
    window.addEventListener('pointermove', handler, false);
    window.addEventListener('pointerup', handler, false);
  }''');
      await mouse().move(60, 50);
      await mouse().down();
      await mouse().up();
      expect(await page().evaluate('() => window.__EVENTS'), [
        {'type': 'pointermove', 'pointerType': 'mouse'},
        {'type': 'pointerdown', 'pointerType': 'mouse'},
        {'type': 'pointerup', 'pointerType': 'mouse'},
      ]);
    });

    test('should select the text with mouse', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      const text =
          "This is the text that we are going to try to select. Let's see how it goes.";
      await page().keyboard.type(text);
      await rafraf(page());
      await page()
          .evaluate('() => document.querySelector("textarea").scrollTop = 0');
      final dims = await page().evaluate(_dimensions) as Map;
      final x = (dims['x'] as num).toDouble();
      final y = (dims['y'] as num).toDouble();
      await mouse().move(x + 2, y + 2);
      await mouse().down();
      await mouse().move(200, 200);
      await mouse().up();
      expect(await page().evaluate('''() => {
    const textarea = document.querySelector('textarea');
    return textarea.value.substring(textarea.selectionStart, textarea.selectionEnd);
  }'''), text);
    });

    test('should trigger hover state', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await main().hover('#button-6');
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
      await main().hover('#button-2');
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-2');
      await main().hover('#button-91');
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-91');
    });

    test('should trigger hover state on disabled button', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await main()
          .evalOnSelector('#button-6', '(button) => button.disabled = true');
      await main().hover('#button-6', timeout: const Duration(seconds: 5));
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });

    test('should trigger hover state with removed window.Node', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await page().evaluate('() => delete window.Node');
      await main().hover('#button-6');
      expect(
          await page()
              .evaluate('() => document.querySelector("button:hover").id'),
          'button-6');
    });

    test('should set modifier keys on click', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await page().evaluate('() => document.querySelector("#button-3")'
          '.addEventListener("mousedown", e => window["lastEvent"] = e, true)');
      final modifiers = {
        'Shift': 'shiftKey',
        'Control': 'ctrlKey',
        'Alt': 'altKey',
        'Meta': 'metaKey'
      };
      // In Firefox, the Meta modifier only exists on Mac
      if (t.isFirefox && !t.isMac) modifiers.remove('Meta');
      for (final MapEntry(key: modifier, value: prop) in modifiers.entries) {
        await page().keyboard.down(modifier);
        await main().click('#button-3');
        expect(
            await page().evaluate('() => window["lastEvent"]["$prop"]'), true,
            reason: '$prop should be true');
        await page().keyboard.up(modifier);
      }
      await main().click('#button-3');
      for (final prop in modifiers.values) {
        expect(
            await page().evaluate('() => window["lastEvent"]["$prop"]'), false,
            reason: '$prop should be false');
      }
    });

    test('should tween mouse movement', () async {
      if (t.isWebKit) {
        await page().evaluate('() => new Promise(requestAnimationFrame)');
      }
      await mouse().move(100, 100);
      await page().evaluate('''() => {
    window['result'] = [];
    document.addEventListener('mousemove', event => {
      window['result'].push([event.clientX, event.clientY]);
    });
  }''');
      await mouse().move(200, 300, steps: 5);
      expect(await page().evaluate('result'), [
        [120, 140],
        [140, 180],
        [160, 220],
        [180, 260],
        [200, 300]
      ]);
    });

    test('should always round down', () async {
      await page().evaluate('''() => {
    document.addEventListener('mousedown', event => {
      window['result'] = [event.clientX, event.clientY];
    });
  }''');
      await mouse().click(50.1, 50.9);
      expect(await page().evaluate('result'), [50, 50]);
    });

    test('should not crash on mouse drag with any button', () async {
      await page().evaluate('() => window.addEventListener("contextmenu", '
          'e => e.preventDefault(), false)');
      for (final button in ['left', 'middle', 'right']) {
        await mouse().move(50, 50);
        await mouse().down(button: button);
        await mouse().move(100, 100);
      }
    });

    test('should dispatch mouse move after context menu was opened', () async {
      await page().evaluate('''() => {
    window['contextMenuPromise'] = new Promise(x => {
      window.addEventListener('contextmenu', x, false);
    });
  }''');
      const cx = 100.0;
      const cy = 100.0;
      await mouse().move(cx, cy);
      await mouse().down(button: 'right');
      await page().evaluate('() => window["contextMenuPromise"]');
      const n = 20;
      for (final radius in [10, 30, 60, 90]) {
        for (var i = 0; i < n; ++i) {
          final angle = 2 * math.pi * i / n;
          final x = cx + (radius * math.cos(angle)).round();
          final y = cy + (radius * math.sin(angle)).round();
          await mouse().move(x.toDouble(), y.toDouble());
        }
      }
    },
        skip: t.isChromium && t.isWindows
            ? 'fixme: context menu support is best-effort for Linux and MacOS'
            : null);

    test('should track hover across iframe boundaries', () async {
      await page().setContent('''
    <style>
      body, html { margin: 0; padding: 0; }
      #parentBox { position: absolute; left: 10px; top: 10px; width: 100px; height: 100px; }
      iframe { position: absolute; left: 200px; top: 10px; width: 200px; height: 200px; border: none; }
    </style>
    <div id="parentBox"></div>
    <iframe srcdoc="
      <style>body, html { margin: 0; padding: 0; } #childBox { width: 180px; height: 180px; }</style>
      <div id='childBox'></div>
      <script>
        const box = document.querySelector('#childBox');
        box.addEventListener('mouseenter', () => window.top.__log.push('child:enter'));
        box.addEventListener('mouseleave', () => window.top.__log.push('child:leave'));
      </script>
    "></iframe>
    <script>
      window.__log = [];
      const box = document.querySelector('#parentBox');
      box.addEventListener('mouseenter', () => window.__log.push('parent:enter'));
      box.addEventListener('mouseleave', () => window.__log.push('parent:leave'));
    </script>
  ''');
      await page().waitForSelector('iframe');
      await page().frames()[1].waitForSelector('#childBox');
      Future<dynamic> log() => page().evaluate('() => window["__log"]');
      final parentBox = (await page().locator('#parentBox').boundingBox())!;
      final iframeBox = (await page().locator('iframe').boundingBox())!;
      final px = parentBox.x + parentBox.width / 2;
      final py = parentBox.y + parentBox.height / 2;
      final cx = iframeBox.x + 90;
      final cy = iframeBox.y + 90;

      await mouse().move(px, py);
      await expectPoll(log, ['parent:enter']);
      await mouse().move(cx, cy);
      await expectPoll(log, ['parent:enter', 'parent:leave', 'child:enter']);
      await mouse().move(px, py);
      await expectPoll(log, [
        'parent:enter',
        'parent:leave',
        'child:enter',
        'child:leave',
        'parent:enter'
      ]);
    });
  });
}
