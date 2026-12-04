// Porte de tests/page/page-evaluate-callback.spec.ts.
//
// O porte nao tem a opcao `exposeFunctions` de evaluate/evaluateHandle
// (Page, Frame, JSHandle, Locator): uma funcao Dart no argumento so produz o
// erro de serializacao. Os testes que dependem da opcao ficam pulados com o
// corpo escrito como seria, passando as funcoes Dart em `arg` e marcando com
// `exposeFunctions: true` o lugar da opcao. O texto da funcao na mensagem de
// erro e o `toString()` da closure Dart (`Closure: () => Null`), nao o
// codigo-fonte JS.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noExposeFunctions =
    'API: evaluate sem a opcao exposeFunctions (funcoes Dart como argumento)';

void main() {
  pageSpecs('page-evaluate-callback.spec.ts', (t) {
    Page page() => t.page;

    test('should throw without the exposeFunctions option', () async {
      final error = await errorOf(
          page().evaluate('({ cb }) => cb()', arg: {'cb': () {}}));
      expect(
          error.toString(),
          contains(
              'Attempting to serialize unexpected value at position "cb": '));
    });

    test('should call a function passed as an argument', () async {
      final received = <num>[];
      await page().evaluate('''async ({ cb }) => {
        await cb(1);
        await cb(2);
      }''',
          arg: {'cb': (num n) => received.add(n)} /* exposeFunctions: true */);
      expect(received, [1, 2]);
    }, skip: _noExposeFunctions);

    test('should accept a function as the whole argument', () async {
      final received = <String>[];
      await page().evaluate('''async cb => {
        await cb('a');
        await cb('b');
      }''',
          arg: (String s) async => received.add(s) /* exposeFunctions: true */);
      expect(received, ['a', 'b']);
    }, skip: _noExposeFunctions);

    test('should pass arguments to the callback', () async {
      final args = Completer<List<Object?>>();
      unawaited(
          page().evaluate("({ cb }) => cb(1, 'two', { three: 3 }, [4])", arg: {
        'cb': (Object? a, Object? b, Object? c, Object? d) =>
            args.complete([a, b, c, d]),
      } /* exposeFunctions: true */).catchError((Object _) => null));
      expect(await args.future, [
        1,
        'two',
        {'three': 3},
        [4]
      ]);
    }, skip: _noExposeFunctions);

    test('should return the callback result to the page', () async {
      final doubled = await page().evaluate('async ({ cb }) => await cb(21)',
          arg: {'cb': (num n) async => n * 2} /* exposeFunctions: true */);
      expect(doubled, 42);
    }, skip: _noExposeFunctions);

    test('should support handle as a callback result', () async {
      final result = await page().evaluate('''async cb => {
        const value = await cb(42);
        return value + 17;
      }''',
          arg: (num n) => page().evaluateHandle('x => 2 * x',
              arg: n) /* exposeFunctions: true */);
      expect(result, 101);
    }, skip: _noExposeFunctions);

    test('should support nested handles in the callback result', () async {
      final result = await page().evaluate('''async cb => {
        const res = await cb(42);
        return res.mul[0] + res.mul[1] + res.add;
      }''', arg: (num n) async {
        final double = await page().evaluateHandle('x => 2 * x', arg: n);
        final triple = await page().evaluateHandle('x => 3 * x', arg: n);
        return {
          'mul': [double, triple],
          'add': 17
        };
      } /* exposeFunctions: true */);
      expect(result, 227);
    }, skip: _noExposeFunctions);

    test('should await an async callback result', () async {
      final value =
          await page().evaluate('async ({ cb }) => await cb(20)', arg: {
        'cb': (num n) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return n + 1;
        },
      } /* exposeFunctions: true */);
      expect(value, 21);
    }, skip: _noExposeFunctions);

    test('should propagate callback errors to the page', () async {
      final message = await page().evaluate('''async ({ cb }) => {
        try {
          await cb();
          return 'no error';
        } catch (e) {
          return e.message;
        }
      }''', arg: {
        'cb': () async => throw Exception('boom'),
      } /* exposeFunctions: true */);
      expect(message, contains('boom'));
    }, skip: _noExposeFunctions);

    test('should work with a fire-and-forget setTimeout callback', () async {
      final value = Completer<num>();
      unawaited(page().evaluate('({ cb }) => { setTimeout(() => cb(5), 0); }',
          arg: {
            'cb': (num n) => value.complete(n)
          } /* exposeFunctions */).catchError((Object _) => null));
      expect(await value.future, 5);
    }, skip: _noExposeFunctions);

    test('should support multiple callbacks', () async {
      final result = await page().evaluate('''async ({ add, mul }) => {
        return (await add(2, 3)) + (await mul(2, 3));
      }''', arg: {
        'add': (num a, num b) async => a + b,
        'mul': (num a, num b) async => a * b,
      } /* exposeFunctions: true */);
      expect(result, 11);
    }, skip: _noExposeFunctions);

    test('should work with evaluateHandle', () async {
      final received = <num>[];
      final handle = await page().evaluateHandle('''async ({ cb }) => {
        await cb(7);
        return { done: true };
      }''', arg: {
        'cb': (num n) async => received.add(n),
      } /* exposeFunctions: true */);
      expect(await handle.jsonValue(), {'done': true});
      expect(received, [7]);
    }, skip: _noExposeFunctions);

    test('should work in a child frame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final received = <num>[];
      await frame.evaluate('async ({ cb }) => { await cb(42); }', arg: {
        'cb': (num n) async => received.add(n),
      } /* exposeFunctions: true */);
      expect(received, [42]);
    }, skip: _noExposeFunctions);

    test('should route callbacks back to the calling frame', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      Future<String> greet(String where) async => 'hello $where';
      final [fromMain, fromChild] = await Future.wait([
        page().evaluate("async ({ cb }) => await cb('main')",
            arg: {'cb': greet} /* exposeFunctions: true */),
        frame.evaluate("async ({ cb }) => await cb('child')",
            arg: {'cb': greet} /* exposeFunctions: true */),
      ]);
      expect(fromMain, 'hello main');
      expect(fromChild, 'hello child');
    }, skip: _noExposeFunctions);

    test('should work with jsHandle.evaluate', () async {
      final handle = await page().evaluateHandle('() => window');
      final received = <num>[];
      await handle.evaluate('async (win, { cb }) => { await cb(99); }', arg: {
        'cb': (num n) async => received.add(n),
      } /* exposeFunctions: true */);
      expect(received, [99]);
    }, skip: _noExposeFunctions);

    test('should work with locator.evaluate', () async {
      await page().setContent('<div id=target>hello</div>');
      final received = <String>[];
      await page().locator('#target').evaluate(
          'async (element, { cb }) => { await cb(element.id); }',
          arg: {
            'cb': (String s) async => received.add(s),
          } /* exposeFunctions: true */);
      expect(received, ['target']);
    }, skip: _noExposeFunctions);

    test('should return the callback result with locator.evaluate', () async {
      await page().setContent('<div id=target>7</div>');
      final result = await page().locator('#target').evaluate('''
        async (element, { double }) => {
          return await double(+element.textContent);
        }''', arg: {
        'double': (num n) async => n * 2,
      } /* exposeFunctions: true */);
      expect(result, 14);
    }, skip: _noExposeFunctions);

    test('should propagate callback errors with locator.evaluate', () async {
      await page().setContent('<div id=target></div>');
      final message = await page().locator('#target').evaluate('''
        async (element, { cb }) => {
          try {
            await cb();
            return 'no error';
          } catch (e) {
            return e.message;
          }
        }''', arg: {
        'cb': () async => throw Exception('boom'),
      } /* exposeFunctions: true */);
      expect(message, contains('boom'));
    }, skip: _noExposeFunctions);

    test('should work with locator.evaluateHandle', () async {
      await page().setContent('<div id=target>hello</div>');
      final received = <String>[];
      // Locator.evaluateHandle do porte tambem nao recebe `arg`; o upstream
      // passa { cb: async s => received.push(s) } com exposeFunctions.
      final handle = await page().locator('#target').evaluateHandle('''
        async (element, { cb }) => {
          await cb(element.id);
          return element;
        }''');
      expect(received, ['target']);
      expect(await handle.evaluate('element => element.id'), 'target');
    },
        skip: 'API: Locator.evaluateHandle sem `arg` e evaluate sem a opcao '
            'exposeFunctions');

    test('should work with locator.evaluate inside an iframe', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final frame = await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      await frame.evaluate(
          "() => { document.body.innerHTML = '<div id=target>in-frame</div>'; }");
      final received = <String?>[];
      await page().frameLocator('#frame1').locator('#target').evaluate('''
        async (element, { cb }) => {
          await cb(element.textContent);
        }''', arg: {
        'cb': (String? text) async => received.add(text),
      } /* exposeFunctions: true */);
      expect(received, ['in-frame']);
    }, skip: _noExposeFunctions);

    test('should survive a navigation and keep working', () async {
      final received = <num>[];
      await page().evaluate('async ({ cb }) => { await cb(1); }', arg: {
        'cb': (num n) async => received.add(n),
      } /* exposeFunctions: true */);
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('async ({ cb }) => { await cb(2); }', arg: {
        'cb': (num n) async => received.add(n),
      } /* exposeFunctions: true */);
      expect(received, [1, 2]);
    }, skip: _noExposeFunctions);

    test('should not register the callback on the global object', () async {
      final result = await page().evaluate('''async ({ cb }) => {
        await cb();
        return Object.getOwnPropertyNames(globalThis)
            .filter(name => name.startsWith('__pw_fn_'));
      }''', arg: {'cb': () async {}} /* exposeFunctions: true */);
      expect(result, isEmpty);
    }, skip: _noExposeFunctions);

    test('should scope the page-side callback to the execution context',
        () async {
      await page().evaluate('({ cb }) => { window.__cb = cb; }',
          arg: {'cb': () {}} /* exposeFunctions: true */);
      expect(await page().evaluate('() => typeof window.__cb'), 'function');
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().evaluate('() => typeof window.__cb'), 'undefined');
    }, skip: _noExposeFunctions);
  });
}
