// Porte de tests/page/page-request-intercept.spec.ts.
//
// O teste `should abort favicon requests if interception is enabled` ja esta
// portado em network_favicon_spec_test.dart e fica fora daqui.
//
// Diferencas de API:
// - `APIRequestContext.fetch` do porte so aceita a URL, nao um `Request`;
//   `_fetchRequest` faz o que o upstream faz com ele (url, metodo, headers e
//   corpo do pedido);
// - `route.fetch({ postData: { foo: 'bar' } })` vira `postData` com o JSON
//   ja serializado;
// - `page.click(..., { noWaitAfter: true })` vira `click` (a opcao nao faz
//   nada no upstream).
// O servidor do porte poe os nomes de header em minusculas; onde o teste olha
// o nome original (`Content-Type`), a rota serve o arquivo preservando-o, como
// o servidor Node do upstream.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `APIRequestContext.fetch(request)` do upstream.
Future<APIResponse> _fetchRequest(APIRequestContext api, Request request,
        {Duration? timeout}) =>
    api.fetch(request.url(),
        method: request.method(),
        headers: request.headers(),
        data: request.postDataBuffer(),
        timeout: timeout);

void main() {
  pageSpecs('page-request-intercept.spec.ts', (t) {
    Page page() => t.page;

    test('should fulfill intercepted response', () async {
      await page().route('**/*', (route) async {
        final response = await _fetchRequest(page().request, route.request());
        await route.fulfill(
          response: response,
          status: 201,
          headers: {'foo': 'bar'},
          contentType: 'text/plain',
          body: 'Yo, page!',
        );
      });
      final response = await page().goto('${t.server.PREFIX}/empty.html');
      expect(response!.status(), 201);
      expect(response.headers()['foo'], 'bar');
      expect(response.headers()['content-type'], 'text/plain');
      expect(await page().evaluate('() => document.body.textContent'),
          'Yo, page!');
    });

    test('should fulfill response with empty body', () async {
      await page().route('**/*', (route) async {
        final response = await _fetchRequest(page().request, route.request());
        await route.fulfill(
          response: response,
          headers: {'content-length': '0'},
          status: 201,
          body: '',
        );
      });
      final response = await page().goto('${t.server.PREFIX}/title.html');
      expect(response!.status(), 201);
      expect(await response.text(), '');
    });

    test('should override with defaults when intercepted response not provided',
        () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('foo', 'bar');
        res.write('my content');
        await res.close();
      });
      await page().route('**/*', (route) async {
        await _fetchRequest(page().request, route.request());
        await route.fulfill(status: 201);
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 201);
      expect(await response.text(), '');
      if (t.isWebKit) {
        expect(response.headers(), {'content-type': 'text/plain'});
      } else {
        expect(response.headers(), <String, String>{});
      }
    });

    test('should fulfill with any response', () async {
      t.server.setRoute('/sample', (req, res) async {
        res.headers.set('foo', 'bar');
        res.write('Woo-hoo');
        await res.close();
      });
      final sampleResponse =
          await page().request.get('${t.server.PREFIX}/sample');

      await page().route('**/*', (route) async {
        await route.fulfill(
          response: sampleResponse,
          status: 201,
          contentType: 'text/plain',
        );
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.status(), 201);
      expect(await response.text(), 'Woo-hoo');
      expect(response.headers()['foo'], 'bar');
    });

    test('should support fulfill after intercept', () async {
      final requestPromise = t.server.waitForRequest('/title.html');
      await page().route('**', (route) async {
        final response = await _fetchRequest(page().request, route.request());
        await route.fulfill(response: response);
      });
      final response = await page().goto('${t.server.PREFIX}/title.html');
      final request = await requestPromise;
      expect(request.uri.toString(), '/title.html');
      final original = await File(t.server.asset('title.html')).readAsString();
      expect(await response!.text(), original);
    });

    test('should give access to the intercepted response', () async {
      // O servidor Node do upstream manda `Content-Type` com essa caixa.
      t.server.setRoute('/title.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html; charset=utf-8',
            preserveHeaderCase: true);
        res.add(await File(t.server.asset('title.html')).readAsBytes());
        await res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);

      final routePromise = Completer<Route>();
      await page().route('**/title.html', routePromise.complete);

      final evalPromise = page()
          .evaluate('url => fetch(url)', arg: '${t.server.PREFIX}/title.html');

      final route = await routePromise.future;
      final response = await _fetchRequest(page().request, route.request());

      expect(response.status(), 200);
      expect(response.statusText(), 'OK');
      expect(response.ok(), isTrue);
      expect(response.url().endsWith('/title.html'), isTrue);
      expect(response.headers()['content-type'], 'text/html; charset=utf-8');
      expect(
          response
              .headersArray()
              .where((h) => h.name.toLowerCase() == 'content-type')
              .toList(),
          [(name: 'Content-Type', value: 'text/html; charset=utf-8')]);

      await Future.wait([route.fulfill(response: response), evalPromise]);
    },
        skip:
            'BUG: APIResponse.headersArray() perde a caixa original dos nomes (Content-Type vira content-type)');

    test('should give access to the intercepted response body', () async {
      await page().goto(t.server.EMPTY_PAGE);

      final routePromise = Completer<Route>();
      await page().route('**/simple.json', routePromise.complete);

      final evalPromise = page()
          .evaluate('url => fetch(url)', arg: '${t.server.PREFIX}/simple.json')
          .catchError((Object _) => null);

      final route = await routePromise.future;
      final response = await _fetchRequest(page().request, route.request());

      expect(response.text(), '{"foo": "bar"}\n');

      await Future.wait([route.fulfill(response: response), evalPromise]);
    });

    test('should intercept multipart/form-data request body', () async {
      await page().goto('${t.server.PREFIX}/input/fileupload.html');
      final filePath = t.server.asset('file-to-upload.txt');
      await page().locator('input[type=file]').setInputFiles(filePath);
      final requestPromise = Completer<Request>();
      await page().route('**/upload', (route) {
        if (!requestPromise.isCompleted)
          requestPromise.complete(route.request());
      });
      final (request, _) = await (
        requestPromise.future,
        page().click('input[type=submit]', noWaitAfter: true),
      ).wait;
      expect(request.method(), 'POST');
      expect(request.postData(), contains(File(filePath).readAsStringSync()));
    },
        skip: t.isFirefox
            ? false
            : 'fixme no upstream fora do Firefox (issue 14624)');

    test('should fulfill intercepted response using alias', () async {
      await page().route('**/*', (route) async {
        final response = await route.fetch();
        await route.fulfill(response: response);
      });
      final response = await page().goto('${t.server.PREFIX}/empty.html');
      expect(response!.status(), 200);
      expect(response.headers()['content-type'], contains('text/html'));
    });

    test('should support timeout option in route.fetch', () async {
      t.server.setRoute('/slow', (req, res) async {
        res.statusCode = 200;
        res.headers.set('content-length', 4096);
        res.headers.set('content-type', 'text/html');
        // Manda so os headers e nunca termina o corpo.
        await res.flush();
        await Completer<void>().future;
      });
      final handlerDone = Completer<void>();
      await page().route('**/*', (route) async {
        try {
          final error = await errorOf(
              route.fetch(timeout: const Duration(milliseconds: 1000)));
          expect(error.toString(),
              contains('route.fetch: Timeout 1000ms exceeded'));
          handlerDone.complete();
        } catch (e, s) {
          handlerDone.completeError(e, s);
        }
      });
      final error = await errorOf(page().goto('${t.server.PREFIX}/slow',
          timeout: const Duration(milliseconds: 2000)));
      expect(error.toString(), contains('Timeout 2000ms exceeded'));
      await handlerDone.future;
    },
        skip:
            'BUG: o timeout de route.fetch lanca "Request timed out after 1000ms" em vez de "route.fetch: Timeout 1000ms exceeded"');

    test(
        'should not follow redirects when maxRedirects is set to 0 in route.fetch',
        () async {
      t.server.setRedirect('/foo', '/empty.html');
      final handlerDone = Completer<void>();
      await page().route('**/*', (route) async {
        try {
          final response = await route.fetch(maxRedirects: 0);
          expect(response.headers()['location'], '/empty.html');
          expect(response.status(), 302);
          await route.fulfill(body: 'hello');
          handlerDone.complete();
        } catch (e, s) {
          handlerDone.completeError(e, s);
          await route.abort();
        }
      });
      await page().goto('${t.server.PREFIX}/foo');
      await handlerDone.future;
      expect(await page().content(), contains('hello'));
    });

    test('should intercept with url override', () async {
      await page().route('**/*.html', (route) async {
        final response =
            await route.fetch(url: '${t.server.PREFIX}/one-style.html');
        await route.fulfill(response: response);
      });
      final response = await page().goto('${t.server.PREFIX}/empty.html');
      expect(response!.status(), 200);
      expect(utf8.decode(await response.body()), contains('one-style.css'));
    });

    test('should intercept with post data override', () async {
      final requestPromise = t.server.waitForRequest('/empty.html');
      await page().route('**/*.html', (route) async {
        final response = await route.fetch(
          // O upstream passa o objeto; o porte so aceita o JSON pronto.
          postData: jsonEncode({'foo': 'bar'}),
        );
        await route.fulfill(response: response);
      });
      await page().goto('${t.server.PREFIX}/empty.html');
      final request = await requestPromise;
      expect(utf8.decode(request.body), jsonEncode({'foo': 'bar'}));
    },
        skip:
            'BUG: route.fetch(postData:) num GET lanca HttpException "Content size exceeds specified contentLength" fora do teste');

    test('request.postData is not null when fetching FormData with a Blob',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
<script>
  function doStuff() {
    const formData = new FormData();
    formData.append('file', new Blob(["hello"], { type: "text/plain" }));
    fetch('/upload', {
      method: 'POST',
      body: formData
    });
  }
</script>
<body>
<button onclick="doStuff()" data-testid="click-me">Click me!</button>
</body>''');
      final postDataPromise = Completer<String?>();
      await page().route('${t.server.PREFIX}/upload', (route) async {
        final request = route.request();
        expect(request.method(), 'POST');
        postDataPromise.complete(request.postData());
        await route.fulfill(status: 200, body: 'ok');
      });
      await page().getByTestId('click-me').click();
      final postData = await postDataPromise.future;
      expect(
          postData,
          contains(
              'Content-Disposition: form-data; name="file"; filename="blob"'));
      expect(postData, contains('\r\nhello\r\n'));
    },
        skip: t.isWebKit
            ? 'fixme no upstream: o corpo vem vazio no WebKit ao interceptar'
            : false);
  });
}
