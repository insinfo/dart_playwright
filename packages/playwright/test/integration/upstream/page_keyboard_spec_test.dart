// Porte de tests/page/page-keyboard.spec.ts.
//
// `page.X(seletor)` do upstream aparece como `page.mainFrame().X(seletor)`
// (ou `main().X`), que e o que o `page.X` do upstream faz por baixo: os
// testes foram escritos antes de o `Page` do porte ganhar esses atalhos.
//
// `locator.type` e o `pressSequentially`.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-keyboard.spec.ts', (t) {
    Page page() => t.page;
    Frame main() => t.page.mainFrame();
    keyboard() => t.page.keyboard;
    Future<dynamic> textareaValue() =>
        page().evaluate('() => document.querySelector("textarea").value');
    Future<dynamic> getResult() => page().evaluate('getResult()');

    Future<JSHandle> captureLastKeydown() => page().evaluateHandle('''() => {
    const lastEvent = {
      repeat: false,
      location: -1,
      code: '',
      key: '',
      metaKey: false,
      keyIdentifier: 'unsupported'
    };
    document.addEventListener('keydown', e => {
      lastEvent.repeat = e.repeat;
      lastEvent.location = e.location;
      lastEvent.key = e.key;
      lastEvent.code = e.code;
      lastEvent.metaKey = e.metaKey;
      lastEvent.keyIdentifier = 'keyIdentifier' in e && typeof e['keyIdentifier'] === 'string' && e['keyIdentifier'];
    }, true);
    return lastEvent;
  }''');

    test('should type into a textarea @smoke', () async {
      await page().evaluate('''() => {
    const textarea = document.createElement('textarea');
    document.body.appendChild(textarea);
    textarea.focus();
  }''');
      const text = 'Hello world. I am the text that was typed!';
      await keyboard().type(text);
      expect(await textareaValue(), text);
    });

    test('should move with the arrow keys', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().type('textarea', 'Hello World!');
      expect(await textareaValue(), 'Hello World!');
      for (var i = 0; i < 'World!'.length; i++) {
        await keyboard().press('ArrowLeft');
      }
      await keyboard().type('inserted ');
      expect(await textareaValue(), 'Hello inserted World!');
      await keyboard().down('Shift');
      for (var i = 0; i < 'inserted '.length; i++) {
        await keyboard().press('ArrowLeft');
      }
      await keyboard().up('Shift');
      await keyboard().press('Backspace');
      expect(await textareaValue(), 'Hello World!');
    });

    test('should send a character with ElementHandle.press', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = (await page().querySelector('textarea'))!;
      await textarea.press('a');
      expect(await textareaValue(), 'a');
      await page().evaluate('() => window.addEventListener("keydown", '
          'e => e.preventDefault(), true)');
      await textarea.press('b');
      expect(await textareaValue(), 'a');
    });

    test('should send a character with insertText', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      await keyboard().insertText('嗨');
      expect(await textareaValue(), '嗨');
      await page().evaluate('() => window.addEventListener("keydown", '
          'e => e.preventDefault(), true)');
      await keyboard().insertText('a');
      expect(await textareaValue(), '嗨a');
    });

    test('insertText should only emit input event', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      final events = await page().evaluateHandle('''() => {
    const events = [];
    document.addEventListener('keydown', e => events.push(e.type));
    document.addEventListener('keyup', e => events.push(e.type));
    document.addEventListener('keypress', e => events.push(e.type));
    document.addEventListener('input', e => events.push(e.type));
    return events;
  }''');
      await keyboard().insertText('hello world');
      expect(await jsonValue(events), ['input']);
    });

    test(
        'should emit keydown, keypress, textInput and input when typing a character',
        () async {
      await page().setContent('<input>');
      final events = await page().evaluateHandle('''() => {
    const events = [];
    for (const type of ['keydown', 'keypress', 'textInput', 'input', 'keyup'])
      document.querySelector('input').addEventListener(type, () => events.push(type));
    return events;
  }''');
      await main().focus('input');
      await keyboard().press('f');
      expect(await jsonValue(events),
          ['keydown', 'keypress', 'textInput', 'input', 'keyup']);
    });

    test('should dispatch key events in separate tasks', () async {
      await page().setContent('<input>');
      final log = await page().evaluateHandle('''() => {
    const log = [];
    const input = document.querySelector('input');
    for (const type of ['keydown', 'keypress'])
      input.addEventListener(type, () => { log.push(type); queueMicrotask(() => log.push('microtask-' + type)); });
    input.focus();
    return log;
  }''');
      await keyboard().press('a');
      expect(await jsonValue(log),
          ['keydown', 'microtask-keydown', 'keypress', 'microtask-keypress']);
    },
        skip: t.isFirefox
            ? 'Firefox/Juggler dispatches keydown and keypress in the same task'
            : null);

    test('should report shiftKey', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      const codeForKey = {'Shift': 16, 'Alt': 18, 'Control': 17};
      for (final modifierKey in codeForKey.keys) {
        await keyboard().down(modifierKey);
        expect(await getResult(),
            'Keydown: $modifierKey ${modifierKey}Left LEFT [$modifierKey]');
        await keyboard().down('!');
        if (modifierKey == 'Shift') {
          expect(
              await getResult(),
              'Keydown: ! Digit1 STANDARD [$modifierKey]\n'
              'Keypress: ! Digit1 STANDARD 33 [$modifierKey]');
        } else {
          expect(
              await getResult(), 'Keydown: ! Digit1 STANDARD [$modifierKey]');
        }
        await keyboard().up('!');
        expect(await getResult(), 'Keyup: ! Digit1 STANDARD [$modifierKey]');
        await keyboard().up(modifierKey);
        expect(await getResult(),
            'Keyup: $modifierKey ${modifierKey}Left LEFT []');
      }
    },
        skip: t.isFirefox && t.isMac
            ? 'upstream it.fail: firefox no darwin'
            : null);

    test('should report multiple modifiers', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().down('Control');
      expect(await getResult(), 'Keydown: Control ControlLeft LEFT [Control]');
      await keyboard().down('Alt');
      expect(await getResult(), 'Keydown: Alt AltLeft LEFT [Alt Control]');
      await keyboard().down(';');
      expect(await getResult(), 'Keydown: ; Semicolon STANDARD [Alt Control]');
      await keyboard().up(';');
      expect(await getResult(), 'Keyup: ; Semicolon STANDARD [Alt Control]');
      await keyboard().up('Control');
      expect(await getResult(), 'Keyup: Control ControlLeft LEFT [Alt]');
      await keyboard().up('Alt');
      expect(await getResult(), 'Keyup: Alt AltLeft LEFT []');
    });

    test('should send proper codes while typing', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().type('!');
      expect(
          await getResult(),
          [
            'Keydown: ! Digit1 STANDARD []',
            'Keypress: ! Digit1 STANDARD 33 []',
            'Keyup: ! Digit1 STANDARD []'
          ].join('\n'));
      await keyboard().type('^');
      expect(
          await getResult(),
          [
            'Keydown: ^ Digit6 STANDARD []',
            'Keypress: ^ Digit6 STANDARD 94 []',
            'Keyup: ^ Digit6 STANDARD []'
          ].join('\n'));
    });

    test('should send proper codes while typing with shift', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().down('Shift');
      await keyboard().type('~');
      expect(
          await getResult(),
          [
            'Keydown: Shift ShiftLeft LEFT [Shift]',
            'Keydown: ~ Backquote STANDARD [Shift]',
            'Keypress: ~ Backquote STANDARD 126 [Shift]',
            'Keyup: ~ Backquote STANDARD [Shift]'
          ].join('\n'));
      await keyboard().up('Shift');
    });

    test('should not type canceled events', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      await page().evaluate('''() => {
    window.addEventListener('keydown', event => {
      event.stopPropagation();
      event.stopImmediatePropagation();
      if (event.key === 'l')
        event.preventDefault();
      if (event.key === 'o')
        event.preventDefault();
    }, false);
  }''');
      await keyboard().type('Hello World!');
      expect(
          await main().evalOnSelector('textarea', '(t) => t.value'), 'He Wrd!');
    });

    test('should press plus', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('+');
      expect(
          await getResult(),
          [
            'Keydown: + Equal STANDARD []',
            'Keypress: + Equal STANDARD 43 []',
            'Keyup: + Equal STANDARD []'
          ].join('\n'));
    });

    test('should press shift plus', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('Shift++');
      expect(
          await getResult(),
          [
            'Keydown: Shift ShiftLeft LEFT [Shift]',
            'Keydown: + Equal STANDARD [Shift]',
            'Keypress: + Equal STANDARD 43 [Shift]',
            'Keyup: + Equal STANDARD [Shift]',
            'Keyup: Shift ShiftLeft LEFT []'
          ].join('\n'));
    });

    test('should support plus-separated modifiers', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('Shift+~');
      expect(
          await getResult(),
          [
            'Keydown: Shift ShiftLeft LEFT [Shift]',
            'Keydown: ~ Backquote STANDARD [Shift]',
            'Keypress: ~ Backquote STANDARD 126 [Shift]',
            'Keyup: ~ Backquote STANDARD [Shift]',
            'Keyup: Shift ShiftLeft LEFT []'
          ].join('\n'));
    });

    test('should support multiple plus-separated modifiers', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('Control+Shift+~');
      expect(
          await getResult(),
          [
            'Keydown: Control ControlLeft LEFT [Control]',
            'Keydown: Shift ShiftLeft LEFT [Control Shift]',
            'Keydown: ~ Backquote STANDARD [Control Shift]',
            'Keyup: ~ Backquote STANDARD [Control Shift]',
            'Keyup: Shift ShiftLeft LEFT [Control]',
            'Keyup: Control ControlLeft LEFT []'
          ].join('\n'));
    });

    test('should shift raw codes', () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('Shift+Digit3');
      expect(
          await getResult(),
          [
            'Keydown: Shift ShiftLeft LEFT [Shift]',
            'Keydown: # Digit3 STANDARD [Shift]',
            'Keypress: # Digit3 STANDARD 35 [Shift]',
            'Keyup: # Digit3 STANDARD [Shift]',
            'Keyup: Shift ShiftLeft LEFT []'
          ].join('\n'));
    });

    test('should specify repeat property', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      final lastEvent = await captureLastKeydown();
      await keyboard().down('a');
      expect(await lastEvent.evaluate('(e) => e.repeat'), false);
      await keyboard().press('a');
      expect(await lastEvent.evaluate('(e) => e.repeat'), true);

      await keyboard().down('b');
      expect(await lastEvent.evaluate('(e) => e.repeat'), false);
      await keyboard().down('b');
      expect(await lastEvent.evaluate('(e) => e.repeat'), true);

      await keyboard().up('a');
      await keyboard().down('a');
      expect(await lastEvent.evaluate('(e) => e.repeat'), false);
    });

    test('should type all kinds of characters', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().focus('textarea');
      const text = 'This text goes onto two lines.\nThis character is 嗨.';
      await keyboard().type(text);
      expect(await main().evalOnSelector('textarea', '(t) => t.value'), text);
    });

    test('should specify location', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final lastEvent = await captureLastKeydown();
      final textarea = (await page().querySelector('textarea'))!;
      for (final (key, location, k) in [
        ('Digit5', 0, '5'),
        ('ControlLeft', 1, 'Control'),
        ('ControlRight', 2, 'Control'),
        ('NumpadSubtract', 3, '-'),
      ]) {
        await textarea.press(key);
        expect(await lastEvent.evaluate('(e) => e.location'), location,
            reason: key);
        expect(await lastEvent.evaluate('(e) => e.key'), k, reason: key);
        expect(await lastEvent.evaluate('(e) => e.code'), key, reason: key);
      }
    });

    test('should press Enter', () async {
      await page().setContent('<textarea></textarea>');
      await main().focus('textarea');
      final lastEventHandle = await captureLastKeydown();
      Future<void> testEnterKey(
          String key, String expectedKey, String expectedCode) async {
        await keyboard().press(key);
        final lastEvent = await jsonValue(lastEventHandle) as Map;
        expect(lastEvent['key'], expectedKey, reason: 'had the wrong key');
        expect(lastEvent['code'], expectedCode, reason: 'had the wrong code');
        final value = await main().evalOnSelector('textarea', '(t) => t.value');
        expect(value, '\n', reason: 'failed to create a newline');
        await main().evalOnSelector('textarea', "(t) => t.value = ''");
      }

      await testEnterKey('Enter', 'Enter', 'Enter');
      await testEnterKey('NumpadEnter', 'Enter', 'NumpadEnter');
      await testEnterKey('\n', 'Enter', 'Enter');
      await testEnterKey('\r', 'Enter', 'Enter');
    });

    test('should press audio and media control keys', () async {
      await page().setContent('<input autofocus>');
      await main().focus('input');
      final lastEvent = await captureLastKeydown();
      final mediaKeys = [
        (
          key: 'AudioVolumeMute',
          code: t.isFirefox ? 'VolumeMute' : 'AudioVolumeMute'
        ),
        (
          key: 'AudioVolumeDown',
          code: t.isFirefox ? 'VolumeDown' : 'AudioVolumeDown'
        ),
        (
          key: 'AudioVolumeUp',
          code: t.isFirefox ? 'VolumeUp' : 'AudioVolumeUp'
        ),
        (key: 'MediaTrackNext', code: 'MediaTrackNext'),
        (key: 'MediaTrackPrevious', code: 'MediaTrackPrevious'),
        (key: 'MediaPlayPause', code: 'MediaPlayPause'),
      ];
      for (final mediaKey in mediaKeys) {
        await keyboard().press(mediaKey.key);
        expect(await lastEvent.evaluate('(e) => e.key'), mediaKey.key);
        expect(await lastEvent.evaluate('(e) => e.code'), mediaKey.code);
        expect(await lastEvent.evaluate('(e) => e.location'), 0);
      }
    });

    test('should throw on unknown keys', () async {
      var error = await errorOf(keyboard().press('NotARealKey'));
      expect('$error', contains('Unknown key: "NotARealKey"'));
      error = await errorOf(keyboard().press('ё'));
      expect('$error', contains('Unknown key: "ё"'));
      error = await errorOf(keyboard().press('😊'));
      expect('$error', contains('Unknown key: "😊"'));
    });

    test('should type emoji', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await main().type('textarea', '👹 Tokyo street Japan 🇯🇵');
      expect(await main().evalOnSelector('textarea', '(t) => t.value'),
          '👹 Tokyo street Japan 🇯🇵');
    });

    test('should type emoji into an iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await attachFrame(
          page(), 'emoji-test', '${t.server.PREFIX}/input/textarea.html');
      final frame = page().frames()[1];
      final textarea = (await frame.querySelector('textarea'))!;
      await textarea.type('👹 Tokyo street Japan 🇯🇵');
      expect(await frame.evalOnSelector('textarea', '(t) => t.value'),
          '👹 Tokyo street Japan 🇯🇵');
    });

    test('should handle selectAll', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = (await page().querySelector('textarea'))!;
      await textarea.type('some text');
      await keyboard().down('ControlOrMeta');
      await keyboard().press('a');
      await keyboard().up('ControlOrMeta');
      await keyboard().press('Backspace');
      expect(await main().evalOnSelector('textarea', '(t) => t.value'), '');
    });

    test(
        'pressing Meta should not result in any text insertion on any platform',
        () async {
      await page().setContent('<input type="text" value="hello world">');
      final input = page().locator('input');
      await expectPoll(() => input.inputValue(), 'hello world');
      await input.focus();
      await keyboard().press('Meta');
      await expectPoll(() => input.inputValue(), 'hello world');
    });

    test('should be able to prevent selectAll', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = (await page().querySelector('textarea'))!;
      await textarea.type('some text');
      await main().evalOnSelector('textarea', '''(textarea) => {
    textarea.addEventListener('keydown', event => {
      if (event.key === 'a' && (event.metaKey || event.ctrlKey))
        event.preventDefault();
    }, false);
  }''');
      await keyboard().down('ControlOrMeta');
      await keyboard().press('a');
      await keyboard().up('ControlOrMeta');
      await keyboard().press('Backspace');
      expect(await main().evalOnSelector('textarea', '(t) => t.value'),
          'some tex');
    });

    test('should support MacOS shortcuts', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      final textarea = (await page().querySelector('textarea'))!;
      await textarea.type('some text');
      // select one word backwards
      await keyboard().press('Shift+Control+Alt+KeyB');
      await keyboard().press('Backspace');
      expect(
          await main().evalOnSelector('textarea', '(t) => t.value'), 'some ');
    },
        skip: !t.isMac
            ? 'so macOS'
            : t.isFirefox
                ? 'fixme: upstream it.fixme(firefox && darwin)'
                : null);

    test('should press the meta key', () async {
      final lastEvent = await captureLastKeydown();
      await keyboard().press('Meta');
      final value = await jsonValue(lastEvent) as Map;
      expect(value['key'], 'Meta');
      expect(value['code'], 'MetaLeft');
      expect(value['metaKey'], true);
    });

    test('should work with keyboard events with empty.html', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      final lastEvent = await captureLastKeydown();
      await keyboard().press('a');
      expect(await lastEvent.evaluate('(l) => l.key'), 'a');
    });

    test('should work after a cross origin navigation', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      final lastEvent = await captureLastKeydown();
      await keyboard().press('a');
      expect(await lastEvent.evaluate('(l) => l.key'), 'a');
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should expose keyIdentifier in webkit', () async {
      final lastEvent = await captureLastKeydown();
      const keyMap = {
        'ArrowUp': 'Up',
        'ArrowDown': 'Down',
        'ArrowLeft': 'Left',
        'ArrowRight': 'Right',
        'Backspace': 'U+0008',
        'Tab': 'U+0009',
        'Delete': 'U+007F',
        'a': 'U+0041',
        'b': 'U+0042',
        'F12': 'F12',
      };
      for (final MapEntry(:key, :value) in keyMap.entries) {
        await keyboard().press(key);
        expect(await lastEvent.evaluate('(e) => e.keyIdentifier'), value,
            reason: key);
      }
    },
        skip: !t.isWebKit
            ? 'event.keyIdentifier has been removed from all browsers except WebKit'
            : null);

    test('should scroll with PageDown', () async {
      await page().goto('${t.server.PREFIX}/input/scrollable.html');
      // A click is required for WebKit to send the event into the body.
      await main().click('body');
      await keyboard().press('PageDown');
      await page().waitForFunction('() => scrollY > 0');
    });

    test('should move around the selection in a contenteditable', () async {
      await page().setContent('<div contenteditable></div>');
      await main().focus('div');
      final modifier = t.isMac ? 'Alt' : 'Control';
      await keyboard().type('Hello World');
      await keyboard().down(modifier);
      await keyboard().down('Shift');
      await keyboard().press('ArrowLeft');
      await keyboard().up('Shift');
      await keyboard().up(modifier);
      expect(await page().evaluate('() => window.getSelection().toString()'),
          'World');
    });

    test('should move to the start of the document', () async {
      await page().setContent('<div contenteditable></div>');
      await main().focus('div');
      await keyboard().type('1\n2\n3\n');
      await keyboard().press('Shift+Meta+ArrowUp');
      expect(await page().evaluate('() => window.getSelection().toString()'),
          '1\n2\n3\n');
    }, skip: !t.isMac ? 'so macOS' : null);

    test('should dispatch a click event on a button when Space gets pressed',
        () async {
      await page().setContent('<button type="button">a11y</button>');
      final actual = await page().evaluateHandle('''() => {
    const actual = { clicked: false };
    document.querySelector('button').addEventListener('click', () => (actual.clicked = true));
    return actual;
  }''');
      await main().focus('button');
      await keyboard().press('Space');
      expect((await jsonValue(actual) as Map)['clicked'], true);
    });

    test('should dispatch a click event on a button when Enter gets pressed',
        () async {
      await page().setContent('<button type="button">a11y</button>');
      final actual = await page().evaluateHandle('''() => {
    const actual = { clicked: false };
    document.querySelector('button').addEventListener('click', () => (actual.clicked = true));
    return actual;
  }''');
      await main().focus('button');
      await keyboard().press('Enter');
      expect((await jsonValue(actual) as Map)['clicked'], true);
    });

    test('should support simple copy-pasting', () async {
      await page().setContent('<div contenteditable>123</div>');
      await main().focus('div');
      await keyboard().press('ControlOrMeta+KeyA');
      await keyboard().press('ControlOrMeta+KeyC');
      await keyboard().press('ControlOrMeta+KeyV');
      await keyboard().press('ControlOrMeta+KeyV');
      expect(
          await page()
              .evaluate('() => document.querySelector("div").textContent'),
          '123123');
    });

    test('should support simple cut-pasting', () async {
      await page().setContent('<div contenteditable>123</div>');
      await main().focus('div');
      await keyboard().press('ControlOrMeta+KeyA');
      await keyboard().press('ControlOrMeta+KeyX');
      await keyboard().press('ControlOrMeta+KeyV');
      await keyboard().press('ControlOrMeta+KeyV');
      expect(
          await page()
              .evaluate('() => document.querySelector("div").textContent'),
          '123123');
    });

    test('should support undo-redo', () async {
      await page().setContent('<div contenteditable></div>');
      final div = page().locator('div');
      await expectPoll(() => div.textContent(), '');
      await div.pressSequentially('123');
      await expectPoll(() => div.textContent(), '123');
      await keyboard().press('ControlOrMeta+KeyZ');
      await expectPoll(() => div.textContent(), '');
      await keyboard().press('Shift+ControlOrMeta+KeyZ');
      await expectPoll(() => div.textContent(), '123');
    },
        skip: t.isWebKit && t.isLinux
            ? 'fixme: https://github.com/microsoft/playwright/issues/12000'
            : null);

    String shadowPage(String inner) => '''
    <html>
      <body>
        <shadow-element></shadow-element>
        <script>
          customElements.define('shadow-element', class extends HTMLElement {
            constructor() {
              super();
              this.attachShadow({ mode: 'open' });
            }

            connectedCallback() {
              this.shadowRoot.innerHTML = `
                <style>
                  .editor { padding: 1rem; margin: 1rem; border: 1px solid #ccc; }
                </style>
                $inner
              `;
            }
          });
        </script>
      </body>
    </html>
  ''';

    test('should type repeatedly in contenteditable in shadow dom', () async {
      await page().setContent(shadowPage('''
                <div class=editor contenteditable id=foo></div>
                <hr>
                <section>
                  <div class=editor contenteditable id=bar></div>
                </section>'''));
      final editor = page().locator('shadow-element > .editor').first;
      await editor.pressSequentially('This is the first box.');
      final sectionEditor = page().locator('section .editor');
      await sectionEditor.pressSequentially('This is the second box.');
      expect(await editor.textContent(), 'This is the first box.');
      expect(await sectionEditor.textContent(), 'This is the second box.');
    });

    test(
        'should type repeatedly in contenteditable in shadow dom with nested elements',
        () async {
      await page().setContent(shadowPage('''
                <div class=editor contenteditable id=foo><p>hello</p></div>
                <hr>
                <section>
                  <div class=editor contenteditable id=bar><p>world</p></div>
                </section>'''));
      final editor = page().locator('shadow-element > .editor').first;
      await editor.pressSequentially('This is the first box: ');
      final sectionEditor = page().locator('section .editor');
      await sectionEditor.pressSequentially('This is the second box: ');
      expect(await editor.textContent(), 'This is the first box: hello');
      expect(
          await sectionEditor.textContent(), 'This is the second box: world');
    });

    test('should type repeatedly in input in shadow dom', () async {
      await page().setContent(shadowPage('''
                <input class=editor id=foo>
                <hr>
                <section>
                  <input class=editor id=bar>
                </section>'''));
      final editor = page().locator('shadow-element > .editor').first;
      await editor.pressSequentially('This is the first box.');
      final sectionEditor = page().locator('section .editor');
      await sectionEditor.pressSequentially('This is the second box.');
      expect(await editor.inputValue(), 'This is the first box.');
      expect(await sectionEditor.inputValue(), 'This is the second box.');
    });

    test('type to non-focusable element should maintain old focus', () async {
      await page().setContent('''
    <div id="focusable" tabindex="0">focusable div</div>
    <div id="non-focusable-and-non-editable">non-editable, non-focusable</div>
  ''');
      await page().locator('#focusable').focus();
      expect(await page().evaluate('() => document.activeElement?.id'),
          'focusable');
      await page()
          .locator('#non-focusable-and-non-editable')
          .pressSequentially('foo');
      expect(await page().evaluate('() => document.activeElement?.id'),
          'focusable');
    });

    test('should dispatch insertText after context menu was opened', () async {
      await page().goto('${t.server.PREFIX}/input/textarea.html');
      await page().evaluate('''() => {
    window['contextMenuPromise'] = new Promise(x => {
      window.addEventListener('contextmenu', x, false);
    });
  }''');
      final box = (await page().locator('textarea').boundingBox())!;
      final cx = box.x + box.width / 2;
      final cy = box.y + box.height / 2;
      await page().mouse.click(cx, cy, button: 'right');
      await page().evaluate('() => window["contextMenuPromise"]');
      await keyboard().insertText('嗨');
      await expectPoll(() => page().locator('textarea').inputValue(), '嗨');
    },
        skip: t.isChromium && t.isWindows
            ? 'context menu support is best-effort for Linux and MacOS'
            : null);

    test('should type after context menu was opened', () async {
      await page().evaluate('''() => {
    window['keys'] = [];
    window.addEventListener('keydown', event => window['keys'].push(event.key));
    window['contextMenuPromise'] = new Promise(x => {
      window.addEventListener('contextmenu', x, false);
    });
  }''');
      await page().mouse.move(100, 100);
      await page().mouse.down(button: 'right');
      await page().evaluate('() => window["contextMenuPromise"]');
      await keyboard().down('ArrowDown');
      await expectPoll(() => page().evaluate('window.keys'), ['ArrowDown']);
    },
        skip: t.isChromium && t.isWindows
            ? 'context menu support is best-effort for Linux and MacOS'
            : null);

    test('should have correct Keydown/Keyup order when pressing Escape key',
        () async {
      await page().goto('${t.server.PREFIX}/input/keyboard.html');
      await keyboard().press('Escape');
      expect(await getResult(),
          'Keydown: Escape Escape STANDARD []\nKeyup: Escape Escape STANDARD []');
    });

    test('should close dialog on Escape key press in contenteditable',
        () async {
      await page().setContent('''
    <dialog>
      <div contenteditable>Edit Me</div>
    </dialog>
  ''');
      final dialog = page().locator('dialog');
      final widget = dialog.locator('[contenteditable]');
      await dialog.evaluate('(node) => node.showModal()');
      await expectPoll(() => dialog.evaluate('(node) => node.open'), true);
      await expectPoll(() => widget.isVisible(), true);
      await widget.press('Escape');
      await expectPoll(() => dialog.evaluate('(node) => node.open'), false);
      await expectPoll(() => widget.isVisible(), false);
    });
  });
}
