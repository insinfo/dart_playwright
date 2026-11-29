// Porte de tests/page/page-click.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
//
// `timeout: 0` do upstream (sem prazo) vira um prazo longo.
//
// Os `__testHook*` do upstream vao pela zona de `runWithActionTestHooks`.
// Os testes da opcao `signal` (AbortSignal) nao foram portados: o Dart nao
// tem AbortSignal, e o upstream a poe em todo metodo com timeout.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:playwright/src/action_test_hooks.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _forever = Duration(minutes: 5);

/// O ponto do clique dentro de um iframe e o retangulo do elemento somado ao
/// do iframe; um `transform` no iframe nao entra na conta (o upstream usa os
/// quads do protocolo, que ja vem transformados).
const _transformedIframe = 'fixme(porte): clique dentro de iframe com '
    'transform cai no ponto errado';

const _iframeTarget = '''
    <iframe srcdoc="
      <style>
        body, html { margin: 0; padding: 0; }
        div { margin-left: 10px; margin-top: 20px; width: 2px; height: 2px; }
      </style>
      <div>Target</div>
      <script>
        document.querySelector('div').addEventListener('click', () => window.top._clicked = true);
      </script>
    "></iframe>''';

const _flyOverSetup = '''(button) => {
    button.style.borderWidth = '0';
    button.style.width = '200px';
    button.style.height = '20px';
    document.body.style.margin = '0';
    document.body.style.position = 'relative';
    const flyOver = document.createElement('div');
    flyOver.className = 'flyover';
    flyOver.style.position = 'absolute';
    flyOver.style.width = '400px';
    flyOver.style.height = '20px';
    flyOver.style.left = '-200px';
    flyOver.style.top = '0';
    flyOver.style.background = 'red';
    document.body.appendChild(flyOver);
  }''';

const _animatingFromOutside = '''<style>
    @keyframes move {
      from { left: -300px; }
      to { left: 0; }
    }
    button {
      position: absolute;
      left: -300px;
      top: 0;
      bottom: 0;
      width: 200px;
    }
    button.animated {
      animation: 1s linear 1s move forwards;
    }
    </style>
    <div style="position: relative; width: 300px; height: 300px;">
      <button onclick="window.clicked=true"></button>
    </div>
  ''';

