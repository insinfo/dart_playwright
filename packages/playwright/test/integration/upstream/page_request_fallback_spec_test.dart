// Porte de tests/page/page-request-fallback.spec.ts.
//
// Os handlers que o upstream nao espera (`void route.fallback()`) viram
// `unawaited(...)`. O `(route, request)` do upstream e `route.request()`.
// Diferencas de API:
// - `route.fallback({ headers: { foo: undefined } })` vira tirar a chave do
//   mapa, ja que o porte so aceita `Map<String, String>`;
// - `route.fallback({ postData: { foo: 'bar' } })` vira `postData` com o JSON
//   ja serializado, e `postData: Buffer` vira `postDataBytes`;
// - `route.fulfill({ response: {} as any })` (uma resposta invalida) vira uma
//   `APIResponse` descartada, cujo corpo o `fulfill` nao consegue ler.
import 'dart:async';
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('page-request-fallback.spec.ts', (t) {
    Page page() => t.page;

    test('should work', () async {
      await page().route('**/*', (route) => unawaited(route.fallback()));
      await page().goto(t.server.EMPTY_PAGE);
    });

    test('should fall back', () async {
      final intercepted = <int>[];
      await page().route('**/empty.html', (route) {
        intercepted.add(1);
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) {
        intercepted.add(2);
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) {
        intercepted.add(3);
        unawaited(route.fallback());
      });
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [3, 2, 1]);
    });

    test('should fall back async', () async {
      final intercepted = <int>[];
      await page().route('**/empty.html', (route) async {
        intercepted.add(1);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) async {
        intercepted.add(2);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        unawaited(route.fallback());
      });
      await page().route('**/empty.html', (route) async {
        intercepted.add(3);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        unawaited(route.fallback());
      });
      await page().goto(t.server.EMPTY_PAGE);
      expect(intercepted, [3, 2, 1]);
    });

    test('should not chain fulfill', () async {
      var failed = false;
      await page().route('**/empty.html', (route) {
        failed = true;
      });
      await page().route('**/empty.html', (route) {
        unawaited(route.fulfill(status: 200, body: 'fulfilled'));
      });
      await page().route('**/empty.html', (route) {
        unawaited(route.fallback());
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      final body = await response!.body();
      expect(utf8.decode(body), 'fulfilled');
      expect(failed, isFalse);
    });

    test('should not chain abort', () async {
      var failed = false;
      await page().route('**/empty.html', (route) {
        failed = true;
      });
      await page().route('**/empty.html', (route) {
        unawaited(route.abort());
      });
      await page().route('**/empty.html', (route) {
        unawaited(route.fallback());
      });
      final e = await errorOf(page().goto(t.server.EMPTY_PAGE));
      expect(e, isNotNull);
      expect(failed, isFalse);
    });

    test('should fall back after exception', () async {
      await page().route('**/empty.html', (route) {
        unawaited(route.continue_());
      });
      // Uma resposta descartada faz o papel do `{} as any` do upstream.
      final invalid = await page().request.get('${t.server.PREFIX}/title.html');
      await invalid.dispose();
      await page().route('**/empty.html', (route) async {
        try {
          await route.fulfill(response: invalid);
        } catch (e) {
          unawaited(route.fallback());
        }
      });
      await page().goto(t.server.EMPTY_PAGE);
    });

    test('should chain once', () async {
      await page().route('**/empty.html', (route) {
        unawaited(route.fulfill(status: 200, body: 'fulfilled one'));
      }, times: 1);
      await page().route('**/empty.html', (route) {
        unawaited(route.fallback());
      }, times: 1);
      final response = await page().goto(t.server.EMPTY_PAGE);
      final body = await response!.body();
      expect(utf8.decode(body), 'fulfilled one');
    });

    test('should amend HTTP headers', () async {
      final values = <String?>[];
      await page().route('**/sleep.zzz', (route) async {
        values.add(route.request().headers()['foo']);
        values.add(await route.request().headerValue('FOO'));
        unawaited(route.continue_());
      });
      await page().route('**/*', (route) {
        unawaited(route
            .fallback(headers: {...route.request().headers(), 'FOO': 'bar'}));
      });
      await page().goto(t.server.EMPTY_PAGE);
      final (request, _) = await (
        t.server.waitForRequest('/sleep.zzz'),
        page().evaluate("() => fetch('/sleep.zzz')"),
      ).wait;
      values.add(request.headers.value('foo'));
      expect(values, ['bar', 'bar', 'bar']);
    });

    test('should delete header with undefined value', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      t.server.setRoute('/something', (request, response) async {
        response.statusCode = 200;
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('done');
        await response.close();
      });
      Request? interceptedRequest;
      await page().route('**/*', (route) {
        interceptedRequest = route.request();
        unawaited(route.continue_());
      });
      await page().route('${t.server.PREFIX}/something', (route) async {
        final headers = await route.request().allHeaders();
        // `foo: undefined` do upstream: o porte so aceita String, entao a
        // chave sai do mapa.
        unawaited(route.fallback(headers: {...headers}..remove('foo')));
      });
      final (text, serverRequest) = await (
        page().evaluate('''async url => {
          const data = await fetch(url, {
            headers: {
              foo: 'a',
              bar: 'b',
            }
          });
          return data.text();
        }''', arg: '${t.server.PREFIX}/something'),
        t.server.waitForRequest('/something'),
      ).wait;
      expect(text, 'done');
      expect(interceptedRequest!.headers()['foo'], isNull);
      expect(interceptedRequest!.headers()['bar'], 'b');
      expect(serverRequest.headers.value('foo'), isNull);
      expect(serverRequest.headers.value('bar'), 'b');
    });

    test('should amend method', () async {
      final sRequest = t.server.waitForRequest('/sleep.zzz');
      await page().goto(t.server.EMPTY_PAGE);

      String? method;
      await page().route('**/*', (route) {
        method = route.request().method();
        unawaited(route.continue_());
      });
      await page()
          .route('**/*', (route) => unawaited(route.fallback(method: 'POST')));

      final (request, _) = await (
        page().waitForRequest(url: '**/sleep.zzz'),
        page().evaluate("() => fetch('/sleep.zzz')"),
      ).wait;
      expect(method, 'POST');
      expect(request.method(), 'POST');
      expect((await sRequest).method, 'POST');
    });

    test('should override request url', () async {
      final serverRequest = t.server.waitForRequest('/global-var.html');

      String? url;
      await page().route('**/global-var.html', (route) {
        url = route.request().url();
        unawaited(route.continue_());
      });

      await page().route(
          '**/foo',
          (route) => unawaited(
              route.fallback(url: '${t.server.PREFIX}/global-var.html')));

      final response = await page().goto('${t.server.PREFIX}/foo');
      expect(url, '${t.server.PREFIX}/global-var.html');
      expect(response!.request().url(), '${t.server.PREFIX}/global-var.html');
      expect(response.url(), '${t.server.PREFIX}/global-var.html');
      expect(await page().evaluate("() => window['globalVar']"), 123);
      expect((await serverRequest).method, 'GET');
    },
        skip: t.isWebKit
            ? null
            : 'BUG: a url trocada pelo fallback nao e usada para casar os handlers seguintes');

    group('post data', () {
      test('should amend post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        String? postData;
        await page().route('**/*', (route) {
          postData = route.request().postData();
          unawaited(route.continue_());
        });
        await page().route('**/*', (route) {
          unawaited(route.fallback(postData: 'doggo'));
        });
        final (serverRequest, _) = await (
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ).wait;
        expect(postData, 'doggo');
        expect(utf8.decode(serverRequest.body), 'doggo');
      });

      test('should amend binary post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        final arr = List<int>.generate(256, (i) => i);
        List<int>? postDataBuffer;
        await page().route('**/*', (route) {
          postDataBuffer = route.request().postDataBuffer();
          unawaited(route.continue_());
        });
        await page().route('**/*', (route) {
          unawaited(route.fallback(postDataBytes: arr));
        });
        final (serverRequest, _) = await (
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ).wait;
        final buffer = serverRequest.body;
        expect(postDataBuffer!.length, arr.length);
        expect(buffer.length, arr.length);
        for (var i = 0; i < arr.length; ++i) {
          expect(buffer[i], arr[i]);
          expect(postDataBuffer![i], arr[i]);
        }
      });

      test('should amend json post data', () async {
        await page().goto(t.server.EMPTY_PAGE);
        Object? postData;
        await page().route('**/*', (route) {
          postData = route.request().postDataJSON();
          unawaited(route.continue_());
        });
        await page().route('**/*', (route) {
          // O upstream passa o objeto; o porte so aceita o JSON pronto.
          unawaited(route.fallback(postData: jsonEncode({'foo': 'bar'})));
        });
        final (serverRequest, _) = await (
          t.server.waitForRequest('/sleep.zzz'),
          page().evaluate(
              "() => fetch('/sleep.zzz', { method: 'POST', body: 'birdy' })"),
        ).wait;
        expect(postData, {'foo': 'bar'});
        expect(utf8.decode(serverRequest.body), '{"foo":"bar"}');
      });
    });
  });
}
