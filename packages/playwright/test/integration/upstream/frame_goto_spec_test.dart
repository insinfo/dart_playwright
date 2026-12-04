// Porte de tests/page/frame-goto.spec.ts.
//
// As rotas que o upstream deixa penduradas (`() => {}`) aqui devolvem um
// futuro que nunca completa; as que respondem depois guardam o
// `HttpResponse` e o fecham quando o teste quiser.
import 'dart:async';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('frame-goto.spec.ts', (t) {
    Page page() => t.page;

    test('should navigate subframes @smoke', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      expect(page().frames()[0].url(), contains('/frames/one-frame.html'));
      expect(page().frames()[1].url(), contains('/frames/frame.html'));

      final response = (await page().frames()[1].goto(t.server.EMPTY_PAGE))!;
      expect(response.ok(), true);
      expect(response.frame(), page().frames()[1]);
    });

    test('should reject when frame detaches', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');

      t.server
          .setRoute('/one-style.css', (req, res) => Completer<void>().future);
      final navigationPromise =
          errorOf(page().frames()[1].goto('${t.server.PREFIX}/one-style.html'));
      await t.server.waitForRequest('/one-style.css');

      await page().evalOnSelector('iframe', '(frame) => frame.remove()');
      final error = '${await navigationPromise}';
      if (t.isChromium) {
        expect(
            error.contains('net::ERR_ABORTED') ||
                error.toLowerCase().contains('frame was detached'),
            true,
            reason: error);
      } else {
        expect(error.toLowerCase(), contains('frame was detached'));
      }
    });

    test('should continue after client redirect', () async {
      t.server.setRoute(
          '/frames/script.js', (req, res) => Completer<void>().future);
      final url = '${t.server.PREFIX}/frames/child-redirect.html';
      final error =
          '${await errorOf(page().goto(url, timeout: const Duration(seconds: 5), waitUntil: WaitUntilState.networkidle))}';
      // O porte nao prefixa as mensagens com o nome da API (`page.goto: `).
      expect(error, contains('Timeout 5000ms exceeded.'));
      expect(
          error, contains('navigating to "$url", waiting until "networkidle"'));
    },
        // O upstream: it.fixme(browserName === 'firefox' && !isBidi).
        skip: t.isFirefox
            ? 'fixme no upstream: script.js e pedido antes de '
                'navigationCommitted chegar'
            : null);

    test('should return matching responses', () async {
      await page().goto(t.server.EMPTY_PAGE);
      // Attach three frames.
      final frames = [
        await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE),
        await attachFrame(page(), 'frame2', t.server.EMPTY_PAGE),
        await attachFrame(page(), 'frame3', t.server.EMPTY_PAGE),
      ];
      final serverResponses = <int, HttpResponse>{};
      final done = <int, Completer<void>>{};
      for (var i = 0; i < 3; ++i) {
        final index = i;
        t.server.setRoute('/$index.html', (req, res) {
          serverResponses[index] = res;
          return (done[index] = Completer<void>()).future;
        });
      }
      final navigations = <Future<Response?>>[];
      for (var i = 0; i < 3; ++i) {
        final requested = t.server.waitForRequest('/$i.html');
        navigations.add(frames[i].goto('${t.server.PREFIX}/$i.html'));
        await requested;
      }
      // Respond from server out-of-order.
      const serverResponseTexts = ['AAA', 'BBB', 'CCC'];
      for (final i in [1, 2, 0]) {
        // O handler da rota roda depois do `waitForRequest`; espera ele
        // guardar a resposta.
        await expectPoll(() async => serverResponses[i] != null, true);
        final res = serverResponses[i]!;
        res.headers.set('content-type', 'text/html');
        res.write(serverResponseTexts[i]);
        await res.close();
        done[i]!.complete();
        final response = (await navigations[i])!;
        expect(response.frame(), frames[i]);
        expect(await response.text(), serverResponseTexts[i]);
      }
    });
  });
}
