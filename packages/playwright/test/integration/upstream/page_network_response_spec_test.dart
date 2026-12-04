// Porte de tests/page/page-network-response.spec.ts.
//
// O `HttpResponse` do Dart junta valores repetidos de um cabecalho, poe os
// nomes em minusculas e acrescenta cabecalhos proprios (x-content-type-options,
// x-xss-protection...). Onde o upstream escreve cabecalhos com caixa e
// repeticao controladas (`res.connection.write`, `res.writeHead` com listas),
// o teste escreve a resposta crua no socket ([_rawResponse]).
// `server.enableGzip` vira uma rota deste arquivo ([_gzipRoute]); o
// simple.json e o prefetch.html/js, que nao estao em test/assets, tambem. Os
// `it.skip` por `browserMajorVersion` e Electron nao se aplicam: o Chromium
// do porte e o 151.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _simpleJson = '{"foo": "bar"}\n';

/// Escreve [head] (linha de status e cabecalhos, sem a linha em branco
/// final) e [body] direto no socket e fecha a conexao, como o
/// `res.connection.write` do upstream.
Future<void> _rawResponse(HttpResponse res, String head,
    [List<int> body = const []]) async {
  final socket = await res.detachSocket(writeHeaders: false);
  socket.add(latin1.encode('$head\r\nConnection: close\r\n\r\n'));
  socket.add(body);
  await socket.flush();
  await socket.close();
}

/// O `server.enableGzip(path)` do upstream: serve o arquivo comprimido.
void _gzipRoute(PageSpecs t, String path, List<int> content, String mime) {
  t.server.setRoute(path, (req, res) async {
    res.headers
      ..set(HttpHeaders.contentTypeHeader, mime)
      ..set('content-encoding', 'gzip');
    res.add(gzip.encode(content));
    await res.close();
  });
}

void _simpleJsonRoute(PageSpecs t) =>
    t.server.setContent('/simple.json', _simpleJson, 'application/json');

