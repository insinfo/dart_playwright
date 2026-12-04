// Porte de tests/page/page-add-init-script-callback.spec.ts.
//
// O spec inteiro testa o terceiro argumento `{ exposeFunctions: true }` de
// `page.addInitScript`, que deixa o argumento do script carregar funcoes do
// cliente (chamadas pela pagina como bindings), e o `Disposable` que ele
// devolve. O `addInitScript` do porte recebe so `(String script, {arg})`, com
// `arg` codificado como JSON, e devolve `Future<void>`: nenhum dos testes
// compila como no upstream. Ficam todos com `skip: 'API: ...'`, com o corpo
// do upstream em comentario e o codigo mais proximo que compila.
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noExposeFunctions =
    'API: addInitScript nao tem a opcao exposeFunctions (arg e so JSON, sem '
    'funcoes Dart)';

void main() {
  pageSpecs('page-add-init-script-callback.spec.ts', (t) {
    Page page() => t.page;

    test('should drop functions without the exposeFunctions option', () async {
      // Upstream: `addInitScript(({ cb }) => { window.cbType = typeof cb },
      // { cb: () => {} })` e espera 'undefined': a funcao e descartada na
      // serializacao. No porte `arg` passa por jsonEncode, que rejeita uma
      // closure Dart em vez de descarta-la.
      await page().addInitScript('({ cb }) => { window.cbType = typeof cb; }',
          arg: {'cb': null});
      await page().goto(t.server.EMPTY_PAGE);
      expect(await page().evaluate('() => window.cbType'), 'undefined');
    },
        skip: 'API: arg do addInitScript e JSON; uma funcao Dart no arg lanca '
            'em vez de ser descartada como no upstream');

    test('should throw when the script is not a function', () async {
      // Upstream: `addInitScript({ content: 'window.foo = 1;' }, undefined,
      // { exposeFunctions: true })` rejeita com 'Passing functions requires
      // the init script to be a function'.
    }, skip: _noExposeFunctions);

    test('should call a function passed as an argument', () async {
      // Upstream: o script chama `await cb(1); await cb(2);` e o cliente
      // recebe [1, 2].
    }, skip: _noExposeFunctions);

    test('should accept a function as the whole argument', () async {
      // Upstream: `addInitScript(async cb => window.result = await cb('a'),
      // async s => s + 'b', { exposeFunctions: true })` -> 'ab'.
    }, skip: _noExposeFunctions);

    test('should pass arguments to the callback', () async {
      // Upstream: `cb(1, 'two', { three: 3 }, [4])` chega ao cliente com os
      // mesmos argumentos.
    }, skip: _noExposeFunctions);

    test('should return the callback result to the page', () async {
      // Upstream: `window.result = await double(21)` -> 42.
    }, skip: _noExposeFunctions);

    test('should propagate callback errors to the page', () async {
      // Upstream: o callback lanca 'boom' e a pagina recebe a rejeicao.
    }, skip: _noExposeFunctions);

    test('should support multiple callbacks', () async {
      // Upstream: `(await add(2, 3)) + (await mul(2, 3))` -> 11.
    }, skip: _noExposeFunctions);

    test('should survive a navigation and keep working', () async {
      // Upstream: `window.cb = cb`; cb(1) -> 2 na primeira pagina e cb(2) ->
      // 4 depois de navegar para outra origem; o cliente recebe [1, 2].
    }, skip: _noExposeFunctions);

    test('should work in a child frame', () async {
      // Upstream: em frames/one-frame.html o cliente recebe [42, 42], uma vez
      // por documento.
    }, skip: _noExposeFunctions);

    test('should not register the callback on the global object', () async {
      // Upstream: nenhuma propriedade `__pw_fn_*` fica em globalThis.
    }, skip: _noExposeFunctions);

    test('should remove exposed functions after dispose', () async {
      // Upstream: depois de `disposable.dispose()` e de navegar,
      // `typeof window.cb` e 'undefined' e o cliente so recebeu [1].
    }, skip: _noExposeFunctions);
  });
}
