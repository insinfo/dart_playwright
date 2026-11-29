// Porte de tests/library/page-event-crash.spec.ts.
//
// O `crash` do upstream: `chrome://crash` no Chromium e `Page.crash` na
// sessao da pagina no Firefox e no WebKit (o `toImpl(page).delegate._session`
// do upstream e o `corePageOf(page)` daqui).
import 'dart:async';

import 'package:playwright/playwright.dart';
import 'package:playwright_core/src/server/firefox/ff_page.dart';
import 'package:playwright_core/src/server/webkit/wk_page.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-event-crash.spec.ts', (t) {
    Page page() => t.page;

    void crash() {
      final core = corePageOf(page());
      if (t.isChromium) {
        unawaited(page().goto('chrome://crash').catchError((Object _) => null));
      } else if (core is WkPage) {
        unawaited(core.session
            .sendToTarget('Page.crash')
            .catchError((Object _) => <String, dynamic>{}));
      } else if (core is FfPage) {
        unawaited(core.session
            .send('Page.crash', <String, dynamic>{}).then<void>((_) {},
                onError: (Object _) {}));
      }
    }

    void expectCrashError(Object? error) {
      expect(error, isNotNull, reason: 'action should reject after crash');
      // In Firefox, crashed page is sometimes "closed".
      if (t.isFirefox) {
        expect(
            '$error'.contains('has been closed') ||
                '$error'.contains('crashed'),
            isTrue,
            reason: '$error');
      } else {
        expect('$error', contains('crashed'));
      }
    }

    Future<Object?> errorOrNull(Future<Object?> future) =>
        future.then<Object?>((_) => null, onError: (Object e) => e);

    test('should emit crash event when page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      final crashed = page().onCrash.first;
      crash();
      await crashed;
    });

    test('should throw on any action after page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      final crashed = page().onCrash.first;
      crash();
      await crashed;
      expectCrashError(await errorOrNull(page().evaluate('() => {}')));
      expectCrashError(await errorOrNull(page().goto(t.server.EMPTY_PAGE)));
      expectCrashError(await errorOrNull(page().reload()));
    });

    // O `expect(locator).toBeVisible()` do upstream e do playwright_test;
    // aqui a mesma espera, pelo `waitFor` do locator.
    test('expect should not hang when page crashed', () async {
      final expectPromise = errorOrNull(page().getByText('child').waitFor());
      crash();
      expect(await expectPromise, isNotNull);
    });

    test('should cancel waitForEvent when page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      final promise = errorOrNull(page().waitForEvent<Object?>('response'));
      crash();
      final error = await promise;
      expect('$error', contains('Page crashed'));
    });

    test('should cancel navigation when page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      t.server
          .setRoute('/one-style.css', (req, res) => Completer<void>().future);
      final promise =
          errorOrNull(page().goto('${t.server.PREFIX}/one-style.html'));
      await page()
          .waitForNavigation(waitUntil: WaitUntilState.domcontentloaded);
      crash();
      final error = await promise;
      expect('$error', contains('Page crashed'));
    });

    // Extra do porte: a mensagem do waiter de navegacao do cliente
    // (frame.ts#_setupNavigationWaiter).
    test('should cancel waitForNavigation when page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      final promise = errorOrNull(page().waitForNavigation());
      crash();
      final error = await promise;
      expect('$error', contains('Navigation failed because page crashed!'));
    });

    test('should be able to close context when page crashes', () async {
      await page().setContent('<div>This page should crash</div>');
      final crashed = page().onCrash.first;
      crash();
      await crashed;
      await page().context().close();
    });

    test('should be able to close page after crash', () async {
      await page().setContent('<div>This page should crash</div>');
      final crashed = page().onCrash.first;
      crash();
      await crashed;
      await page().close();
      expect(page().isClosed(), isTrue);
    });
  });
}
