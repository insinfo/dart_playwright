// Porte de tests/page/page-add-init-script.spec.ts.
//
// `page.addInitScript` do porte recebe o codigo como texto (uma expressao de
// funcao e chamada; o resto roda como lista de comandos), sem o objeto
// `{ path, content }`: o `path` do upstream vira a leitura do arquivo aqui.
// Ele devolve `Future<void>`, sem o `Disposable` do upstream.
//
// tamperable.html e injectedfile.js nao estao em test/assets; o teste os
// serve com o conteudo do upstream.
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _tamperable = '''<script>
    window.result = window.injected;
</script>''';

const _injectedFile = '''window.__injected = 42;
window.injected = 123;
window.__injectedError = new Error('hi');
''';

void main() {
  pageSpecs('page-add-init-script.spec.ts', (t) {
    Page page() => t.page;

    setUp(() {
      t.server.setContent('/tamperable.html', _tamperable, 'text/html');
    });

    test('should evaluate before anything else on the page', () async {
      await page().addInitScript('''function() {
    window['injected'] = 123;
  }''');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['result']"), 123);
    });

    test('should work with a path', () async {
      final dir = await Directory.systemTemp.createTemp('pw_init_script');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/injectedfile.js')
        ..writeAsStringSync(_injectedFile);
      // O `{ path }` do upstream: o porte recebe o conteudo do arquivo.
      await page().addInitScript(file.readAsStringSync());
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['result']"), 123);
    });

    test('should work with content @smoke', () async {
      await page().addInitScript('window["injected"] = 123');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['result']"), 123);
    });

    test('should throw without path and content', () async {
      // Upstream: `page.addInitScript({ foo: 'bar' })` rejeita com
      // 'Either path or content property must be present'. O porte recebe o
      // codigo como String, entao nao ha objeto de opcoes a validar.
    },
        skip: 'API: addInitScript recebe so o codigo (String), sem o objeto '
            '{ path, content } que o upstream valida');

    test('should work with trailing comments', () async {
      await page().addInitScript('// comment');
      await page().addInitScript('window.secret = 42;');
      await page().goto('data:text/html,<html></html>');
      expect(await page().evaluate('secret'), 42);
    });

    test('should support multiple scripts', () async {
      await page().addInitScript('''function() {
    window['script1'] = 1;
  }''');
      await page().addInitScript('''function() {
    window['script2'] = 2;
  }''');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['script1']"), 1);
      expect(await page().evaluate("() => window['script2']"), 2);
    });

    test('should work with CSP', () async {
      // O `server.setCSP` do upstream.
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers
            .set('Content-Security-Policy', 'script-src ${t.server.PREFIX}');
        await t.server.serveFile(req.raw);
      });
      await page().addInitScript('''function() {
    window['injected'] = 123;
  }''');
      await page().goto('${t.server.PREFIX}/empty.html');
      expect(await page().evaluate("() => window['injected']"), 123);

      // Make sure CSP works.
      try {
        await page().addScriptTag(content: 'window.e = 10;');
      } catch (_) {}
      expect(await page().evaluate("() => window['e']"), isNull);
    });

    test('should work after a cross origin navigation', () async {
      await page().goto(t.server.CROSS_PROCESS_PREFIX);
      await page().addInitScript('''function() {
    window['injected'] = 123;
  }''');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['result']"), 123);
    });

    test('should remove init script after dispose', () async {
      // Upstream: `const disposable = await page.addInitScript(...)`, navega,
      // `await disposable.dispose()`, navega de novo e espera
      // `window.result` undefined.
      await page().addInitScript('''function() {
    window['injected'] = 123;
  }''');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['result']"), 123);
    },
        skip: 'API: addInitScript devolve Future<void>, sem o Disposable '
            '(dispose) do upstream');

    test('should remove one of multiple init scripts after dispose', () async {
      // Upstream: descarta so o primeiro script com `disposable1.dispose()` e
      // espera script1 undefined e script2 == 2 depois de navegar.
      await page().addInitScript('''function() {
    window['script1'] = 1;
  }''');
      await page().addInitScript('''function() {
    window['script2'] = 2;
  }''');
      await page().goto('${t.server.PREFIX}/tamperable.html');
      expect(await page().evaluate("() => window['script1']"), 1);
      expect(await page().evaluate("() => window['script2']"), 2);
    },
        skip: 'API: addInitScript devolve Future<void>, sem o Disposable '
            '(dispose) do upstream');

    test('init script should run only once in iframe', () async {
      final messages = <String>[];
      final sub = page().onConsole.listen((event) {
        if (event.text().startsWith('init script:')) {
          messages.add(event.text());
        }
      });
      addTearDown(sub.cancel);
      await page().addInitScript(
          "() => console.log('init script:', location.pathname || 'no url yet')");
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(messages, [
        'init script: /frames/one-frame.html',
        'init script: ${t.isFirefox ? 'no url yet' : '/frames/frame.html'}',
      ]);
    });
  });
}
