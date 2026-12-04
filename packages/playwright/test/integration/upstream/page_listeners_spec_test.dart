// Porte de tests/page/page-listeners.spec.ts.
//
// O spec testa `page.removeAllListeners(event, { behavior })`, que espera
// (`wait`) ou ignora (`ignoreErrors`) os handlers async ainda rodando. No
// porte os eventos sao streams: um ouvinte e uma `StreamSubscription`, o
// `cancel()` nao espera handlers em andamento e nao ha `removeAllListeners`.
// Os testes ficam com `skip: 'API: ...'` e o codigo mais proximo que compila.
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _noRemoveAllListeners =
    'API: Page nao tem removeAllListeners(event, {behavior}); os eventos sao '
    'streams e cancel() nao espera nem filtra erros dos handlers';

void main() {
  pageSpecs('page-listeners.spec.ts', (t) {
    Page page() => t.page;

    test('should not throw with ignoreErrors', () async {
      final reachedHandler = Completer<void>();
      final releaseHandler = Completer<void>();
      final sub = page().onConsole.listen((_) async {
        if (!reachedHandler.isCompleted) reachedHandler.complete();
        await releaseHandler.future;
        throw Exception('Error in console handler');
      });
      await page().evaluate('console.log(1)');
      await reachedHandler.future;
      // Upstream: `await page.removeAllListeners('console',
      // { behavior: 'ignoreErrors' })`.
      await sub.cancel();
      releaseHandler.complete();
      await page().waitForTimeout(const Duration(seconds: 1));
    }, skip: _noRemoveAllListeners);

    test('should wait', () async {
      final reachedHandler = Completer<void>();
      final releaseHandler = Completer<void>();
      var value = 0;
      final sub = page().onConsole.listen((_) async {
        if (!reachedHandler.isCompleted) reachedHandler.complete();
        value = 42;
      });
      await page().evaluate('console.log(1)');
      await reachedHandler.future;
      // Upstream: `page.removeAllListeners('console', { behavior: 'wait' })`.
      final removePromise = sub.cancel();
      releaseHandler.complete();
      await removePromise;
      expect(value, 42);
    }, skip: _noRemoveAllListeners);

    test('wait should throw', () async {
      final reachedHandler = Completer<void>();
      final releaseHandler = Completer<void>();
      final sub = page().onConsole.listen((_) async {
        if (!reachedHandler.isCompleted) reachedHandler.complete();
        await releaseHandler.future;
        throw Exception('Error in handler');
      });
      await page().evaluate('console.log(1)');
      await reachedHandler.future;
      // Upstream: `removeAllListeners('console', { behavior: 'wait' })`
      // rejeita com o erro do handler.
      final removePromise = sub.cancel();
      releaseHandler.complete();
      expect('${await errorOf(removePromise)}', contains('Error in handler'));
    }, skip: _noRemoveAllListeners);
  });
}
