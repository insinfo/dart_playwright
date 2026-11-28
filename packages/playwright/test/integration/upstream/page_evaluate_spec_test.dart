// Porte de tests/page/page-evaluate.spec.ts.
//
// O argumento do `Page.evaluate` do porte vai como JSON: os testes cujo
// assunto e transferir NaN, -0, typed arrays, datas ou handles ficam como
// `API ausente`. `undefined` volta como `null`; um `Error` volta como
// `EvaluatedJsError`; data, URL e RegExp como DateTime, Uri e RegExp.
import 'package:playwright/playwright.dart';
import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show EvaluatedJsError;
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noArg = 'API ausente: argumento nao-JSON em Page.evaluate '
    '(NaN, -0, Infinity, undefined, Date, RegExp, Map, typed array, handle)';
const _ffThrown = 'fixme(porte): Juggler devolve exceptionDetails vazio para '
    'um valor primitivo lancado';

void main() {
  pageSpecs('page-evaluate.spec.ts', (t) {
    Page page() => t.page;

    test('should work @smoke', () async {
      expect(await page().evaluate('() => 7 * 3'), 21);
    });

    test('should transfer arrays', () async {
      expect(await page().evaluate('(a) => a', arg: [1, 2, 3]), [1, 2, 3]);
    });

    test('should transfer arrays as arrays, not objects', () async {
      expect(await page().evaluate('(a) => Array.isArray(a)', arg: [1, 2, 3]),
          true);
    });

    test('should work with unicode chars', () async {
      expect(await page().evaluate("(a) => a['中文字符']", arg: {'中文字符': 42}), 42);
    });

    test('should work with large strings', () async {
      final expected = 'x' * 40000;
      expect(await page().evaluate('(data) => data', arg: expected), expected);
    });

    test('should work with large unicode strings', () async {
      final expected = '🎭' * 10000;
      expect(await page().evaluate('(data) => data', arg: expected), expected);
    });

    test('should work from-inside an exposed function', () async {
      await page().exposeFunction('callController', (args) async {
        return await page()
            .evaluate('({ a, b }) => a * b', arg: {'a': args[0], 'b': args[1]});
      });
      expect(await page().evaluate('''async function() {
    return await window['callController'](9, 3);
  }'''), 27);
    });

    test('should return complex objects', () async {
      final object = {'foo': 'bar!'};
      final result = await page().evaluate('(a) => a', arg: object);
      expect(identical(result, object), false);
      expect(result, object);
    });

    test('should properly serialize null arguments', () async {
      // `arg: null` e "sem argumento" no porte; o parametro chega undefined e
      // volta como null, que e o que o upstream confere.
      expect(await page().evaluate('(x) => x', arg: null), isNull);
    });

    test('should ignore dangerous object keys', () async {
      final result = await page().evaluate('(arg) => arg', arg: {
        '__proto__': {'polluted': true},
        'safeKey': 'safeValue',
      });
      expect(result, {'safeKey': 'safeValue'});
    });

    test('should be able to throw a tricky error', () async {
      final windowHandle = await page().evaluateHandle('() => window');
      final errorText = await windowHandle
          .jsonValue()
          .then<String>((_) => '', onError: (Object e) => '$e');
      final error = await errorOf(page().evaluate(
          '(errorText) => { throw new Error(errorText); }',
          arg: errorText));
      expect('$error', contains(errorText));
    });

    test('should jsonValue() date', () async {
      final resultHandle = await page().evaluateHandle(
          "() => ({ date: new Date('2020-05-27T01:31:38.506Z') })");
      expect(await resultHandle.jsonValue(),
          {'date': DateTime.parse('2020-05-27T01:31:38.506Z')});
    });

    test('should jsonValue() url', () async {
      final resultHandle = await page()
          .evaluateHandle("() => ({ url: new URL('https://example.com') })");
      expect(await resultHandle.jsonValue(),
          {'url': Uri.parse('https://example.com/')});
    });

    test('should not use toJSON in jsonValue', () async {
      final resultHandle = await page()
          .evaluateHandle("() => ({ toJSON: () => 'string', data: 'data' })");
      expect(await resultHandle.jsonValue(),
          {'data': 'data', 'toJSON': <String, dynamic>{}});
    });

    for (final name in [
      'should transfer NaN',
      'should transfer -0',
      'should transfer Infinity',
      'should transfer -Infinity',
      'should roundtrip unserializable values',
      'should roundtrip promise to value',
      'should roundtrip promise to unserializable values',
      'should transfer typed arrays',
    ]) {
      test(name, () {}, skip: _noArg);
    }

    test('should transfer bigint', () async {
      expect(await page().evaluate('() => 42n'), BigInt.from(42));
      // A metade com argumento (`a => a, 17n`) nao tem como ser portada.
    });

    test('should transfer maps as empty objects', () {}, skip: _noArg);

    test('should modify global environment', () async {
      await page().evaluate('() => window["globalVar"] = 123');
      expect(await page().evaluate('globalVar'), 123);
    });

    test('should evaluate in the page context', () async {
      await page().goto('${t.server.PREFIX}/global-var.html');
      expect(await page().evaluate('globalVar'), 123);
    });

    test('should return undefined for objects with symbols', () async {
      expect(await page().evaluate("() => [Symbol('foo4')]"), [null]);
      expect(await page().evaluate('''() => {
    const a = {};
    a[Symbol('foo4')] = 42;
    return a;
  }'''), <String, dynamic>{});
      expect(
          await page().evaluate("() => ({ foo: [{ a: Symbol('foo4') }] })"), {
        'foo': [
          {'a': null}
        ]
      });
    });

    for (final name in [
      'should work with function shorthands',
    ]) {
      test(name, () {}, skip: _noArg);
    }

    test('should throw when evaluation triggers reload', () async {
      final error = await errorOf(page().evaluate('''() => {
    location.reload();
    return new Promise(() => { });
  }'''));
      expect('$error', contains('navigation'));
    });

    test('should await promise', () async {
      expect(await page().evaluate('() => Promise.resolve(8 * 7)'), 56);
    });

    test('should work right after framenavigated', () async {
      Future<dynamic>? frameEvaluation;
      final sub = page().onFrameNavigated.listen((frame) {
        frameEvaluation ??= frame.evaluate('() => 6 * 7');
      });
      addTearDown(sub.cancel);
      await page().goto(t.server.EMPTY_PAGE);
      expect(await frameEvaluation, 42);
    });

    test('should work right after a cross-origin navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      Future<dynamic>? frameEvaluation;
      final sub = page().onFrameNavigated.listen((frame) {
        frameEvaluation ??= frame.evaluate('() => 6 * 7');
      });
      addTearDown(sub.cancel);
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      expect(await frameEvaluation, 42);
    }, skip: t.isWebKit ? kWebKitProcessSwap : null);

    test('should reject promise with exception', () async {
      final error =
          await errorOf(page().evaluate('() => not_existing_object.property'));
      expect('$error', contains('not_existing_object'));
    });

    test('should support thrown strings as error messages', () async {
      final error = await errorOf(page().evaluate("() => { throw 'qwerty'; }"));
      expect('$error', contains('qwerty'));
    }, skip: t.isFirefox ? _ffThrown : null);

    test('should support thrown numbers as error messages', () async {
      final error = await errorOf(page().evaluate('() => { throw 100500; }'));
      expect('$error', contains('100500'));
    }, skip: t.isFirefox ? _ffThrown : null);

    test('should return NaN', () async {
      expect((await page().evaluate('() => NaN') as double).isNaN, true);
    });

    test('should return -0', () async {
      final result = await page().evaluate('() => -0') as double;
      expect(result == 0 && result.isNegative, true);
    });

    test('should return Infinity', () async {
      expect(await page().evaluate('() => Infinity'), double.infinity);
    });

    test('should return -Infinity', () async {
      expect(await page().evaluate('() => -Infinity'), double.negativeInfinity);
    });

    test('should work with overwritten Promise', () async {
      await page().evaluate('''() => {
    const originalPromise = window.Promise;
    class Promise2 {
      static all(arg) {
        return wrap(originalPromise.all(arg));
      }
      static race(arg) {
        return wrap(originalPromise.race(arg));
      }
      static resolve(arg) {
        return wrap(originalPromise.resolve(arg));
      }
      constructor(f) {
        this._promise = new originalPromise(f);
      }
      then(f, r) {
        return wrap(this._promise.then(f, r));
      }
      catch(f) {
        return wrap(this._promise.catch(f));
      }
      finally(f) {
        return wrap(this._promise.finally(f));
      }
    }
    const wrap = p => {
      const result = new Promise2(() => { });
      result._promise = p;
      return result;
    };
    window.Promise = Promise2;
    window['__Promise2'] = Promise2;
  }''');
      expect(await page().evaluate('''() => {
    const p = Promise.all([Promise.race([]), new Promise(() => { }).then(() => { })]);
    return p instanceof window['__Promise2'];
  }'''), true);
      expect(await page().evaluate('() => Promise.resolve(42)'), 42);
    });

    for (final name in [
      'should throw when passed more than one parameter',
      'should accept "undefined" as one of multiple parameters',
      'should properly serialize undefined arguments',
    ]) {
      test(name, () {}, skip: _noArg);
    }

    test('should properly serialize undefined fields', () async {
      // `{a: undefined}` volta como `{a: null}`: Dart nao tem undefined.
      expect(await page().evaluate('() => ({ a: undefined })'), {'a': null});
    });

    test('should return undefined properties', () async {
      final value = await page().evaluate('() => ({ a: undefined })')
          as Map<String, dynamic>;
      expect(value.containsKey('a'), true);
    });

    test('should properly serialize null fields', () async {
      expect(await page().evaluate('() => ({ a: null })'), {'a': null});
    });

    test('should properly serialize PerformanceMeasure object', () async {
      final result = await page().evaluate('''() => {
    performance.mark('start');
    performance.mark('end');
    performance.measure('my-measure', 'start', 'end');
    return performance.getEntriesByType('measure');
  }''') as List;
      expect(result, hasLength(1));
      final entry = result.single as Map;
      expect(entry['duration'], isA<num>());
      expect(entry['entryType'], 'measure');
      expect(entry['name'], 'my-measure');
      expect(entry['startTime'], isA<num>());
    });

    test('should properly serialize window.performance object', () async {
      final result = await page().evaluate('() => performance') as Map;
      expect(
          result['navigation'],
          {'redirectCount': 0, 'type': isA<num>()}
              .map((k, v) => MapEntry(k, v)));
      expect(result['timeOrigin'], isA<num>());
      final timing = result['timing'] as Map;
      for (final key in [
        'connectEnd',
        'connectStart',
        'domComplete',
        'domContentLoadedEventEnd',
        'domContentLoadedEventStart',
        'domInteractive',
        'domLoading',
        'domainLookupEnd',
        'domainLookupStart',
        'fetchStart',
        'loadEventEnd',
        'loadEventStart',
        'navigationStart',
        'redirectEnd',
        'redirectStart',
        'requestStart',
        'responseEnd',
        'responseStart',
        'secureConnectionStart',
        'unloadEventEnd',
        'unloadEventStart',
      ]) {
        expect(timing[key], isA<num>(), reason: key);
      }
    });

    test('should return undefined for non-serializable objects', () async {
      expect(await page().evaluate('() => function() {}'), isNull);
    });

    test('should throw for too deep reference chain', () {},
        skip:
            'fixme(porte): o serializador do porte nao limita a profundidade');
    test('should throw for too deep reference chain 2', () {},
        skip:
            'fixme(porte): o serializador do porte nao limita a profundidade');

    for (final name in [
      'should throw usable message for unserializable shallow function',
      'should throw usable message for unserializable object one deep function',
      'should throw usable message for unserializable object nested function',
      'should throw usable message for unserializable array nested function',
    ]) {
      test(name, () {}, skip: _noArg);
    }

    test('should alias Window, Document and Node', () async {
      expect(await page().evaluate('[window, document, document.body]'),
          ['ref: <Window>', 'ref: <Document>', 'ref: <Node>']);
    });

    test('should work for circular object', () async {
      final result = await page().evaluate('''() => {
    const a = {};
    a.b = a;
    return a;
  }''') as Map;
      expect(identical(result['b'], result), true);
    });

    test('should accept a string', () async {
      expect(await page().evaluate('1 + 2'), 3);
    });

    test('should accept a string with semi colons', () async {
      expect(await page().evaluate('1 + 5;'), 6);
    });

    test('should accept a string with comments', () async {
      expect(await page().evaluate('2 + 5;\n// do some math!'), 7);
    });

    test('should accept element handle as an argument', () {}, skip: _noArg);
    test('should throw if underlying element was disposed', () {},
        skip: _noArg);

    test('should simulate a user gesture', () async {
      expect(await page().evaluate('''() => {
    document.body.appendChild(document.createTextNode('test'));
    document.execCommand('selectAll');
    return document.execCommand('copy');
  }'''), true);
    });

    test('should throw a nice error after a navigation', () async {
      final errorPromise = errorOf(
          page().evaluate('() => new Promise(f => window["__resolve"] = f)'));
      await Future.wait([
        page().waitForNavigation(),
        page().evaluate('''() => {
      window.location.reload();
      setTimeout(() => window['__resolve'](42), 1000);
    }'''),
      ]);
      expect('${await errorPromise}', contains('navigation'));
    });

    test('should not throw an error when evaluation does a navigation',
        () async {
      await page().goto('${t.server.PREFIX}/one-style.html');
      final result = await page().evaluate('''() => {
    window.location.href = '/empty.html';
    return [42];
  }''');
      expect(result, [42]);
    });

    test(
        'should not throw an error when evaluation does a synchronous navigation and returns an object',
        () async {
      final result = await page().evaluate('''() => {
    window.location.reload();
    return { a: 42 };
  }''');
      expect(result, {'a': 42});
    });

    test(
        'should not throw an error when evaluation does a synchronous navigation and returns undefined',
        () async {
      final result = await page().evaluate('''() => {
    window.location.reload();
    return undefined;
  }''');
      expect(result, isNull);
    });

    test('should transfer 100Mb of data from page to node.js', () async {
      final a = await page()
          .evaluate("() => Array(100 * 1024 * 1024 + 1).join('a')") as String;
      expect(a.length, 100 * 1024 * 1024);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'should throw error with detailed information on exception inside promise ',
        () async {
      final error = await errorOf(page().evaluate('''() => new Promise(() => {
    throw new Error('Error in promise');
  })'''));
      expect('$error', contains('Error in promise'));
    });

    test('should work even when JSON is set to null', () async {
      await page().evaluate(
          '() => { window.JSON.stringify = null; window.JSON = null; }');
      expect(await page().evaluate('() => ({ abc: 123 })'), {'abc': 123});
    });

    test('should await promise from popup', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final result = await page().evaluate('''() => {
    const win = window.open('about:blank');
    return new win['Promise'](f => f(42));
  }''');
      expect(result, 42);
    });

    test('should work with new Function() and CSP', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers
            .set('Content-Security-Policy', 'script-src ${t.server.PREFIX}');
        await t.server.serveFile(req.raw);
      });
      await page().goto('${t.server.PREFIX}/empty.html');
      expect(
          await page().evaluate("() => new Function('return true')()"), true);
    });

    test('should work with non-strict expressions', () async {
      expect(await page().evaluate('''() => {
    y = 3.14;
    return y;
  }'''), 3.14);
    });

    test('should respect use strict expression', () async {
      final error = await errorOf(page().evaluate('''() => {
    'use strict';
    variableY = 3.14;
    return variableY;
  }'''));
      expect('$error', contains('variableY'));
    });

    test('should not leak utility script', () async {
      expect(await page().evaluate('this === window'), true);
    });

    test('should not leak handles', () async {
      final error = await errorOf(page().evaluate('handles.length'));
      expect('$error', contains(' handles'));
    });

    test('should work with CSP', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('Content-Security-Policy', "script-src 'self'");
        await t.server.serveFile(req.raw);
      });
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().evaluate('() => 2 + 2'), 4);
    });

    test('should evaluate exception with a function on the stack', () async {
      final error = await page().evaluate('''() => {
    return (function functionOnStack() {
      return new Error('error message');
    })();
  }''') as EvaluatedJsError;
      expect(error.message, 'error message');
      expect(error.stack, contains('functionOnStack'));
    });

    test('should evaluate exception', () async {
      final error = await page().evaluate('''() => {
    function innerFunction() {
      const e = new Error('error message');
      e.name = 'foobar';
      return e;
    }
    return innerFunction();
  }''');
      expect(error, isA<EvaluatedJsError>());
      error as EvaluatedJsError;
      expect(error.message, 'error message');
      expect(error.name, 'foobar');
      expect(error.stack, contains('innerFunction'));
    });

    test('should pass exception argument', () {}, skip: _noArg);

    test('should evaluate date', () async {
      final result = await page()
          .evaluate("() => ({ date: new Date('2020-05-27T01:31:38.506Z') })");
      expect(result, {'date': DateTime.parse('2020-05-27T01:31:38.506Z')});
    });

    test('should roundtrip date', () {}, skip: _noArg);
    test('should roundtrip regex', () {}, skip: _noArg);

    test('should evaluate url', () async {
      final result = await page()
          .evaluate("() => ({ url: new URL('https://example.com') })");
      expect(result, {'url': Uri.parse('https://example.com/')});
    });

    test('should roundtrip url', () {}, skip: _noArg);

    test('should not use toJSON when evaluating', () async {
      final result = await page()
          .evaluate("() => ({ toJSON: () => 'string', data: 'data' })");
      expect(result, {'data': 'data', 'toJSON': <String, dynamic>{}});
    });

    test('should not use Array.prototype.toJSON when evaluating', () async {
      final result = await page().evaluate('''() => {
    Array.prototype.toJSON = () => 'busted';
    return [1, 2, 3];
  }''');
      expect(result, [1, 2, 3]);
    });

    test(
        'should not add a toJSON property to newly created Arrays after evaluation',
        () async {
      await page().evaluate('() => []');
      expect(await page().evaluate("() => 'toJSON' in []"), false);
    });

    test('should ignore buggy toJSON', () async {
      final result = await page().evaluate('''() => {
    class Foo {
      toJSON() {
        throw new Error('Bad');
      }
    }
    class Bar {
      get toJSON() {
        throw new Error('Also bad');
      }
    }
    return { foo: new Foo(), bar: new Bar() };
  }''');
      expect(result, {'foo': <String, dynamic>{}, 'bar': <String, dynamic>{}});
    });

    test('should not expose the injected script export', () async {
      expect(await page().evaluate('typeof pwExport === "undefined"'), true);
    });

    test('should throw when frame is detached', () async {
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      final frame = page().frames()[1];
      final promise = errorOf(frame.evaluate('() => new Promise(() => {})'));
      await detachFrame(page(), 'frame1');
      final error = await promise;
      expect(
          '$error',
          matches(
              RegExp('Frame was detached|Execution context was destroyed')));
    });

    for (final (name, script) in [
      (
        'should work with overridden Object.defineProperty',
        '''
    Object.create = null;
    Object.defineProperty = null;
    Object.getOwnPropertyDescriptor = null;
    Object.getOwnPropertyNames = null;
    Object.getPrototypeOf = null;
    Object.prototype.hasOwnProperty = null;
    '''
      ),
      (
        'should work with busted Array.prototype.map/push',
        '''
      Array.prototype.map = null;
      Array.prototype.push = null;
    '''
      ),
    ]) {
      test(name, () async {
        t.server.setRoute('/test', (req, res) async {
          res.headers.set('content-type', 'text/html');
          res.write('<script>$script</script>');
          await res.close();
        });
        await page().goto('${t.server.PREFIX}/test');
        expect(await page().evaluate('1+2'), 3);
      });
    }

    test('should work with overridden globalThis.Window/Document/Node',
        () async {
      for (final testCase in [
        '() => globalThis.Window = {}',
        '() => globalThis.Document = {}',
        '() => globalThis.Node = {}',
        '() => globalThis.Window = null',
        '() => globalThis.Document = null',
        '() => globalThis.Node = null',
      ]) {
        await page().goto(t.server.EMPTY_PAGE);
        await page().evaluate(testCase);
        expect(await page().evaluate('1+2'), 3, reason: testCase);
        expect(await page().evaluate("() => ['foo']"), ['foo'],
            reason: testCase);
      }
    });

    test('should work with overridden URL/Date/RegExp', () async {
      for (final testCase in [
        "() => globalThis.URL = 'foo'",
        "() => globalThis.RegExp = 'foo'",
        "() => globalThis.Date = 'foo'",
      ]) {
        await page().goto(t.server.EMPTY_PAGE);
        await page().evaluate(testCase);
        expect(await page().evaluate('1+2'), 3, reason: testCase);
        expect(await page().evaluate("() => ({ 'a': 2023 })"), {'a': 2023},
            reason: testCase);
      }
    });

    test('should work with Array.from/map', () async {
      expect(await page().evaluate('''() => {
    const r = (str, amount) => Array.from(Array(amount)).map(() => str).join('');
    return r('([a-f0-9]{2})', 3);
  }'''), '([a-f0-9]{2})([a-f0-9]{2})([a-f0-9]{2})');
    });

    test('should work with a using declaration', () async {
      final disposed = await page().evaluate('''() => {
    let disposed = false;
    {
      using r = { [Symbol.dispose]: () => { disposed = true; } };
      void r;
    }
    return disposed;
  }''');
      expect(disposed, true);
    }, skip: t.isWebKit ? 'WebKit does not support using declarations' : null);
  });
}