void main() {
  pageSpecs('page-click.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    Future<void> giveItAChanceToClick() => rafraf(t.page, 5);
    Future<dynamic> evalOn(String selector, String fn) =>
        main().evalOnSelector(selector, fn);

    test('should click the button @smoke', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click button inside frameset', () async {
      await page().goto('${t.server.PREFIX}/frames/frameset.html');
      final frameElement = (await main().querySelector('frame'))!;
      await frameElement
          .evaluate("(frame) => frame.src = '/input/button.html'");
      final frame = (await frameElement.contentFrame())!;
      await frame.click('button');
      expect(await frame.evaluate('result'), 'Clicked');
    });

    test('should issue clicks in parallel in page and popup', () async {
      await page().goto('${t.server.PREFIX}/counter.html');
      final popupFuture = page().waitForPopup();
      await page().evaluate('() => { window.open("/counter.html"); }');
      final popup = await popupFuture;
      final clickPromises = <Future<void>>[];
      for (var i = 0; i < 21; ++i) {
        if (i % 3 == 0) {
          clickPromises.add(popup.locator('button').click());
        } else {
          clickPromises.add(page().locator('button').click());
        }
      }
      await Future.wait(clickPromises);
      expect(await page().evaluate('() => window["count"]'), 14);
      expect(await popup.evaluate('() => window["count"]'), 7);
    });

    test('should click svg', () async {
      await page().setContent('''
    <svg height="100" width="100">
      <circle onclick="window.__CLICKED=42" cx="50" cy="50" r="40" stroke="black" stroke-width="3" fill="red" />
    </svg>
  ''');
      await main().click('circle');
      expect(await page().evaluate('__CLICKED'), 42);
    });

    test('should click the button if window.Node is removed', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().evaluate('() => delete window.Node');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click on a span with an inline element inside', () async {
      await page().setContent('''
    <style>
    span::before {
      content: 'q';
    }
    </style>
    <span onclick='window.CLICKED=42'></span>
  ''');
      await main().click('span');
      expect(await page().evaluate('CLICKED'), 42);
    });

    for (final (name, style) in [
      ('should click the aligned 1x1 div', 'width: 1px; height: 1px;'),
      (
        'should click the half-aligned 1x1 div',
        'margin-left: 20.5px; margin-top: 11.5px; width: 1px; height: 1px;'
      ),
      (
        'should click the unaligned 1x1 div v1',
        'margin-left: 20.23px; margin-top: 11.65px; width: 1px; height: 1px;'
      ),
      (
        'should click the unaligned 1x1 div v2',
        'margin-left: 20.68px; margin-top: 11.13px; width: 1px; height: 1px;'
      ),
      (
        'should click the unaligned 1x1 div v3',
        'margin-left: 20.68px; margin-top: 11.52px; width: 1px; height: 1px;'
      ),
      (
        'should click the unaligned 1x1 div v4',
        'margin-left: 20.15px; margin-top: 11.24px; width: 1px; height: 1px;'
      ),
    ]) {
      test(name, () async {
        await page().setContent(
            '<div style="$style" onclick="window.__clicked = true"></div>');
        await main().click('div');
        expect(await page().evaluate('window.__clicked'), true);
      });
    }

    test('should click the button after navigation ', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().click('button');
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click the button after a cross origin navigation ', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().click('button');
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/input/button.html');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should click when one of inline box children is outside of viewport',
        () async {
      await page().setContent('''
    <style>
    i {
      position: absolute;
      top: -1000px;
    }
    </style>
    <span onclick='window.CLICKED = 42;'><i>woof</i><b>doggo</b></span>
  ''');
      await main().click('span');
      expect(await page().evaluate('CLICKED'), 42);
    });

    test('should select the text by triple clicking', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      const text =
          "This is the text that we are going to try to select. Let's see how it goes.";
      await page().fill('textarea', text);
      await main().click('textarea', clickCount: 3);
      expect(await page().evaluate('''() => {
    const textarea = document.querySelector('textarea');
    return textarea.value.substring(textarea.selectionStart, textarea.selectionEnd);
  }'''), text);
    });

    test('should click offscreen buttons', () async {
      await page().goto('${t.server.PREFIX}/offscreenbuttons.html');
      final messages = <String>[];
      final sub = page().onConsole.listen((msg) => messages.add(msg.text()));
      addTearDown(sub.cancel);
      for (var i = 0; i < 11; ++i) {
        await page().evaluate('() => window.scrollTo(0, 0)');
        await main().click('#btn$i');
      }
      await expectPoll(() async => List.of(messages),
          [for (var i = 0; i < 11; i++) 'button #$i clicked']);
    });

    test('should waitFor visible when already visible', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should not wait with force', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(b) => b.style.display = 'none'");
      final error = await errorOf(main().click('button', force: true));
      expect('$error', contains('Element is not visible'));
      expect(await page().evaluate('result'), 'Was not clicked');
    });

    test('should waitFor display:none to be gone', () async {
      var done = false;
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(b) => b.style.display = 'none'");
      final clicked =
          main().click('button', timeout: _forever).then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('result'), 'Was not clicked');
      expect(done, false);
      await evalOn('button', "(b) => b.style.display = 'block'");
      await clicked;
      expect(done, true);
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should waitFor visibility:hidden to be gone', () async {
      var done = false;
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(b) => b.style.visibility = 'hidden'");
      final clicked =
          main().click('button', timeout: _forever).then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('result'), 'Was not clicked');
      expect(done, false);
      await evalOn('button', "(b) => b.style.visibility = 'visible'");
      await clicked;
      expect(done, true);
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should waitFor visible when parent is hidden', () async {
      var done = false;
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(b) => b.parentElement.style.display = 'none'");
      final clicked =
          main().click('button', timeout: _forever).then((_) => done = true);
      await giveItAChanceToClick();
      expect(done, false);
      await evalOn('button', "(b) => b.parentElement.style.display = 'block'");
      await clicked;
      expect(done, true);
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click wrapped links', () async {
      await page().goto('${t.server.PREFIX}/wrappedlink.html');
      await main().click('a');
      expect(await page().evaluate('__clicked'), true);
    });

    test('should click on checkbox input and toggle', () async {
      await page().goto('${t.server.PREFIX}/input/checkbox.html');
      expect(await page().evaluate('() => window["result"].check'), null);
      await main().click('input#agree');
      expect(await page().evaluate('() => window["result"].check'), true);
      expect(await page().evaluate('() => window["result"].events'), [
        'mouseover',
        'mouseenter',
        'mousemove',
        'mousedown',
        'mouseup',
        'click',
        'input',
        'change',
      ]);
      await main().click('input#agree');
      expect(await page().evaluate('() => window["result"].check'), false);
    });

    test('should click on checkbox label and toggle', () async {
      await page().goto('${t.server.PREFIX}/input/checkbox.html');
      expect(await page().evaluate('() => window["result"].check'), null);
      await main().click('label[for="agree"]');
      expect(await page().evaluate('() => window["result"].check'), true);
      expect(await page().evaluate('() => window["result"].events'),
          ['click', 'input', 'change']);
      await main().click('label[for="agree"]');
      expect(await page().evaluate('() => window["result"].check'), false);
    });

    test('should scroll and click the button', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await main().click('#button-5');
      expect(
          await page().evaluate(
              '() => document.querySelector("#button-5").textContent'),
          'clicked');
      await main().click('#button-80');
      expect(
          await page().evaluate(
              '() => document.querySelector("#button-80").textContent'),
          'clicked');
    });

    test('should scroll and click the button with smooth scroll behavior',
        () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await page().addStyleTag(content: 'html { scroll-behavior: smooth; }');
      for (var i = 0; i < 5; i++) {
        await main().click('#button-80');
        expect(
            await page().evaluate(
                '() => document.querySelector("#button-80").textContent'),
            'clicked');
        await main().click('#button-20');
        expect(
            await page().evaluate(
                '() => document.querySelector("#button-20").textContent'),
            'clicked');
      }
    });

    test('should double click the button', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().evaluate('''() => {
    window['double'] = false;
    const button = document.querySelector('button');
    button.addEventListener('dblclick', event => {
      window['double'] = true;
    });
  }''');
      await main().dblclick('button');
      expect(await page().evaluate('double'), true);
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click a partially obscured button', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().evaluate('''() => {
    const button = document.querySelector('button');
    button.textContent = 'Some really long text that will go offscreen';
    button.style.position = 'absolute';
    button.style.left = '368px';
  }''');
      await main().click('button');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    });

    test('should click a rotated button', () async {
      await page().goto('${t.server.PREFIX}/input/rotatedButton.html');
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should fire contextmenu event on right click', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      await main().click('#button-8', button: 'right');
      expect(
          await page().evaluate(
              '() => document.querySelector("#button-8").textContent'),
          'context menu');
    });

    test('should click links which cause navigation', () async {
      await page()
          .setContent('<a href="${t.server.EMPTY_PAGE}">empty.html</a>');
      // This await should not hang.
      await main().click('a');
    });

    test('should click the button inside an iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page()
          .setContent('<div style="width:100px;height:100px">spacer</div>');
      await attachFrame(
          page(), 'button-test', '${t.server.PREFIX}/input/button.html');
      final frame = page().frames()[1];
      final button = (await frame.querySelector('button'))!;
      await button.click();
      expect(await frame.evaluate('() => window["result"]'), 'Clicked');
    });

    test('should click the button with fixed position inside an iframe',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setViewportSize(500, 500);
      await page()
          .setContent('<div style="width:100px;height:2000px">spacer</div>');
      await attachFrame(page(), 'button-test',
          '${t.server.CROSS_PROCESS_PREFIX}/input/button.html');
      final frame = page().frames()[1];
      await frame.evalOnSelector('button',
          "(button) => button.style.setProperty('position', 'fixed')");
      await frame.click('button');
      expect(await frame.evaluate('() => window["result"]'), 'Clicked');
    },
        skip: t.isChromium
            ? 'fixme: upstream it.fixme(chromium)'
            : 'fixme(porte): o ponto de clique num iframe de outra origem nao '
                'soma o deslocamento do iframe (frameElement inacessivel)');

    test('should click the button behind sticky header', () async {
      await page().setViewportSize(500, 240);
      await page().setContent('''
    <style>
    * {
      padding: 0;
      margin: 0;
    }
    li {
      height: 80px;
      border: 1px solid black;
    }
    ol {
      padding-top: 160px;
    }
    div.fixed {
      position: fixed;
      z-index: 1001;
      width: 100%;
      background: red;
      height: 160px;
    }
    </style>

    <div class=fixed></div>

    <ol>
    <li>hi1</li><li>hi2</li><li>hi3</li><li>hi4</li><li>hi5</li><li>hi6</li><li>hi7</li><li>hi8</li>
    <li id=target onclick="window.__clicked = true">hi9</li>
    <li>hi10</li><li>hi11</li><li>hi12</li><li>hi13</li><li id=li14>hi14</li>
    </ol>
  ''');
      await evalOn('#li14', '(e) => e.scrollIntoView()');
      await main().click('#target');
      expect(await page().evaluate('() => window["__clicked"]'), true);
    });

    test('should click the button behind position:absolute header', () async {
      await page().setViewportSize(500, 240);
      await page().setContent('''
    <style>
    * {
      padding: 0;
      margin: 0;
    }
    li {
      height: 80px;
      border: 1px solid black;
    }
    ol {
      height: 100vh;
      overflow: scroll;
      padding-top: 160px;
    }
    body {
      position: relative;
    }
    div.fixed {
      position: absolute;
      top: 0;
      z-index: 1001;
      width: 100%;
      background: red;
      height: 160px;
    }
    </style>

    <ol>
    <li>hi1</li><li>hi2</li><li>hi3</li><li>hi4</li><li>hi5</li><li>hi6</li><li>hi7</li><li>hi8</li>
    <li id=target onclick="window.__clicked = true">hi9</li>
    <li>hi10</li><li>hi11</li><li>hi12</li><li>hi13</li><li id=li14>hi14</li>
    </ol>

    <div class=fixed>Overlay</div>
  ''');
      await evalOn('ol', '''(e) => {
    const target = document.querySelector('#target');
    e.scrollTo({ top: target.offsetTop, behavior: 'instant' });
  }''');
      await main().click('#target');
      expect(await page().evaluate('() => window["__clicked"]'), true);
    });

    test('should click the button with px border with offset', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(button) => button.style.borderWidth = '8px'");
      await main().click('button', position: (x: 20, y: 10));
      expect(await page().evaluate('result'), 'Clicked');
      expect(await page().evaluate('offsetX'), 20);
      expect(await page().evaluate('offsetY'), 10);
    });

    test('should click the button with em border with offset', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(button) => button.style.borderWidth = '2em'");
      await evalOn('button', "(button) => button.style.fontSize = '12px'");
      await main().click('button', position: (x: 20, y: 10));
      expect(await page().evaluate('result'), 'Clicked');
      expect(await page().evaluate('offsetX'), 20);
      expect(await page().evaluate('offsetY'), 10);
    });

    test('should click a very large button with offset', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', "(button) => button.style.borderWidth = '8px'");
      await evalOn('button',
          "(button) => button.style.height = button.style.width = '2000px'");
      await main().click('button', position: (x: 1900, y: 1910));
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
      expect(await page().evaluate('offsetX'), 1900);
      expect(await page().evaluate('offsetY'), 1910);
    });

    test('should click a button in scrolling container with offset', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', '''(button) => {
    const container = document.createElement('div');
    container.style.overflow = 'auto';
    container.style.width = '200px';
    container.style.height = '200px';
    button.parentElement.insertBefore(container, button);
    container.appendChild(button);
    button.style.height = '2000px';
    button.style.width = '2000px';
    button.style.borderWidth = '8px';
  }''');
      await main().click('button', position: (x: 1900, y: 1910));
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
      expect(await page().evaluate('offsetX'), 1900);
      expect(await page().evaluate('offsetY'), 1910);
    });

    test('should wait for stable position', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', '''(button) => {
    button.style.transition = 'margin 500ms linear 0s';
    button.style.marginLeft = '200px';
    button.style.borderWidth = '0';
    button.style.width = '200px';
    button.style.height = '20px';
    button.style.display = 'block';
    document.body.style.margin = '0';
  }''');
      await rafraf(page());
      await main().click('button');
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
      expect(await page().evaluate('pageX'), 300);
      expect(await page().evaluate('pageY'), 10);
    });

    test('should wait for becoming hit target', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', _flyOverSetup);
      var clicked = false;
      final clickPromise = main().click('button').then((_) => clicked = true);
      expect(clicked, false);

      await evalOn('.flyover', "(flyOver) => flyOver.style.left = '0'");
      await giveItAChanceToClick();
      expect(clicked, false);

      await evalOn('.flyover', "(flyOver) => flyOver.style.left = '200px'");
      await clickPromise;
      expect(clicked, true);
      expect(await page().evaluate('() => window["result"]'), 'Clicked');
    });

    test('should wait for becoming hit target with trial run', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', _flyOverSetup);
      var clicked = false;
      final clickPromise =
          page().click('button', trial: true).then((_) => clicked = true);
      expect(clicked, false);

      await evalOn('.flyover', "(flyOver) => flyOver.style.left = '0'");
      await giveItAChanceToClick();
      expect(clicked, false);

      await evalOn('.flyover', "(flyOver) => flyOver.style.left = '200px'");
      await clickPromise;
      expect(clicked, true);

      // Should not actually click.
      expect(
          await page().evaluate('() => window["result"]'), 'Was not clicked');
    });

    test('trial run should work with short timeout', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await evalOn('button', '(button) => button.disabled = true');
      final error = await errorOf(page().click('button',
          trial: true, timeout: const Duration(milliseconds: 2000)));
      expect('$error', contains('click action (trial run)'));
      expect(
          await page().evaluate('() => window["result"]'), 'Was not clicked');
    });

    test('trial run should not click', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().click('button', trial: true);
      expect(
          await page().evaluate('() => window["result"]'), 'Was not clicked');
    });

    test('trial run should not double click', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().evaluate('''() => {
    window['double'] = false;
    const button = document.querySelector('button');
    button.addEventListener('dblclick', event => {
      window['double'] = true;
    });
  }''');
      await page().dblclick('button', trial: true);
      expect(await page().evaluate('double'), false);
      expect(await page().evaluate('result'), 'Was not clicked');
    });
    test('should fail when obscured and not waiting for hit target', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      final button = (await main().querySelector('button'))!;
      await page().evaluate('''() => {
    document.body.style.position = 'relative';
    const blocker = document.createElement('div');
    blocker.style.position = 'absolute';
    blocker.style.width = '400px';
    blocker.style.height = '20px';
    blocker.style.left = '0';
    blocker.style.top = '0';
    document.body.appendChild(blocker);
  }''');
      await button.click(force: true);
      expect(
          await page().evaluate('() => window["result"]'), 'Was not clicked');
    });

    test('should wait for button to be enabled', () async {
      await page().setContent('<button onclick="window.__CLICKED=true;" '
          'disabled><span>Click target</span></button>');
      var done = false;
      final clickPromise =
          main().click('text=Click target').then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('window.__CLICKED'), null);
      expect(done, false);
      await page().evaluate(
          '() => document.querySelector("button").removeAttribute("disabled")');
      await clickPromise;
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should wait for input to be enabled', () async {
      await page()
          .setContent('<input onclick="window.__CLICKED=true;" disabled>');
      var done = false;
      final clickPromise = main().click('input').then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('window.__CLICKED'), null);
      expect(done, false);
      await page().evaluate(
          '() => document.querySelector("input").removeAttribute("disabled")');
      await clickPromise;
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should wait for select to be enabled', () async {
      await page().setContent('''
    <select disabled><option selected>Hello</option></select>
    <script>
      document.querySelector('select').addEventListener('mousedown', event => {
        window.__CLICKED=true;
        event.preventDefault();
      });
    </script>
  ''');
      var done = false;
      final clickPromise = main().click('select').then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('window.__CLICKED'), null);
      expect(done, false);
      await page().evaluate(
          '() => document.querySelector("select").removeAttribute("disabled")');
      await clickPromise;
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should click disabled div', () async {
      await page().setContent(
          '<div onclick="window.__CLICKED=true" disabled>Click target</div>');
      await main().click('text=Click target');
      expect(await page().evaluate('__CLICKED'), true);
    });

    test(
        'should wait for BUTTON to be clickable when it has pointer-events:none',
        () async {
      await page().setContent('<button onclick="window.__CLICKED=true" '
          'style="pointer-events:none"><span>Click target</span></button>');
      var done = false;
      final clickPromise =
          main().click('text=Click target').then((_) => done = true);
      await giveItAChanceToClick();
      expect(await page().evaluate('window.__CLICKED'), null);
      expect(done, false);
      await page().evaluate('() => document.querySelector("button")'
          '.style.removeProperty("pointer-events")');
      await clickPromise;
      expect(await page().evaluate('__CLICKED'), true);
    });

    test(
        'should wait for LABEL to be clickable when it has pointer-events:none',
        () async {
      await page().setContent('<label onclick="window.__CLICKED=true" '
          'style="pointer-events:none"><span>Click target</span></label>');
      final clickPromise = main().click('text=Click target');
      for (var i = 0; i < 5; ++i) {
        expect(await page().evaluate('window.__CLICKED'), null);
      }
      await page().evaluate('() => document.querySelector("label")'
          '.style.removeProperty("pointer-events")');
      await clickPromise;
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should update modifiers correctly', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().click('button', modifiers: ['Shift']);
      expect(await page().evaluate('shiftKey'), true);
      await page().click('button', modifiers: []);
      expect(await page().evaluate('shiftKey'), false);

      await page().keyboard.down('Shift');
      await page().click('button', modifiers: []);
      expect(await page().evaluate('shiftKey'), false);
      await page().click('button');
      expect(await page().evaluate('shiftKey'), true);
      await page().keyboard.up('Shift');
      await page().click('button');
      expect(await page().evaluate('shiftKey'), false);
    });

    test('should click an offscreen element when scroll-behavior is smooth',
        () async {
      await page().setContent('''
    <div style="border: 1px solid black; height: 500px; overflow: auto; width: 500px; scroll-behavior: smooth">
    <button style="margin-top: 2000px" onClick="window.clicked = true">hi</button>
    </div>
  ''');
      await main().click('button');
      expect(await page().evaluate('window.clicked'), true);
    });

    test('should report nice error when element is detached and force-clicked',
        () async {
      await page().goto('${t.server.PREFIX}/input/animating-button.html');
      await page().evaluate('addButton()');
      final handle = (await main().querySelector('button'))!;
      await page().evaluate('stopButton(true)');
      final error = await errorOf(handle.click(force: true));
      expect(await page().evaluate('window.clicked'), null);
      expect('$error', contains('Element is not attached to the DOM'));
    });

    test('should fail when element detaches after animation', () async {
      await page().goto('${t.server.PREFIX}/input/animating-button.html');
      await page().evaluate('addButton()');
      final handle = (await main().querySelector('button'))!;
      final promise = errorOf(handle.click());
      await page().evaluate('stopButton(true)');
      final error = await promise;
      expect(await page().evaluate('window.clicked'), null);
      expect('$error', contains('Element is not attached to the DOM'));
    });

    test('should retry when element detaches after animation', () async {
      await page().goto('${t.server.PREFIX}/input/animating-button.html');
      await page().evaluate('addButton()');
      var clicked = false;
      final promise = main().click('button').then((_) => clicked = true);
      expect(clicked, false);
      expect(await page().evaluate('window.clicked'), null);
      await page().evaluate('stopButton(true)');
      await page().evaluate('addButton()');
      expect(clicked, false);
      expect(await page().evaluate('window.clicked'), null);
      await page().evaluate('stopButton(true)');
      await page().evaluate('addButton()');
      expect(clicked, false);
      expect(await page().evaluate('window.clicked'), null);
      await page().evaluate('stopButton(false)');
      await promise;
      expect(clicked, true);
      expect(await page().evaluate('clicked'), true);
    });

    test('should retry when element is animating from outside the viewport',
        () async {
      await page().setContent(_animatingFromOutside);
      final handle = (await main().querySelector('button'))!;
      final promise = handle.click();
      await handle.evaluate("(button) => button.className = 'animated'");
      await promise;
      expect(await page().evaluate('clicked'), true);
    });

    test(
        'should fail when element is animating from outside the viewport with force',
        () async {
      await page().setContent(_animatingFromOutside);
      final handle = (await main().querySelector('button'))!;
      final promise = errorOf(handle.click(force: true));
      await handle.evaluate("(button) => button.className = 'animated'");
      final error = await promise;
      expect(await page().evaluate('window.clicked'), null);
      expect('$error', contains('Element is outside of the viewport'));
    });

    test('should dispatch microtasks in order', () async {
      await page().setContent('''
    <button id=button>Click me</button>
    <script>
      let mutationCount = 0;
      const observer = new MutationObserver((mutationsList, observer) => {
        for(let mutation of mutationsList)
          ++mutationCount;
      });
      observer.observe(document.body, { attributes: true, childList: true, subtree: true });
      button.addEventListener('mousedown', () => {
        mutationCount = 0;
        document.body.appendChild(document.createElement('div'));
      });
      button.addEventListener('mouseup', () => {
        window['result'] = mutationCount;
      });
    </script>
  ''');
      await main().click('button');
      expect(await page().evaluate('() => window["result"]'), 1);
    });

    test('should click the button when window.innerWidth is corrupted',
        () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      await page().evaluate(
          "() => Object.defineProperty(window, 'innerWidth', { value: 0 })");
      await main().click('button');
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should click zero-sized input by label', () async {
      await page().setContent('''
    <label>
      Click me
      <input onclick="window.__clicked=true" style="width:0;height:0;padding:0;margin:0;border:0;">
    </label>
  ''');
      await main().click('text=Click me');
      expect(await page().evaluate('window.__clicked'), true);
    });

    test('should not throw protocol error when navigating during the click',
        () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      var firstTime = true;
      Future<void> beforeStable() async {
        if (!firstTime) return;
        firstTime = false;
        await page().goto('${t.server.PREFIX}/input/button.html');
      }

      await runWithActionTestHooks(ActionTestHooks(beforeStable: beforeStable),
          () => page().click('button'));
      expect(await page().evaluate('result'), 'Clicked');
    });

    test('should retry when navigating during the click', () async {
      await page().goto('${t.server.PREFIX}/input/button.html');
      var firstTime = true;
      Future<void> beforeStable() async {
        if (!firstTime) return;
        firstTime = false;
        await page().goto(t.server.EMPTY_PAGE);
      }

      final error = await errorOf(runWithActionTestHooks(
          ActionTestHooks(beforeStable: beforeStable),
          () => page()
              .click('button', timeout: const Duration(milliseconds: 2000))));
      expect('$error', contains('element was detached from the DOM, retrying'));
    });

    test('should not hang when frame is detached', () async {
      // O upstream parte de about:blank, anexa o frame em EMPTY_PAGE e navega
      // com frame.goto; no porte o goto de iframe nao termina no Firefox e o
      // iframe anexado a about:blank fica sem documento no WebKit (areas de
      // navegacao e de frames). O teste so precisa de um frame com
      // button.html, entao a pagina vai a EMPTY_PAGE e o frame ja nasce nele.
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(
          page(), 'frame1', '${t.server.PREFIX}/input/button.html');

      // Start moving the button.
      await frame.evalOnSelector('button', '''(button) => {
    button.style.transition = 'margin 5s linear 0s';
    button.style.marginLeft = '200px';
  }''');

      final detached = Completer<void>();
      var firstTime = true;
      void beforeStable() {
        // Detach the frame after "waiting for stable" has started.
        if (!firstTime) return;
        firstTime = false;
        Timer(const Duration(seconds: 1), () async {
          await detachFrame(page(), 'frame1');
          detached.complete();
        });
      }

      final promise = errorOf(runWithActionTestHooks(
          ActionTestHooks(beforeStable: beforeStable),
          () => frame.click('button')));

      await detached.future;
      final error = await promise;
      expect(
          '$error', matches(RegExp('frame got detached|Frame was detached')));
    });

    test('should climb dom for inner label with pointer-events:none', () async {
      await page().setContent('<button onclick="window.__CLICKED=true;">'
          '<label style="pointer-events:none">Click target</label></button>');
      await main().click('text=Click target');
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should climb up to [role=button]', () async {
      await page().setContent(
          '<div role=button onclick="window.__CLICKED=true;"><div style="pointer-events:none"><span><div>Click target</div></span></div>');
      await main().click('text=Click target');
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should climb up to a anchor', () async {
      await page().setContent(
          '<a href="#" onclick="window.__CLICKED=true" id="outer"><div id="intermediate"><div id="inner" style="pointer-events: none">Inner</div></div></a>');
      await main().click('#inner');
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should climb up to a [role=link]', () async {
      await page().setContent(
          '<div role=link onclick="window.__CLICKED=true" id="outer"><div id="inner" style="pointer-events: none">Inner</div></div>');
      await main().click('#inner');
      expect(await page().evaluate('__CLICKED'), true);
    });

    test('should click in an iframe with border', () async {
      await page().setContent('''
    <style>
      body, html, iframe { margin: 0; padding: 0; border: none; box-sizing: border-box; }
      iframe { border: 4px solid black; background: gray; margin-left: 33px; margin-top: 24px; width: 400px; height: 400px; }
    </style>
    $_iframeTarget
  ''');
      await page().frameLocator('iframe').locator('div').click();
      expect(await page().evaluate('window._clicked'), true);
    });

    test('should click in an iframe with border 2', () async {
      await page().setContent('''
    <style>
      body, html, iframe { margin: 0; padding: 0; border: none; }
      iframe { border: 4px solid black; background: gray; margin-left: 33px; margin-top: 24px; width: 400px; height: 400px; }
    </style>
    $_iframeTarget
  ''');
      await page().frameLocator('iframe').locator('div').click();
      expect(await page().evaluate('window._clicked'), true);
    });

    test('should not retain removed iframe after clicking inside it', () async {
      await page()
          .setContent('<iframe srcdoc="<button>Click</button>"></iframe>');
      final button = page().frameLocator('iframe').getByRole('button');
      await button.waitFor();
      await page().evaluate('''() => {
    window.iframeRef = new WeakRef(document.querySelector('iframe'));
  }''');
      await button.click();
      await page().evaluate('() => document.querySelector("iframe").remove()');
      await page().mouse.move(500, 500);
      await page().requestGC();
      expect(await page().evaluate('() => Boolean(window.iframeRef.deref())'),
          false);
    },
        skip: t.isWebKit
            ? 'fixme(porte): no WebKit o iframe removido segue vivo apos requestGC'
            : null);

    test('should click in a transformed iframe', () async {
      await page().setContent('''
    <style>
      body, html, iframe { margin: 0; padding: 0; border: none; }
      iframe {
        border: 4px solid black;
        background: gray;
        margin-left: 33px;
        margin-top: 24px;
        width: 400px;
        height: 400px;
        transform: translate(100px, 100px) scale(1.2) rotate3d(1, 1, 1, 25deg);
      }
    </style>
    $_iframeTarget
  ''');
      await page().frameLocator('iframe').locator('div').click();
      expect(await page().evaluate('window._clicked'), true);
    }, skip: _transformedIframe);

    test('should click a button that is overlaid by a permission popup',
        () async {
      await page().setViewportSize(500, 500);
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <style>body, html { padding: 0; margin: 0; }</style>
    <script type='text/javascript'>
      window.addEventListener('DOMContentLoaded', () => {
        for (let i = 0; i < 100; ++i) {
          const button = document.createElement('button');
          button.textContent = i;
          button.style.setProperty('width', '50px');
          button.style.setProperty('height', '50px');
          document.body.append(button);
        }
      }, false);
    </script>
  ''');
      await page().evaluate(
          '() => { navigator.geolocation.getCurrentPosition(position => { }); }');
      for (var i = 0; i < 30; ++i) {
        await main().click('text=$i');
      }
    });

    test('should click in a transformed iframe with force', () async {
      await page().setContent('''
    <style>
      body, html, iframe { margin: 0; padding: 0; border: none; }
      iframe { background: gray; margin-left: 33px; margin-top: 24px; width: 400px; height: 400px; transform: translate(-40px, -40px) scale(0.8); }
    </style>
    $_iframeTarget
  ''');
      await page().frameLocator('iframe').locator('div').click(force: true);
      expect(await page().evaluate('window._clicked'), true);
    });

    test('should click in a nested transformed iframe', () async {
      await page().setContent('''
    <style>
      body, html, iframe { margin: 0; padding: 0; box-sizing: border-box; }
      iframe { border: 1px solid black; background: gray; margin-left: 33px; margin-top: 24px; width: 400px; height: 400px; transform: scale(0.8); }
    </style>
    <iframe srcdoc="
      <style>
        body, html, iframe { margin: 0; padding: 0; box-sizing: border-box; }
        iframe { border: 3px solid black; background: gray; margin-left: 18px; margin-top: 14px; width: 200px; height: 200px; transform: scale(0.7); }
      </style>
      <iframe srcdoc='
        <style>
          div { margin-left: 10px; margin-top: 20px; width: 2px; height: 2px; }
        </style>
        <div>Target</div>
      '></iframe>
    "></iframe>
  ''');
      final locator =
          page().frameLocator('iframe').frameLocator('iframe').locator('div');
      await locator.evaluate(
          "(div) => { div.addEventListener('click', () => window.top['_clicked'] = true); }");
      await locator.click();
      expect(await page().evaluate('window._clicked'), true);
    }, skip: _transformedIframe);

    test('ensure events are dispatched in the individual tasks', () async {
      await page().setContent('''
    <div id="outer" style="background: #d4d4d4; width: 60px; height: 60px;">
      <div id="inner" style="background: #adadad; width: 46px; height: 46px;"></div>
    </div>
  ''');
      await page().evaluate('''() => {
    function onClick(name) {
      console.log(`click \${name}`);
      setTimeout(function() {
        console.log(`timeout \${name}`);
      }, 0);
      void Promise.resolve().then(function() {
        console.log(`promise \${name}`);
      });
    }
    document.getElementById('inner').addEventListener('click', () => onClick('inner'));
    document.getElementById('outer').addEventListener('click', () => onClick('outer'));
  }''');
      final messages = <String>[];
      final sub = page().onConsole.listen((msg) => messages.add(msg.text()));
      addTearDown(sub.cancel);
      await page().locator('#inner').click();
      await expectPoll(() async => List.of(messages), [
        'click inner',
        'promise inner',
        'click outer',
        'promise outer',
        'timeout inner',
        'timeout outer',
      ]);
    });

    test('should click if opened select covers the button', () async {
      await page().setContent('''
    <div>
      <select>
        <option>very long text #1</option>
        <option>very long text #2</option>
        <option>very long text #3</option>
        <option>very long text #4</option>
        <option>very long text #5</option>
        <option>very long text #6</option>
      </select>
    </div>
    <div>
      <button onclick="window.__CLICKED=42">clickme</button>
    </div>
  ''');
      await main().click('select');
      await main().click('button');
      expect(await page().evaluate('window.__CLICKED'), 42);
    });

    test('should fire contextmenu event on right click in correct order',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('<button id="target">Click me</button>');
      await page().evaluate('''() => {
    const logEvent = e => console.log(e.type);
    document.addEventListener('mousedown', logEvent);
    document.addEventListener('mouseup', logEvent);
    document.addEventListener('contextmenu', logEvent);
  }''');
      final entries = <String>[];
      final sub = page().onConsole.listen((msg) => entries.add(msg.text()));
      addTearDown(sub.cancel);
      await page().getByRole('button', name: 'Click me').click(button: 'right');
      if (t.isChromium && t.isWindows) {
        await expectPoll(() async => List.of(entries),
            ['mousedown', 'mouseup', 'contextmenu']);
      } else {
        await expectPoll(() async => List.of(entries),
            ['mousedown', 'contextmenu', 'mouseup']);
      }
    });

    test('should click after a right click', () async {
      await page().setContent('''
    <button>Click me</button>
    <script>
      const button = document.querySelector('button');
      button.addEventListener('click', () => button.textContent = 'Clicked!');
    </script>
  ''');
      await page().getByRole('button').click(button: 'right');
      await page().getByRole('button').click();
      await expectPoll(
          () => page().getByRole('button').textContent(), 'Clicked!');
    });

    test('should set PointerEvent.pressure on pointerdown', () async {
      await page().setContent('''
    <button id="target">Click me</button>
    <script>
      window['pressures'] = [];
      document.addEventListener('pointerdown', e => window['pressures'].push(['pointerdown', e.pressure]));
      document.addEventListener('pointerup', e => window['pressures'].push(['pointerup', e.pressure]));
    </script>
  ''');
      await main().click('button');
      final pressures = await page().evaluate('() => window["pressures"]');
      expect(
          pressures,
          containsAll([
            ['pointerdown', 0.5],
            ['pointerup', 0],
          ]));
    });

    test('should set PointerEvent.pressure on pointermove', () async {
      // The 1280x720 viewport of upstream's fixture: this port's newContext
      // has none, and in a shorter window the click lands in the middle of
      // the visible part of the 500px div, not at its centre.
      await page().setViewportSize(1280, 720);
      await page().setContent('''
    <body style="margin: 0; padding: 0;">
      <div id="target" style="width: 500px; height: 500px; background-color: red;"></div>
      <script>
        window['pressures'] = [];
        document.addEventListener('pointermove', e => window['pressures'].push([e.pressure, e.clientX, e.clientY]));
      </script>
    </body>
  ''');
      await main().click('div#target');
      await page().mouse.move(10, 10);
      await page().mouse.down();
      await page().mouse.move(250, 250);
      await page().mouse.up();
      await page().mouse.move(50, 50);
      expect(
          await page().evaluate('() => window["pressures"]'),
          containsAll([
            [0, 250, 250],
            [0, 10, 10],
            [0.5, 250, 250],
            [0, 50, 50],
          ]));
    });

    test('should click into shadow root with slotted div', () async {
      await page().setContent('''
    <my-button>
      <template shadowrootmode="open">
        <button><slot></slot></button>
      </template>
      <div>Foo</div>
    </my-button>
  ''');
      await page().getByRole('button', name: 'Foo').click();
    });

    test('should click shadow root button', () async {
      await page().setContent('''
    <my-button>
      <template shadowrootmode="open">
        <button><slot></slot></button>
      </template>
      <div>Foo</div>
    </my-button>
  ''');
      await page().locator('my-button').click();
    });

    test('should click with tweened mouse movement', () async {
      await page().setContent('''
    <body style="margin: 0; padding: 0; height: 500px; width: 500px;">
      <div style="position: relative; top: 280px; left: 150px; width: 100px; height: 40px">Click me</div>
    </body>
  ''');

      // The test becomes flaky on WebKit without next line.
      if (t.isWebKit) {
        await page().evaluate('() => new Promise(requestAnimationFrame)');
      }
      await page().mouse.move(100, 100);
      await page().evaluate('''() => {
    window['result'] = [];
    document.addEventListener('mousemove', event => {
      window['result'].push([event.clientX, event.clientY]);
    });
  }''');
      // Centerpoint at 150 + 100/2, 280 + 40/2 = 200, 300
      await page().locator('div').click(steps: 5);
      expect(await page().evaluate('result'), [
        [120, 140],
        [140, 180],
        [160, 220],
        [180, 260],
        [200, 300],
      ]);
    });

    // `__testHookNoAutoWaiting` do upstream: o porte o passa pela zona de
    // `runWithActionTestHooks`. A mensagem do upstream comeca por
    // `locator.click: `, que o porte nao prefixa.
    Future<Object> clickWithoutWaiting(Locator locator) =>
        errorOf(runWithActionTestHooks(
            const ActionTestHooks(noAutoWaiting: true), () => locator.click()));

    test('should not wait with noAutoWaiting', () async {
      await page().setContent('<button>click me</button>');
      final error = await clickWithoutWaiting(page().locator('#target'));
      expect('$error', contains('Element(s) not found'));
    });

    test('should not wait with noAutoWaiting 2', () async {
      await page().setContent('''
    <style>
      div:hover button {
        margin-left: 200px;
      }
    </style>
    <div>
      <button>click me</button>
    </div>
  ''');
      final error = await clickWithoutWaiting(page().locator('button'));
      expect('$error', contains('<div>…</div> intercepts pointer events'));
    },
        skip: 'fixme(porte): sem o interceptador de hit target do upstream '
            '(setupHitTargetInterceptor), o porte so confere o alvo antes de '
            'mover o mouse; o hover que tira o botao do lugar passa despercebido');

    test('should not wait with noAutoWaiting 3', () async {
      await page().setContent('<button disabled>click me</button>');
      final error = await clickWithoutWaiting(page().locator('button'));
      expect('$error', contains('Element is not enabled'));
    });
  });
}
