// Porte de tests/page/page-focus.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
//
// O Chromium do porte e o headless novo, nao o headless shell: os testes que
// o upstream pula fora do shell ficam pulados aqui.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-focus.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    Future<dynamic> active(String prop) =>
        page().evaluate('() => document.activeElement.$prop');

    test('should work @smoke', () async {
      await page().setContent('<div id=d1 tabIndex=0></div>');
      expect(await active('nodeName'), 'BODY');
      await main().focus('#d1');
      expect(await active('id'), 'd1');
    }, skip: t.isFirefox ? 'upstream it.skip(firefox && !isBidi)' : null);

    test('should emit focus event', () async {
      await page().setContent('<div id=d1 tabIndex=0></div>');
      var focused = false;
      await page().exposeFunction('focusEvent', (_) => focused = true);
      await main().evalOnSelector(
          '#d1', "(d1) => d1.addEventListener('focus', window['focusEvent'])");
      await main().focus('#d1');
      await expectPoll(() async => focused, true);
    });

    test('should emit blur event', () async {
      await page().setContent(
          '<div id=d1 tabIndex=0>DIV1</div><div id=d2 tabIndex=0>DIV2</div>');
      await main().focus('#d1');
      var focused = false;
      var blurred = false;
      await page().exposeFunction('focusEvent', (_) => focused = true);
      await page().exposeFunction('blurEvent', (_) => blurred = true);
      await main().evalOnSelector(
          '#d1', "(d1) => d1.addEventListener('blur', window['blurEvent'])");
      await main().evalOnSelector(
          '#d2', "(d2) => d2.addEventListener('focus', window['focusEvent'])");
      await main().focus('#d2');
      await expectPoll(() async => focused, true);
      await expectPoll(() async => blurred, true);
    });

    test('should traverse focus', () async {
      await page().setContent('<input id="i1"><input id="i2">');
      var focused = false;
      await page().exposeFunction('focusEvent', (_) => focused = true);
      await main().evalOnSelector(
          '#i2', "(i2) => i2.addEventListener('focus', window['focusEvent'])");
      await main().focus('#i1');
      await page().keyboard.type('First');
      await page().keyboard.press('Tab');
      await page().keyboard.type('Last');
      await expectPoll(() async => focused, true);
      expect(await main().evalOnSelector('#i1', '(e) => e.value'), 'First');
      expect(await main().evalOnSelector('#i2', '(e) => e.value'), 'Last');
    });

    test('should traverse focus in all directions', () async {
      await page()
          .setContent('<input value="1"><input value="2"><input value="3">');
      await page().keyboard.press('Tab');
      expect(await active('value'), '1');
      await page().keyboard.press('Tab');
      expect(await active('value'), '2');
      await page().keyboard.press('Tab');
      expect(await active('value'), '3');
      await page().keyboard.press('Shift+Tab');
      expect(await active('value'), '2');
      await page().keyboard.press('Shift+Tab');
      expect(await active('value'), '1');
    });

    test('should traverse only form elements', () async {
      await page().setContent('''
    <input id="input-1">
    <button id="button">button</button>
    <a href id="link">link</a>
    <input id="input-2">
  ''');
      Future<void> press(String key, String id) async {
        await page().keyboard.press(key);
        expect(await active('id'), id, reason: key);
      }

      await press('Tab', 'input-1');
      await press('Tab', 'input-2');
      await press('Shift+Tab', 'input-1');
      await press('Alt+Tab', 'button');
      await press('Alt+Tab', 'link');
      await press('Alt+Tab', 'input-2');
      await press('Alt+Shift+Tab', 'link');
      await press('Alt+Shift+Tab', 'button');
      await press('Alt+Shift+Tab', 'input-1');
    },
        skip: !t.isMac || !t.isWebKit
            ? 'Chromium and WebKit both have settings for tab traversing all '
                'links, but it is only on by default in WebKit.'
            : null);

    test('clicking checkbox should activate it', () async {
      await page().setContent('<input type=checkbox></input>');
      await main().click('input');
      expect(await active('nodeName'), 'INPUT');
    }, skip: t.isWebKit ? 'Safari does not focus on click' : null);

    String? tabCycleSkip() {
      if (t.isChromium) return 'Chromium keeps input focused.';
      if (t.isFirefox) return 'fixme: upstream it.fixme(firefox)';
      return null;
    }

    test('tab should cycle between single input and browser', () async {
      await page().setContent('''<label for="input1">input1</label>
    <input id="input1">
    <script>
    {
      window.focusEvents = [];
      const input = document.getElementById('input1');
      input.addEventListener('blur', () => focusEvents.push('blur'));
      input.addEventListener('focus', () => focusEvents.push('focus'));
    }
    </script>''');
      Future<dynamic> events() => page().evaluate('() => window.focusEvents');
      expect(await active('tagName'), 'BODY');
      await page().keyboard.press('Tab');
      expect(await active('id'), 'input1');
      expect(await events(), ['focus']);
      await page().keyboard.press('Tab');
      expect(await active('tagName'), 'BODY');
      expect(await events(), ['focus', 'blur']);
      await page().keyboard.press('Tab');
      expect(await active('id'), 'input1');
      expect(await events(), ['focus', 'blur', 'focus']);
    }, skip: tabCycleSkip());

    test('tab should cycle between document elements and browser', () async {
      await page().setContent('''
    <input id="input1">
    <input id="input2">
    <script>
      window.focusEvents = [];
      {
        const input = document.getElementById('input1');
        input.addEventListener('blur', () => focusEvents.push('blur1'));
        input.addEventListener('focus', () => focusEvents.push('focus1'));
      }
      {
        const input = document.getElementById('input2');
        input.addEventListener('blur', () => focusEvents.push('blur2'));
        input.addEventListener('focus', () => focusEvents.push('focus2'));
      }
    </script>''');
      Future<dynamic> events() => page().evaluate('() => window.focusEvents');
      expect(await active('tagName'), 'BODY');
      await page().keyboard.press('Tab');
      expect(await active('id'), 'input1');
      expect(await events(), ['focus1']);
      await page().keyboard.press('Tab');
      expect(await active('id'), 'input2');
      expect(await events(), ['focus1', 'blur1', 'focus2']);
      await page().keyboard.press('Tab');
      expect(await active('tagName'), 'BODY');
      expect(await events(), ['focus1', 'blur1', 'focus2', 'blur2']);
      await page().keyboard.press('Tab');
      expect(await active('id'), 'input1');
      expect(await events(), ['focus1', 'blur1', 'focus2', 'blur2', 'focus1']);
    }, skip: tabCycleSkip());

    test(
        'keeps focus on element when attempting to focus a non-focusable element',
        () async {
      await page().setContent('''
      <div id="focusable" tabindex="0">focusable</div>
      <div id="non-focusable">not focusable</div>
      <script>
        window.eventLog = [];
        const focusable = document.getElementById("focusable");
        focusable.addEventListener('blur', () => window.eventLog.push('blur focusable'));
        focusable.addEventListener('focus', () => window.eventLog.push('focus focusable'));
        const nonFocusable = document.getElementById("non-focusable");
        nonFocusable.addEventListener('blur', () => window.eventLog.push('blur non-focusable'));
        nonFocusable.addEventListener('focus', () => window.eventLog.push('focus non-focusable'));
      </script>
    ''');
      await page().locator('#focusable').click();
      expect(await page().evaluate('() => document.activeElement?.id'),
          'focusable');
      await page().locator('#non-focusable').focus();
      expect(await page().evaluate('() => document.activeElement?.id'),
          'focusable');
      expect(await page().evaluate('() => window["eventLog"]'),
          ['focus focusable']);
    });
  });
}