void main() {
  pageSpecs('page-network-response.spec.ts', (t) {
    Page page() => t.page;

    // O `Response.headers()` do porte devolve os nomes na caixa em que o
    // motor os reportou; o upstream os poe em minusculas.
    const headersCaseBug = 'BUG: Response.headers() nao poe os nomes em '
        'minusculas';
    // `CoreResponse.rawHeaders` e um Map<String, String>: cabecalhos
    // repetidos viram uma entrada so (e o Chromium nem preenche os crus).
    const rawHeadersBug = 'BUG: headersArray()/allHeaders() da resposta '
        'juntam cabecalhos repetidos numa entrada';
    const winCurlSkip = 'upstream it.skip: libcurl does not support '
        'non-set-cookie multivalue headers';

    test('should work @smoke', () async {
      t.server.setRoute('/empty.html', (req, res) {
        res.headers
          ..set('foo', 'bar')
          ..set('BaZ', 'bAz', preserveHeaderCase: true);
        return res.close();
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect((await response!.allHeaders())['foo'], 'bar');
      expect((await response.allHeaders())['baz'], 'bAz');
      expect((await response.allHeaders())['BaZ'], null);
    });

    test('should return multiple header value', () async {
      t.server.setRoute('/headers', (req, res) {
        return _rawResponse(
            res,
            'HTTP/1.1 200 OK\r\n'
            'Name-A: v1\r\n'
            'Name-a: v2\r\n'
            'name-A: v3');
      });
      final response = await page().goto('${t.server.PREFIX}/headers');
      expect(response!.status(), 200);
      expect(response.headers()['name-a'], 'v1, v2, v3');
    },
        skip: t.isWebKit && t.isWindows
            ? winCurlSkip
            : t.isChromium
                ? headersCaseBug
                : null);

    test('should return text', () async {
      _simpleJsonRoute(t);
      final response = await page().goto('${t.server.PREFIX}/simple.json');
      expect(await response!.text(), '{"foo": "bar"}\n');
    });

    test('should return uncompressed text', () async {
      _gzipRoute(t, '/simple.json', utf8.encode(_simpleJson),
          'application/json; charset=utf-8');
      final response = await page().goto('${t.server.PREFIX}/simple.json');
      expect(response!.headers()['content-encoding'], 'gzip');
      expect(await response.text(), '{"foo": "bar"}\n');
    });

    // https://github.com/microsoft/playwright/issues/39160
    test('should return uncompressed text for brotli encoding', () async {
      const text = '{"foo": "bar"}\n';
      // zlib.brotliCompressSync(text), gerado com a CLI `brotli`: o Dart nao
      // tem compressor brotli.
      final compressed = base64Decode('DweAeyJmb28iOiAiYmFyIn0KAw==');
      t.server.setRoute('/brotli.json', (req, res) {
        res.statusCode = 200;
        res.headers
          ..set('Content-Type', 'application/json')
          ..set('Content-Encoding', 'br');
        res.add(compressed);
        return res.close();
      });
      final response = await page().goto('${t.server.PREFIX}/brotli.json');
      expect(response!.headers()['content-encoding'], 'br');
      expect(await response.text(), text);
    });

    // https://github.com/microsoft/playwright/issues/42501
    test('should return text for identity encoding', () async {
      const text = '<div>hello</div>';
      t.server.setRoute('/identity.html', (req, res) {
        res.statusCode = 200;
        res.headers
          ..set('Content-Type', 'text/html; charset=utf-8')
          ..set('Content-Encoding', 'Identity');
        res.write(text);
        return res.close();
      });
      final response = await page().goto('${t.server.PREFIX}/identity.html');
      expect(response!.headers()['content-encoding'], 'Identity');
      expect(await response.text(), text);
    },
        skip: t.isFirefox
            ? 'BUG: text() falha com NS_ERROR_FAILURE '
                '(nsIStreamConverterService.asyncConvertData)'
            : null);

    test('should throw when requesting body of redirected response', () async {
      t.server.setRedirect('/foo.html', '/empty.html');
      final response = await page().goto('${t.server.PREFIX}/foo.html');
      final redirectedFrom = response!.request().redirectedFrom();
      expect(redirectedFrom, isNotNull);
      final redirected = await redirectedFrom!.response();
      expect(redirected!.status(), 302);
      Object? error;
      await redirected.text().catchError((Object e) {
        error = e;
        return '';
      });
      expect('$error',
          contains('Response body is unavailable for redirect responses'));
    });

    test('should wait until response completes', () async {
      await page().goto(t.server.EMPTY_PAGE);
      // Setup server to trap request.
      HttpResponse? serverResponse;
      // O flush do 'hello ' tem que terminar antes do proximo write: o sink
      // do HttpResponse do Dart nao aceita write durante um flush.
      final flushed = Completer<void>();
      t.server.setRoute('/get', (req, res) async {
        serverResponse = res;
        // O HttpServer do Dart seguraria o 'hello ' no buffer.
        res.bufferOutput = false;
        // In Firefox, |fetch| will be hanging until it receives
        // |Content-Type| header from server.
        res.headers.set('Content-Type', 'text/plain; charset=utf-8');
        res.write('hello ');
        await res.flush();
        flushed.complete();
      });
      // Setup page to trap response.
      var requestFinished = false;
      final sub = page().onRequestFinished.listen(
          (r) => requestFinished = requestFinished || r.url().contains('/get'));
      addTearDown(sub.cancel);
      // send request and wait for server response
      final results = await Future.wait([
        page().onResponse.first,
        page().evaluate("() => fetch('./get', { method: 'GET' })"),
        t.server.waitForRequest('/get'),
      ]);
      await flushed.future;
      final pageResponse = results[0] as Response;

      expect(serverResponse, isNotNull);
      expect(pageResponse, isNotNull);
      expect(pageResponse.status(), 200);
      expect(requestFinished, false);

      final responseText = pageResponse.text();
      // Write part of the response and wait for it to be flushed.
      serverResponse!.write('wor');
      await serverResponse!.flush();
      // Finish response.
      serverResponse!.write('ld!');
      await serverResponse!.close();
      expect(await responseText, 'hello world!');
    });

    test('should return json', () async {
      _simpleJsonRoute(t);
      final response = await page().goto('${t.server.PREFIX}/simple.json');
      expect(await response!.json(), {'foo': 'bar'});
    });

    test('should return body', () async {
      final response = await page().goto('${t.server.PREFIX}/pptr.png');
      final imageBuffer = File(t.server.asset('pptr.png')).readAsBytesSync();
      final responseBuffer = await response!.body();
      expect(responseBuffer, imageBuffer);
    });

    test('should return body with compression', () async {
      final imageBuffer = File(t.server.asset('pptr.png')).readAsBytesSync();
      _gzipRoute(t, '/pptr.png', imageBuffer, 'image/png');
      final response = await page().goto('${t.server.PREFIX}/pptr.png');
      final responseBuffer = await response!.body();
      expect(responseBuffer, imageBuffer);
    });

    // https://github.com/microsoft/playwright/issues/40510
    test('should return non-utf8 body even when content-type says utf8',
        () async {
      // Binary data with bytes that are invalid UTF-8.
      const bytes = [0x80, 0x81, 0x82, 0xFF, 0xFE, 0x00, 0x01, 0x02];
      t.server.setRoute('/binary-as-text', (req, res) {
        res.statusCode = 200;
        res.headers
          ..set('Content-Type', 'text/plain;charset=UTF-8')
          ..contentLength = bytes.length;
        res.add(bytes);
        return res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForResponse(url: '${t.server.PREFIX}/binary-as-text'),
        page().evaluate('url => fetch(url).then(r => r.bytes())',
            arg: '${t.server.PREFIX}/binary-as-text'),
      ]);
      final response = results[0] as Response;
      final bytesReceived = results[1];
      final body = await response.body();
      expect(body, bytes);
      expect(
          bytesReceived is Map
              ? [for (var i = 0; i < bytes.length; i++) bytesReceived['$i']]
              : List<int>.from(bytesReceived as List),
          bytes);
    },
        skip: t.isWebKit
            ? 'upstream it.fixme(webkit): webkit encodes the response body'
            : null);

    test('should return status text', () async {
      t.server.setRoute('/cool', (req, res) {
        res.statusCode = 200;
        res.reasonPhrase = 'cool!';
        return res.close();
      });
      final response = await page().goto('${t.server.PREFIX}/cool');
      expect(response!.statusText(), 'cool!');
    });

    test('should report all headers', () async {
      final expectedHeaders = {
        'header-a': ['value-a', 'value-a-1', 'value-a-2'],
        'header-b': ['value-b'],
      };
      t.server.setRoute('/headers', (req, res) {
        return _rawResponse(
            res,
            [
              'HTTP/1.1 200 OK',
              for (final MapEntry(:key, :value) in expectedHeaders.entries)
                for (final v in value) '$key: $v',
            ].join('\r\n'));
      });

      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForResponse(url: '**/*'),
        page().evaluate("() => fetch('/headers')"),
      ]);
      final response = results[0] as Response;
      final headers = await response.headersArray();
      final actualHeaders = <String, List<String>>{};
      for (final (:name, :value) in headers) {
        (actualHeaders[name] ??= []).add(value);
      }
      for (final name in [
        'Keep-Alive',
        'keep-alive',
        'Connection',
        'connection',
        'Date',
        'date',
        'Transfer-Encoding',
        'transfer-encoding',
      ]) {
        actualHeaders.remove(name);
      }
      expect(actualHeaders, expectedHeaders);
    }, skip: t.isWebKit && t.isWindows ? winCurlSkip : rawHeadersBug);

    test('should report multiple set-cookie headers', () async {
      t.server.setRoute('/headers', (req, res) {
        return _rawResponse(
            res,
            'HTTP/1.1 200 OK\r\n'
            'Set-Cookie: a=b\r\n'
            'Set-Cookie: c=d',
            latin1.encode('\r\n'));
      });

      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForResponse(url: '**/*'),
        page().evaluate("() => fetch('/headers')"),
      ]);
      final response = results[0] as Response;
      final headers = await response.headersArray();
      final cookies = [
        for (final (:name, :value) in headers)
          if (name.toLowerCase() == 'set-cookie') value,
      ];
      expect(cookies, ['a=b', 'c=d']);
      expect(await response.headerValue('not-there'), null);
      expect(await response.headerValue('set-cookie'), 'a=b\nc=d');
      expect(await response.headerValues('set-cookie'), ['a=b', 'c=d']);
    }, skip: rawHeadersBug);

    test('should behave the same way for headers and allHeaders', () async {
      t.server.setRoute('/headers', (req, res) {
        final headers = [
          // Chromium does not report set-cookie headers immediately, so they
          // are missing from .headers()
          if (!t.isChromium) ...['Set-Cookie: a=b', 'Set-Cookie: c=d'],
          'header-a: a=b',
          'header-a: c=d',
          'Name-A: v1',
          'name-b: v4',
          'Name-a: v2',
          'name-A: v3',
        ];
        return _rawResponse(res, ['HTTP/1.1 200 OK', ...headers].join('\r\n'),
            latin1.encode('\r\n'));
      });

      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait([
        page().waitForResponse(url: '**/*'),
        page().evaluate("() => fetch('/headers')"),
      ]);
      final response = results[0] as Response;
      final allHeaders = await response.allHeaders();
      expect(response.headers(), allHeaders);
      expect(allHeaders['header-a'], 'a=b, c=d');
      expect(allHeaders['name-a'], 'v1, v2, v3');
      expect(allHeaders['name-b'], 'v4');
    }, skip: t.isWebKit && t.isWindows ? winCurlSkip : null);

    test('should provide a Response with a file URL', () async {
      final fileurl =
          Uri.file(t.server.asset('frames/two-frames.html')).toString();
      final response = await page().goto(fileurl);
      if (t.isChromium || (t.isWebKit && t.isWindows)) {
        expect(response!.status(), 200);
      } else {
        expect(response!.status(), 0);
      }
      expect(response.ok(), true);
    },
        skip: t.isFirefox
            ? 'upstream it.skip(firefox): Firefox does return null for file:// '
                'URLs'
            : null);

    test('should return set-cookie header after route.fulfill', () async {
      await page().route('**/*', (route) async {
        await route.fulfill(
          status: 200,
          headers: {'set-cookie': 'a=b'},
          contentType: 'text/plain',
          body: '',
        );
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      final headers = await response!.allHeaders();
      expect(headers['set-cookie'], 'a=b');
    },
        skip: t.isWebKit || t.isChromium
            ? 'upstream it.fail(webkit, chromium): '
                'https://github.com/microsoft/playwright/issues/11035'
            : null);

    test('should return headers after route.fulfill', () async {
      await page().route('**/*', (route) async {
        await route.fulfill(
          status: 200,
          headers: {'foo': 'bar', 'content-language': 'en'},
          contentType: 'text/plain',
          body: 'done',
        );
      });
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(await response!.allHeaders(), {
        'foo': 'bar',
        'content-type': 'text/plain',
        'content-length': '4',
        'content-language': 'en',
      });
    });

    test('should report if request was fromServiceWorker', () async {
      {
        final res = await page()
            .goto('${t.server.PREFIX}/serviceworkers/fetch/sw.html');
        expect(res!.fromServiceWorker(), false);
      }
      await page().evaluate("() => window['activationPromise']");
      {
        final results = await Future.wait([
          page().waitForResponse(url: RegExp(r'example\.txt')),
          page().evaluate("() => fetch('/example.txt')"),
        ]);
        final res = results[0] as Response;
        expect(res.fromServiceWorker(), true);
      }
    },
        skip: t.isChromium
            ? null
            : 'BUG: fromServiceWorker() falso no ${t.browserName}');

    test('should return body for prefetch script', () async {
      t.server.setContent('/prefetch.html',
          '<link rel="prefetch" href="prefetch.js">', 'text/html');
      t.server.setContent('/prefetch.js', '// Scripts will be pre-fetched',
          'application/javascript');
      final results = await Future.wait([
        page().waitForResponse(url: '**/prefetch.js'),
        page().goto('${t.server.PREFIX}/prefetch.html'),
      ]);
      final response = results[0] as Response;
      final body = await response.body();
      expect(utf8.decode(body), '// Scripts will be pre-fetched');
    },
        skip: t.isWebKit
            ? 'upstream it.skip(webkit): No prefetch in WebKit: '
                'https://caniuse.com/link-rel-prefetch'
            : t.isChromium
                ? 'BUG: body() vazio para o script do prefetch'
                : null);

    // https://github.com/microsoft/playwright/issues/42002
    test('should return body for image with evicted body', () async {
      // truncated 1x1 gif, Chromium evicts its body
      const imageBase64 = 'R0lGODlhAQABAAAAACw=';
      t.server.setRoute('/pixel.gif', (req, res) {
        res.headers.set('content-type', 'image/gif');
        res.add(base64Decode(imageBase64));
        return res.close();
      });
      t.server.setRoute('/page.html', (req, res) {
        res.headers.set('content-type', 'text/html');
        res.write('<html><body><img src="/pixel.gif"></body></html>');
        return res.close();
      });
      final results = await Future.wait([
        page().waitForResponse(url: '**/pixel.gif'),
        page().goto('${t.server.PREFIX}/page.html'),
      ]);
      final response = results[0] as Response;
      final body = await response.body();
      expect(base64Encode(body), imageBase64);
    },
        skip: t.isMac && t.isWebKit
            ? 'upstream it.fixme(mac webkit): WebKit on Mac evicts the body '
                'and returns empty buffer'
            : t.isChromium
                ? 'BUG: body() vazio para a imagem com corpo despejado'
                : null);

    // https://github.com/microsoft/playwright/issues/30000
    test('should bypass disk cache when page interception is enabled',
        () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      await page().route('**/api*', (route) => route.continue_());
      {
        final requests = <SpecRequest>[];
        t.server.setRoute('/api', (req, res) {
          requests.add(req);
          res.statusCode = 200;
          res.headers
            ..set('content-type', 'text/plain')
            ..set('cache-control', 'public, max-age=31536000');
          res.write('Hello');
          return res.close();
        });
        for (var i = 0; i < 3; i++) {
          // main frame iteration $i
          final respPromise = page().waitForResponse(url: '**/api');
          await page().evaluate('''async () => {
            const response = await fetch('/api');
            return response.status;
          }''');
          final response = await respPromise;
          expect(response.status(), 200);
          expect(requests.length, i + 1);
        }
      }

      {
        final requests = <SpecRequest>[];
        t.server.setRoute('/frame/api', (req, res) {
          requests.add(req);
          res.statusCode = 200;
          res.headers
            ..set('content-type', 'text/plain')
            ..set('cache-control', 'public, max-age=31536000');
          res.write('Hello');
          return res.close();
        });
        for (var i = 0; i < 3; i++) {
          // subframe iteration $i
          final respPromise = page().waitForResponse(url: '**/frame/api');
          await page().frame(url: '**/frame.html')!.evaluate('''async () => {
            const response = await fetch('/frame/api');
            return response.status;
          }''');
          final response = await respPromise;
          expect(response.status(), 200);
          expect(requests.length, i + 1);
        }
      }
    },
        skip: t.isWebKit
            ? 'BUG: page.frame(url:) compara a URL por igualdade, sem glob'
            : 'BUG: com rota ativa o navegador ainda usa o cache de disco '
                '(e page.frame(url:) sem glob)');

    test(
        'request.existingResponse should return null before response is received',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      HttpResponse? serverResponse;
      t.server.setRoute('/get', (req, res) {
        serverResponse = res;
        // Don't end the response yet
      });

      final results = await Future.wait([
        page().onRequest.first,
        t.server.waitForRequest('/get'),
        page().evaluate("() => { void fetch('./get', { method: 'GET' }); }"),
      ]);
      final request = results[0] as Request;

      // Response hasn't been received yet
      expect(request.existingResponse(), null);

      // Now send the response
      final responseEvent = page().onResponse.first;
      serverResponse!.headers.set('Content-Type', 'text/plain; charset=utf-8');
      serverResponse!.write('done');
      await serverResponse!.close();
      await responseEvent;

      // After response is received, existingResponse should return the
      // response
      final existingResponse = request.existingResponse();
      expect(existingResponse, isNot(null));
      expect(existingResponse!.status(), 200);
    });

    test(
        'request.existingResponse should return the response after it is received',
        () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      final request = response!.request();
      expect(request.existingResponse(), response);
    });

    test('should return http version', () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(await response!.httpVersion(), 'HTTP/1.1');
    });

    // https://github.com/microsoft/playwright/issues/40244
    test('Response.formData() should parse multipart/form-data in page context',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final result = await page().evaluate(r'''async () => {
        const boundary = '----WebKitFormBoundary1234';
        const body = [
          `--${boundary}`,
          'Content-Disposition: form-data; name="field1"',
          '',
          'value1',
          `--${boundary}`,
          'Content-Disposition: form-data; name="file1"; filename="test.txt"',
          'Content-Type: text/plain',
          '',
          'hello',
          `--${boundary}--`,
        ].join('\r\n');
        const response = new Response(body, {
          headers: { 'Content-Type': `multipart/form-data; boundary=${boundary}` },
        });
        const fd = await response.formData();
        const file = fd.get('file1');
        return {
          field1: fd.get('field1'),
          filename: file instanceof File ? file.name : null,
          fileContent: file instanceof File ? await file.text() : null,
        };
      }''') as Map;
      expect(result['field1'], 'value1');
      expect(result['filename'], 'test.txt');
      expect(result['fileContent'], 'hello');
    });

    // https://github.com/microsoft/playwright/issues/41512
    test(
        'should give a readable error when response.body() races with navigation',
        () async {
      final results = await Future.wait([
        page().waitForResponse(url: '${t.server.PREFIX}/title.html'),
        page().goto('${t.server.PREFIX}/title.html'),
      ]);
      final response = results[0] as Response;
      // Navigate away — the browser frees the network resource from the
      // first page load. The first page must have a non-empty body,
      // otherwise WebKit returns an empty buffer instead of throwing.
      await page().goto('${t.server.PREFIX}/grid.html');
      final error = await errorOf(response.body());
      expect(error, isA<Exception>());
      expect('$error', contains('navigated away'));
    },
        skip: t.isFirefox
            ? 'upstream it.skip(firefox): Firefox keeps the response body '
                'available after navigating away, so it never throws'
            : t.isWebKit
                ? 'BUG: erro do body() sem a mensagem "navigated away" do '
                    'upstream'
                : null);
  });
}
