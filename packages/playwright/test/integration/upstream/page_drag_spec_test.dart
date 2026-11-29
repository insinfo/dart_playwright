// Porte de tests/page/page-drag.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
import 'dart:async';
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _trackEvents = '''(target) => {
    const events = [];
    for (const event of [
      'mousedown', 'mousemove', 'mouseup',
      'dragstart', 'dragend', 'dragover', 'dragenter', 'dragleave', 'dragexit',
      'drop'
    ]) {
      target.addEventListener(event, e => {
        if (event === 'dragend')
          events.push('dragend');
        else
          events.push(event + ' at ' + e.clientX + ';' + e.clientY);
      }, false);
    }
    return events;
  }''';

const _sourceInTarget =
    "(target) => target.contains(document.querySelector('#source'))";

void main() {
  pageSpecs('page-drag.spec.ts', (t) {
    // The coordinates below are the ones upstream's `page` fixture gives, and
    // that page lives in a 1280x720 viewport (the default of upstream's
    // newContext). This port's newContext has no default viewport, so the
    // page took the window's own size: 1280x720 for WebKit on macOS and
    // Linux, but 752x480 on the Windows runner, where #target (y 200..500)
    // no longer fits and the hover lands at y 330.
    t.contextFactory =
        (browser) => browser.newContext(viewport: (width: 1280, height: 720));
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    // `target.evaluateHandle(fn)` do upstream; o ElementHandle do porte nao
    // tem evaluateHandle, e o frame faz o mesmo com o seletor.
    Future<JSHandle> trackEvents(Frame frame, String selector) =>
        frame.evaluateHandle('() => ($_trackEvents)'
            '(document.querySelector(${jsonEncode(selector)}))');

    // The hover lands on the middle of the part of #target (y 200..500) that
    // is inside the viewport, so a short viewport moves every y above.
    Future<String> viewport() async =>
        'viewport ${await page().evaluate('() => innerWidth + "x" + innerHeight')}';

    Future<void> hoverDownHoverUp(Frame from, Frame to,
        {bool escape = false}) async {
      await from.hover('#source');
      await page().mouse.down();
      await to.hover('#target');
      if (escape) await page().keyboard.press('Escape');
      await page().mouse.up();
    }

    group('Drag and drop', () {
      test('should work @smoke', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        await hoverDownHoverUp(main(), main());
        expect(await main().evalOnSelector('#target', _sourceInTarget), true,
            reason: 'could not find source in target');
      });

      test('should send the right events', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        final events = await trackEvents(main(), 'body');
        await hoverDownHoverUp(main(), main());
        expect(
            await jsonValue(events),
            [
              'mousemove at 120;86',
              'mousedown at 120;86',
              t.isFirefox ? 'dragstart at 120;86' : 'mousemove at 240;350',
              t.isFirefox ? 'mousemove at 240;350' : 'dragstart at 120;86',
              'dragenter at 240;350',
              'dragover at 240;350',
              'drop at 240;350',
              'dragend',
            ],
            reason: await viewport());
      });
      test('should not send dragover on the first mousemove', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        final events = await trackEvents(main(), 'body');
        await main().hover('#source');
        await page().mouse.down();
        await main().hover('#target');
        expect(await jsonValue(events), [
          'mousemove at 120;86',
          'mousedown at 120;86',
          'mousemove at 240;350',
          'dragstart at 120;86',
          'dragenter at 240;350',
        ]);
      }, skip: !t.isChromium ? 'fixme: upstream it.fixme(!chromium)' : null);

      test('should work inside iframe', () async {
        await page().goto(t.server.EMPTY_PAGE);
        final frame = await attachFrame(
            page(), 'myframe', '${t.server.PREFIX}/drag-n-drop.html');
        await main().evalOnSelector('iframe', '''(iframe) => {
      iframe.style.width = '500px';
      iframe.style.height = '600px';
      iframe.style.marginLeft = '80px';
      iframe.style.marginTop = '60px';
    }''');
        final pageEvents = await trackEvents(main(), 'body');
        final frameEvents = await trackEvents(frame, 'body');
        await hoverDownHoverUp(frame, frame);
        expect(await frame.evalOnSelector('#target', _sourceInTarget), true);
        expect(await jsonValue(frameEvents), [
          'mousemove at 120;86',
          'mousedown at 120;86',
          t.isFirefox ? 'dragstart at 120;86' : 'mousemove at 240;350',
          t.isFirefox ? 'mousemove at 240;350' : 'dragstart at 120;86',
          'dragenter at 240;350',
          'dragover at 240;350',
          'drop at 240;350',
          'dragend',
        ]);
        expect(await jsonValue(pageEvents), isEmpty);
      });

      test('should cancel on escape', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        final events = await trackEvents(main(), 'body');
        await hoverDownHoverUp(main(), main(), escape: true);
        expect(await main().evalOnSelector('#target', _sourceInTarget), false,
            reason: 'found source in target');
        expect(
            await jsonValue(events),
            [
              'mousemove at 120;86',
              'mousedown at 120;86',
              t.isFirefox ? 'dragstart at 120;86' : 'mousemove at 240;350',
              t.isFirefox ? 'mousemove at 240;350' : 'dragstart at 120;86',
              'dragenter at 240;350',
              t.isChromium ? null : 'dragover at 240;350',
              'dragend',
              'mouseup at 240;350',
            ].whereType<String>().toList(),
            reason: await viewport());
      });
      group('iframe', () {
        test('should drag into an iframe', () {},
            skip: 'fixme: implement dragging with iframes');
        test('should drag out of an iframe', () {},
            skip: 'fixme: implement dragging with iframes');
      });

      test('should respect the drop effect', () async {
        Future<dynamic> testIfDropped(
            String effectAllowed, String dropEffect) async {
          await page().setContent('''
        <div draggable="true">drag target</div>
        <drop-target>this is the drop target</drop-target>
      ''');
          await page().evaluate('''() => {
        window['dropped'] = false;
        document.querySelector('div').addEventListener('dragstart', event => {
          event.dataTransfer.effectAllowed = '$effectAllowed';
          event.dataTransfer.setData('text/plain', 'drag data');
        });
        const dropTarget = document.querySelector('drop-target');
        dropTarget.addEventListener('dragover', event => {
          event.dataTransfer.dropEffect = '$dropEffect';
          event.preventDefault();
        });
        dropTarget.addEventListener('drop', event => {
          window['dropped'] = true;
        });
      }''');
          await main().hover('div');
          await page().mouse.down();
          await main().hover('drop-target');
          await page().mouse.up();
          return page().evaluate('dropped');
        }

        expect(await testIfDropped('copy', 'copy'), true);
        expect(await testIfDropped('copy', 'move'), false);
        expect(await testIfDropped('all', 'link'), true);
        expect(await testIfDropped('all', 'none'), false);
        expect(await testIfDropped('copyMove', 'copy'), true);
        expect(await testIfDropped('copyLink', 'copy'), true);
        expect(await testIfDropped('linkMove', 'copy'), false);
        expect(await testIfDropped('copyMove', 'link'), false);
        expect(await testIfDropped('copyLink', 'link'), true);
        expect(await testIfDropped('linkMove', 'link'), true);
        expect(await testIfDropped('copyMove', 'move'), true);
        expect(await testIfDropped('copyLink', 'move'), false);
        expect(await testIfDropped('linkMove', 'move'), true);
        expect(await testIfDropped('uninitialized', 'copy'), true);
      },
          skip: t.isWebKit && !t.isLinux
              ? "fixme: WebKit doesn't handle the drop effect correctly "
                  'outside of linux.'
              : null);

      test('should work if the drag is canceled', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        await page().evaluate('''() => {
      document.body.addEventListener('dragstart', event => {
        event.preventDefault();
      }, false);
    }''');
        await hoverDownHoverUp(main(), main());
        expect(await main().evalOnSelector('#target', _sourceInTarget), false);
      });

      test('should work if the drag event is captured but not canceled',
          () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        await page().evaluate('''() => {
      document.body.addEventListener('dragstart', event => {
        event.stopImmediatePropagation();
      }, false);
    }''');
        await hoverDownHoverUp(main(), main());
        expect(await main().evalOnSelector('#target', _sourceInTarget), true);
      });

      test('should be able to drag the mouse in a frame', () async {
        await page().goto('${t.server.PREFIX}/frames/one-frame.html');
        final eventsHandle = await trackEvents(page().frames()[1], 'html');
        await page().mouse.move(30, 30);
        await page().mouse.down();
        await page().mouse.move(60, 60);
        await page().mouse.up();
        expect(await jsonValue(eventsHandle), [
          'mousemove at 20;20',
          'mousedown at 20;20',
          'mousemove at 50;50',
          'mouseup at 50;50'
        ]);
      });

      test('should work if a frame is stalled', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        final routePromise = Completer<Route>();
        await page().route('**/empty.html', (route) {
          if (!routePromise.isCompleted) routePromise.complete(route);
        });
        unawaited(attachFrame(page(), 'frame', t.server.EMPTY_PAGE)
            .then<void>((_) {}, onError: (Object _) {}));
        final route = await routePromise.future;
        await hoverDownHoverUp(main(), main());
        await route.abort();
        expect(await main().evalOnSelector('#target', _sourceInTarget), true,
            reason: 'could not find source in target');
      });
      test('should work with the helper method', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        await page().dragAndDrop('#source', '#target');
        expect(await main().evalOnSelector('#target', _sourceInTarget), true);
      });
      for (final (title, drag) in <(String, Future<void> Function(int))>[
        (
          'dragAndDrop',
          (steps) => page().dragAndDrop('#red', '#blue', steps: steps)
        ),
        (
          'dragTo',
          (steps) => page()
              .locator('#red')
              .dragTo(page().locator('#blue'), steps: steps)
        ),
      ]) {
        test('should $title with tweened mouse movement', () async {
          await page().setContent('''
        <body style="margin: 0; padding: 0;">
          <div style="width:100px;height:100px;background:red;" id="red"></div>
          <div style="width:300px;height:100px;background:blue;" id="blue"></div>
        </body>
      ''');
          final eventsHandle = await page().evaluateHandle('''() => {
        const events = [];
        for (const type of ['mousedown', 'mouseup', 'mousemove']) {
          document.addEventListener(type, event => {
            events.push({ type, x: event.pageX, y: event.pageY });
          });
        }
        return events;
      }''');
          await drag(4);
          await expectPoll(() => jsonValue(eventsHandle), [
            {'type': 'mousemove', 'x': 50, 'y': 50},
            {'type': 'mousedown', 'x': 50, 'y': 50},
            {'type': 'mousemove', 'x': 75, 'y': 75},
            {'type': 'mousemove', 'x': 100, 'y': 100},
            {'type': 'mousemove', 'x': 125, 'y': 125},
            {'type': 'mousemove', 'x': 150, 'y': 150},
            {'type': 'mouseup', 'x': 150, 'y': 150},
          ]);
        });
      }
      test('should allow specifying the position', () async {
        await page().setContent('''
      <div style="width:100px;height:100px;background:red;" id="red">
      </div>
      <div style="width:100px;height:100px;background:blue;" id="blue">
      </div>
    ''');
        final eventsHandle = await page().evaluateHandle('''() => {
      const events = [];
      document.getElementById('red').addEventListener('mousedown', event => {
        events.push({ type: 'mousedown', x: event.offsetX, y: event.offsetY });
      });
      document.getElementById('blue').addEventListener('mouseup', event => {
        events.push({ type: 'mouseup', x: event.offsetX, y: event.offsetY });
      });
      return events;
    }''');
        await page().dragAndDrop('#red', '#blue',
            sourcePosition: (x: 34, y: 7), targetPosition: (x: 10, y: 20));
        expect(await eventsHandle.jsonValue(), [
          {'type': 'mousedown', 'x': 34, 'y': 7},
          {'type': 'mouseup', 'x': 10, 'y': 20},
        ]);
      });

      test('should work with locators', () async {
        await page().goto('${t.server.PREFIX}/drag-n-drop.html');
        await page().locator('#source').dragTo(page().locator('#target'));
        expect(await main().evalOnSelector('#target', _sourceInTarget), true);
      });
    });

    test('should work if not doing a drag', () async {
      final eventsHandle = await trackEvents(main(), 'html');
      // Diferente do upstream: espera a pagina desenhar um quadro antes do
      // primeiro movimento. Aqui a pagina chega ao teste ~15ms depois de o
      // about:blank nascer, antes do primeiro tick de refresh dele, e nessa
      // janela o Firefox entrega o primeiro mousemove ao Document, nao ao
      // <html> debaixo do ponteiro -- o evento chega, mas o ouvinte no html
      // nao o ve, e a lista sai sem o 'mousemove at 50;50' (~1 em 10 rodadas
      // do arquivo inteiro no macOS; so com o navegador ja quente, que e
      // quando a pagina nasce tao rapido). O mouseover do mesmo movimento ja
      // vai para o HTML; so o alvo do mousemove sai errado.
      await rafraf(page());
      await page().mouse.move(50, 50);
      await page().mouse.down();
      await page().mouse.move(100, 100);
      await page().mouse.up();
      expect(await jsonValue(eventsHandle), [
        'mousemove at 50;50',
        'mousedown at 50;50',
        'mousemove at 100;100',
        'mouseup at 100;100'
      ]);
    });

    test('should report event.buttons', () async {
      final logsHandle = await page().evaluateHandle('''async () => {
    const div = document.createElement('div');
    document.body.appendChild(div);
    div.style.width = '200px';
    div.style.height = '200px';
    div.style.backgroundColor = 'blue';
    div.addEventListener('mousedown', onEvent);
    div.addEventListener('mousemove', onEvent, { passive: false });
    div.addEventListener('mouseup', onEvent);
    const logs = [];
    function onEvent(event) {
      logs.push({ type: event.type, buttons: event.buttons });
    }
    await new Promise(requestAnimationFrame);
    return logs;
  }''');
      await page().mouse.move(20, 20);
      await page().mouse.down();
      await page().mouse.move(40, 40);
      await page().mouse.up();
      expect(await jsonValue(logsHandle), [
        {'type': 'mousemove', 'buttons': 0},
        {'type': 'mousedown', 'buttons': 1},
        {'type': 'mousemove', 'buttons': 1},
        {'type': 'mouseup', 'buttons': 0},
      ]);
    });

    test('should handle custom dataTransfer', () async {
      await page().setContent('<button draggable="true">Draggable</button>');
      final resultPromise = page().evaluate('''() =>
    new Promise(resolve => {
      document.addEventListener('dragstart', event => {
        event.dataTransfer.setData('custom-type', 'Hello World');
      }, false);
      document.addEventListener('dragenter', event => {
        event.preventDefault();
      }, false);
      document.addEventListener('dragover', event => {
        event.preventDefault();
      }, false);
      document.addEventListener('drop', event => {
        event.preventDefault();
        resolve({
          types: event.dataTransfer.types,
          data: event.dataTransfer.getData('custom-type'),
        });
      }, false);
    })''');
      await main().hover('[draggable="true"]');
      await page().mouse.down();
      await page().mouse.move(100, 100);
      await page().mouse.up();
      expect(await resultPromise, {
        'types': ['custom-type'],
        'data': 'Hello World',
      });
    }, skip: t.isWebKit && t.isWindows ? 'fixme: webkit windows' : null);

    test('what happens when dragging element is destroyed', () async {
      await page().setContent('''
    <button draggable="true">Draggable</button>
    <div id=target>drop here</div>
  ''');
      await page().evaluate('''() => {
    document.querySelector('#target').addEventListener('dragover', event => {
      document.querySelector('button')?.remove();
    }, false);
    document.querySelector('#target').addEventListener('drop', event => {
      document.querySelector('#target').textContent = 'dropped';
    }, false);
  }''');
      await page().locator('button').dragTo(page().locator('div'));
      await expectPoll(() => page().locator('div').textContent(), 'drop here');
    });
  });
}
