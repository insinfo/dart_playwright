// Porte de tests/page/jshandle-to-string.spec.ts.
//
// Os ramos de `channel` BiDi (`bidi-chrom*`, `moz-firefox*`) do upstream nao
// se aplicam: os navegadores sao os de fabrica.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('jshandle-to-string.spec.ts', (t) {
    Page page() => t.page;

    test('should work for primitives', () async {
      final numberHandle = await page().evaluateHandle('() => 2');
      expect(numberHandle.toString(), '2');
      final stringHandle = await page().evaluateHandle("() => 'a'");
      expect(stringHandle.toString(), 'a');
    });

    test('should work for complicated objects', () async {
      final aHandle = await page().evaluateHandle('() => window');
      if (!t.isFirefox) {
        expect(aHandle.toString(), 'Window');
      } else {
        expect(aHandle.toString(), 'JSHandle@object');
      }
    });

    test('should beautifully render sparse arrays', () async {
      final [msg as ConsoleMessage, _] = await Future.wait([
        page().waitForEvent<ConsoleMessage>('console'),
        page().evaluateHandle('''() => {
          const a = [];
          a[1] = 1;
          a[10] = 2;
          a[100] = 3;
          console.log(a);
        }'''),
      ]);
      if (t.isFirefox) {
        expect(msg.text(), 'Array');
      } else {
        expect(msg.text(), '[empty, 1, empty x 8, 2, empty x 89, 3]');
      }
    });

    test('should work for promises', () async {
      // wrap the promise in an object, otherwise we will await.
      final wrapperHandle =
          await page().evaluateHandle('() => ({ b: Promise.resolve(123) })');
      final bHandle = await wrapperHandle.getProperty('b');
      expect(bHandle.toString(), 'Promise');
    });

    test('should work with different subtypes @smoke', () async {
      Future<String> str(String expression) async =>
          (await page().evaluateHandle(expression)).toString();
      expect(await str('(function(){})'), contains('function'));
      expect(await str('12'), '12');
      expect(await str('true'), 'true');
      expect(await str('undefined'), 'undefined');
      expect(await str('"foo"'), 'foo');
      expect(await str('Symbol()'), 'Symbol()');
      expect(await str('new Map()'), contains('Map'));
      expect(await str('new Set()'), contains('Set'));
      expect(await str('[]'), contains('Array'));
      expect(await str('null'), 'null');
      final bodyHandle = await page().evaluateHandle('document.body');
      await expectPoll(
          () async => bodyHandle.toString(), 'JSHandle@<body></body>');
      expect(await str('new WeakMap()'), 'WeakMap');
      expect(await str('new WeakSet()'), 'WeakSet');
      expect(await str('new Error()'), contains('Error'));
      expect(await str('new Proxy({}, {})'),
          t.isChromium ? 'Proxy(Object)' : 'Proxy');
    });

    test('should work with previewable subtypes', () async {
      Future<String> str(String expression) async =>
          (await page().evaluateHandle(expression)).toString();
      expect(await str('/foo/'), '/foo/');
      expect(await str('new Date(0)'), contains('GMT'));
      expect(await str('new Int32Array()'), contains('Int32Array'));
    }, skip: t.isFirefox ? 'upstream pula no firefox (fora do BiDi)' : null);
  });
}
