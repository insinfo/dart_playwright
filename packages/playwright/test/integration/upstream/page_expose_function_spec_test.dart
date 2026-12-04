// Porte de tests/page/page-expose-function.spec.ts.
//
// No porte o callback de `exposeFunction` recebe a lista de argumentos
// (`(args) => ...`) e o de `exposeBinding` recebe `(source, args)`. Os dois
// devolvem `Future<void>`, sem o `Disposable` do upstream.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-expose-function.spec.ts', (t) {
    Page page() => t.page;

    test('exposeBinding should work @smoke', () async {
      BindingSource? bindingSource;
      await page().exposeBinding('add', (source, args) {
        bindingSource = source;
        return args[0] + args[1];
      });
      final result = await page().evaluate('''async function() {
    return window['add'](5, 6);
  }''');
      expect(bindingSource!.context, same(page().context()));
      expect(bindingSource!.page, same(page()));
      expect(bindingSource!.frame, page().mainFrame());
      expect(result, 11);
    });

    test('should work', () async {
      await page().exposeFunction('compute', (args) => args[0] * args[1]);
      final result = await page().evaluate('''async function() {
    return await window['compute'](9, 4);
  }''');
      expect(result, 36);
    });

    test('should dispose', () async {
      // Upstream: `const binding = await page.exposeFunction(...)`;
      // depois de `binding.dispose()`, chamar `window.compute` rejeita com
      // 'is not a function'.
      await page().exposeFunction('compute', (args) => args[0] * args[1]);
      final result = await page().evaluate('''async function() {
    return await window['compute'](9, 4);
  }''');
      expect(result, 36);
    },
        skip: 'API: exposeFunction devolve Future<void>, sem o Disposable '
            '(dispose) do upstream');

    test('should work with handles and complex objects', () async {
      final fooHandle = await page().evaluateHandle('''() => {
    window['fooValue'] = { bar: 2 };
    return window['fooValue'];
  }''');
      await page().exposeFunction('handle', (args) {
        return [
          {'foo': fooHandle}
        ];
      });
      final equals = await page().evaluate('''async function() {
    const value = await window['handle']();
    const [{ foo }] = value;
    return foo === window['fooValue'];
  }''');
      expect(equals, true);
    },
        skip: 'API: o resultado de exposeFunction viaja como JSON; um JSHandle '
            'no resultado nao e aceito');

    test('should throw exception in page context', () async {
      await page().exposeFunction('woof', (args) {
        throw Exception('WOOF WOOF');
      });
      final result = await page().evaluate('''async () => {
    try {
      await window['woof']();
    } catch (e) {
      return { message: e.message, stack: e.stack };
    }
  }''') as Map;
      expect(result['message'], contains('WOOF WOOF'));
      expect(result['stack'], contains('page_expose_function_spec_test.dart'));
    });

    test('should support throwing "null"', () async {
      // Upstream: o callback faz `throw null` e a pagina recebe `null` no
      // catch. Dart nao deixa lancar null.
    }, skip: 'API: Dart nao permite `throw null`');

    test('should be callable from-inside addInitScript', () async {
      var called = false;
      await page().exposeFunction('woof', (args) {
        called = true;
      });
      await page().addInitScript("() => window['woof']()");
      await page().reload();
      await expectPoll(() async => called, true);
    });

    test('should survive navigation', () async {
      await page().exposeFunction('compute', (args) => args[0] * args[1]);

      await page().goto(t.server.EMPTY_PAGE);
      final result = await page().evaluate('''async function() {
    return await window['compute'](9, 4);
  }''');
      expect(result, 36);
    });

    test('should await returned promise', () async {
      await page()
          .exposeFunction('compute', (args) => Future.value(args[0] * args[1]));

      final result = await page().evaluate('''async function() {
    return await window['compute'](3, 5);
  }''');
      expect(result, 15);
    });

    test('should work on frames', () async {
      await page()
          .exposeFunction('compute', (args) => Future.value(args[0] * args[1]));

      await page().goto('${t.server.PREFIX}/frames/nested-frames.html');
      final frame = page().frames()[1];
      final result = await frame.evaluate('''async function() {
    return await window['compute'](3, 5);
  }''');
      expect(result, 15);
    });

    test('should work on frames before navigation', () async {
      await page().goto('${t.server.PREFIX}/frames/nested-frames.html');
      await page()
          .exposeFunction('compute', (args) => Future.value(args[0] * args[1]));

      final frame = page().frames()[1];
      final result = await frame.evaluate('''async function() {
    return await window['compute'](3, 5);
  }''');
      expect(result, 15);
    });

    test('should work after cross origin navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().exposeFunction('compute', (args) => args[0] * args[1]);

      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      final result = await page().evaluate('''async function() {
    return await window['compute'](9, 4);
  }''');
      expect(result, 36);
    });

    test('should work with complex objects', () async {
      await page().exposeFunction('complexObject', (args) {
        final a = args[0] as Map;
        final b = args[1] as Map;
        return {'x': a['x'] + b['x']};
      });
      final result = await page().evaluate(
          "async () => window['complexObject']({ x: 5 }, { x: 2 })") as Map;
      expect(result['x'], 7);
    });

    test('should throw for duplicate registrations', () async {
      await page().exposeFunction('foo', (args) {});
      final error = await errorOf(page().exposeFunction('foo', (args) {}));
      expect(
          '$error',
          contains(
              'page.exposeFunction: Function "foo" has been already registered'));
    });

    test('should work with setContent', () async {
      await page()
          .exposeFunction('compute', (args) => Future.value(args[0] * args[1]));
      await page().setContent('<script>window.result = compute(3, 2)</script>');
      expect(await page().evaluate('window.result'), 6);
    });

    test('should alias Window, Document and Node', () async {
      Object? object;
      await page().exposeBinding('log', (source, args) => object = args[0]);
      await page().evaluate('window.log([window, document, document.body])');
      expect(object, ['ref: <Window>', 'ref: <Document>', 'ref: <Node>']);
    },
        skip: 'API: os argumentos do binding viajam como JSON; Window/Document/'
            'Node nao viram "ref: <...>" e o ciclo de window lanca');

    test('should serialize cycles', () async {
      Object? object;
      await page().exposeBinding('log', (source, args) => object = args[0]);
      await page().evaluate('const a = {}; a.b = a; window.log(a)');
      final a = object as Map;
      expect(a['b'], same(a));
    },
        skip: 'API: os argumentos do binding viajam como JSON; referencias '
            'ciclicas lancam "Cannot serialize the arguments"');

    test('should work with overridden console object', () async {
      await page().evaluate('() => window.console = null');
      expect(await page().evaluate('() => window.console === null'), true);
      await page().exposeFunction('add', (args) => args[0] + args[1]);
      expect(await page().evaluate('add(5, 6)'), 11);
    });

    test('should work with busted Array.prototype.map/push', () async {
      t.server.setRoute('/test', (req, res) async {
        res.statusCode = 200;
        res.headers.set('content-type', 'text/html');
        res.write('''<script>
      Array.prototype.map = null;
      Array.prototype.push = null;
    </script>''');
        await res.close();
      });
      await page().goto('${t.server.PREFIX}/test');
      await page().exposeFunction('add', (args) => args[0] + args[1]);
      expect(await page().evaluate('add(5, 6)'), 11);
    });

    test('should fail with busted Array.prototype.toJSON', () async {
      await page()
          .evaluateHandle(r"""() => Array.prototype.toJSON = () => '"[]"'""");

      await page().exposeFunction('add', (args) => args[0] + args[1]);
      final error = await errorOf(page().evaluate('add(5, 6)'));
      expect(
          '$error',
          contains('serializedArgs is not an array. This can happen when '
              'Array.prototype.toJSON is defined incorrectly'));

      expect(await page().evaluate('() => ([]).toJSON()'), '"[]"');
    });

    test('exposeBinding should work in parallel', () async {
      await Future.wait([
        page().exposeBinding('foo', (source, args) => 42),
        page().exposeBinding('bar', (source, args) => 42),
      ]);
      await page().evaluate('''() => {
    window.foo();
    window.bar();
  }''');
    });
  });
}
