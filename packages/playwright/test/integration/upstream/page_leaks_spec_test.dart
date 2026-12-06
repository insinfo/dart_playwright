// Porte de tests/page/page-leaks.spec.ts.
//
// O upstream le o mapa `globalThis.leakedJSHandles` do servidor (handles
// nunca liberados), que o porte nao expoe: essa verificacao fica de fora. Os
// `WeakRef` ficam nos dois mundos do frame principal, como no upstream, pela
// opcao `world` publica, com o `page.requestGC()` publico. A faixa
// `[from, to)` vale para a soma dos dois mundos: os botoes estaticos seguem
// vivos e os dinamicos tem de ser coletados. O `expect(...).toBeVisible()`
// e o `expectPoll` sobre `isVisible`, e o `expect(...).toPass()` e o
// `_toPass` abaixo.
//
// `new WeakRef(el)` poe `el` na lista KeepDuringJob, que segura o alvo ate o
// fim do job (ClearKeptObjects). O JSC so a esvazia quando a pagina roda uma
// tarefa, e um evaluate do inspetor nao fecha job: no headless WebKit do
// macOS da CI, com o utility world criado, a pagina fica ociosa e os 27
// botoes seguem vivos por mais `requestGC()` que se peca. Antes de contar,
// `_weakRefCount` deixa a pagina rodar uma tarefa.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _worlds = [EvaluationWorld.main, EvaluationWorld.utility];

Future<void> _weakRefObjects(Page page, String selector) async {
  for (final world in _worlds) {
    await page.evaluate('''selector => {
      const elements = document.querySelectorAll(selector);
      globalThis.weakRefs = globalThis.weakRefs || [];
      for (const element of elements)
        globalThis.weakRefs.push(new WeakRef(element));
    }''', arg: selector, world: world);
  }
}

Future<int> _weakRefCount(Page page) async {
  await page.evaluate('() => new Promise(r => setTimeout(r, 50))');
  var count = 0;
  for (final world in _worlds) {
    await page.requestGC();
    count += await page.evaluate(
        '() => globalThis.weakRefs.filter(r => !!r.deref()).length',
        world: world) as int;
  }
  return count;
}

/// O `expect(async () => ...).toPass()` do upstream.
Future<void> _toPass(Future<void> Function() body,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    try {
      await body();
      return;
    } on TestFailure {
      if (DateTime.now().isAfter(deadline)) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _checkWeakRefs(Page page, int from, int to) => _toPass(() async {
      final count = await _weakRefCount(page);
      expect(count, greaterThanOrEqualTo(from));
      expect(count, lessThan(to));
    });

void main() {
  pageSpecs('page-leaks.spec.ts', (t) {
    Page page() => t.page;

    test('click should not leak', () async {
      await page().setContent('''
        <button>static button 1</button>
        <button>static button 2</button>
        <div id="buttons"></div>
      ''');

      for (var i = 0; i < 25; ++i) {
        await page().evaluate('''i => {
          const element = document.createElement('button');
          element.textContent = 'dynamic ' + i;
          document.getElementById('buttons').appendChild(element);
        }''', arg: i);
        await page().locator('#buttons > button').last.click();
      }

      await _weakRefObjects(page(), 'button');
      await page().evaluate('''() => {
        document.getElementById('buttons').textContent = '';
      }''');

      // expect(leakedJSHandles()).toBeFalsy();
      await _checkWeakRefs(page(), 2, 25);
    });

    test('fill should not leak', () async {
      await page().setContent('''
        <input value="static input 1"</input>
        <input value="static input 2"</input>
        <div id="inputs"></div>
      ''');

      for (var i = 0; i < 25; ++i) {
        await page().evaluate('''() => {
          const element = document.createElement('input');
          document.getElementById('inputs').appendChild(element);
        }''');
        await page().locator('#inputs > input').last.fill('input $i');
      }

      await _weakRefObjects(page(), 'input');
      await page().evaluate('''() => {
        document.getElementById('inputs').textContent = '';
      }''');

      // expect(leakedJSHandles()).toBeFalsy();
      await _checkWeakRefs(page(), 2, 25);
    });

    test('expect should not leak', () async {
      await page().setContent('''
        <button>static button 1</button>
        <button>static button 2</button>
        <div id="buttons"></div>
      ''');
      await _weakRefObjects(page(), 'button');

      for (var i = 0; i < 25; ++i) {
        await page().evaluate('''i => {
          const element = document.createElement('button');
          element.textContent = 'dynamic ' + i;
          document.getElementById('buttons').appendChild(element);
        }''', arg: i);
        await expectPoll(
            () => page().locator('#buttons > button').last.isVisible(), true);
      }

      await _weakRefObjects(page(), 'button');
      await page().evaluate('''() => {
        document.getElementById('buttons').textContent = '';
      }''');

      // expect(leakedJSHandles()).toBeFalsy();
      await _checkWeakRefs(page(), 2, 25);
    });

    test('waitFor should not leak', () async {
      await page().setContent('''
        <button>static button 1</button>
        <button>static button 2</button>
        <div id="buttons"></div>
      ''');

      for (var i = 0; i < 25; ++i) {
        await page().evaluate('''i => {
          const element = document.createElement('button');
          element.textContent = 'dynamic ' + i;
          document.getElementById('buttons').appendChild(element);
        }''', arg: i);
        await page().locator('#buttons > button').last.waitFor();
      }

      await _weakRefObjects(page(), 'button');
      await page().evaluate('''() => {
        document.getElementById('buttons').textContent = '';
      }''');

      // expect(leakedJSHandles()).toBeFalsy();
      await _checkWeakRefs(page(), 2, 25);
    });
  });
}
