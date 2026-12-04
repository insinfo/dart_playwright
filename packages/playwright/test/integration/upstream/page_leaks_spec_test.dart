// Porte de tests/page/page-leaks.spec.ts.
//
// O upstream le dois internos do servidor que o porte nao expoe: o mapa
// `globalThis.leakedJSHandles` (handles do servidor nunca liberados) e o
// mundo `utility` de cada frame (`pageImpl.mainFrame().context('utility')`).
// O porte faz o resto: os `WeakRef` so no mundo principal, com o
// `page.requestGC()` publico, e a verificacao `leakedJSHandles()` fica de
// fora. A faixa `[from, to)` continua valendo: os botoes estaticos seguem
// vivos e os dinamicos tem de ser coletados. O `expect(...).toBeVisible()`
// e o `expectPoll` sobre `isVisible`, e o `expect(...).toPass()` e o
// `_toPass` abaixo.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

Future<void> _weakRefObjects(Page page, String selector) async {
  // Upstream: for (const world of ['main', 'utility']) ...
  await page.evaluate('''selector => {
    const elements = document.querySelectorAll(selector);
    globalThis.weakRefs = globalThis.weakRefs || [];
    for (const element of elements)
      globalThis.weakRefs.push(new WeakRef(element));
  }''', arg: selector);
}

Future<int> _weakRefCount(Page page) async {
  await page.requestGC();
  return await page.evaluate(
      '() => globalThis.weakRefs.filter(r => !!r.deref()).length') as int;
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
