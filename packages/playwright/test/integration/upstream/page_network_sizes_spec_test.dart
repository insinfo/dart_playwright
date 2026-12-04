// Porte de tests/page/page-network-sizes.spec.ts.
//
// O asset simplezip.json do upstream (a linha `{"foo": "bar"}` repetida 340
// vezes, 5100 bytes) nao existe em test/assets; este arquivo o serve com
// `setRoute`. O `server.enableGzip` vira uma rota que manda o mesmo arquivo
// comprimido com `Content-Encoding: gzip`, e o tamanho esperado e o do gzip
// enviado. O `page.waitForEvent('request' | 'response' | 'requestfailed')`
// vira o primeiro item de `onRequest`/`onResponse`/`onRequestFailed`.
//
// O HttpServer do Dart manda `content-type: text/plain` e `nosniff` por
// padrao; as rotas em que o upstream nao manda content-type os removem, para
// o navegador farejar o HTML como no servidor Node. As rotas que no upstream
// terminam com `res.end(body)` mandam `Content-Length`, como o Node, em vez
// do chunked que o Dart usaria.
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `res.end(body)` do Node: o corpo inteiro com `Content-Length`. O
/// HttpServer do Dart manda `Transfer-Encoding: chunked` quando o tamanho nao
/// e dado, e os bytes do chunked entram no responseBodySize.
void _end(HttpResponse res, String body) {
  final bytes = utf8.encode(body);
  res.contentLength = bytes.length;
  res.add(bytes);
}

/// Uma resposta sem content-type, como a do Node quando o upstream nao o
/// define. O HttpServer do Dart manda `text/plain` e
/// `X-Content-Type-Options: nosniff` por padrao; com o nosniff o Firefox nao
/// fareja o HTML e mostra a pagina como texto.
void _noContentType(HttpResponse res) {
  res.headers.removeAll(HttpHeaders.contentTypeHeader);
  res.headers.removeAll('x-content-type-options');
}

const _bugRequestHeadersSize =
    'BUG: sizes().requestHeadersSize vem -1 (nenhum motor o preenche)';
const _bugChromiumBodySize = 'BUG: no Chromium responseBodySize e o '
    'encodedDataLength, que inclui os cabecalhos da resposta';
const _bugFirefoxHeadersSize =
    'BUG: no Firefox sizes().responseHeadersSize vem -1';
const _bugRedirectBodySize = 'BUG: o pedido que redirecionou fica com '
    'requestBodySize 0 (o tamanho so e preenchido no loadingFinished)';

/// O conteudo de tests/assets/simplezip.json.
final List<int> _simplezip = utf8.encode('{"foo": "bar"}\n' * 340);

void main() {
  pageSpecs('page-network-sizes.spec.ts', (t) {
    Page page() => t.page;

    void serveSimplezip({bool gzipped = false}) {
      t.server.setRoute('/simplezip.json', (req, res) async {
        res.headers.set('content-type', 'application/json; charset=utf-8');
        res.headers.set('cache-control', 'no-cache, no-store');
        if (gzipped) {
          res.headers.set('content-encoding', 'gzip');
          final compressed = gzip.encode(_simplezip);
          res.contentLength = compressed.length;
          res.add(compressed);
        } else {
          res.contentLength = _simplezip.length;
          res.add(_simplezip);
        }
        await res.close();
      });
    }

    test('should set bodySize and headersSize', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onRequest.first,
        page().evaluate(
            "() => fetch('./get', { method: 'POST', body: '12345' }).then(r => r.text())"),
      ]);
      final request = results[0] as Request;
      final sizes = await request.sizes();
      expect(sizes.requestBodySize, 5);
      expect(sizes.requestHeadersSize, greaterThanOrEqualTo(250));
    }, skip: _bugRequestHeadersSize);

    test('should set bodySize to 0 if there was no body', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onRequest.first,
        page().evaluate("() => fetch('./get').then(r => r.text())"),
      ]);
      final request = results[0] as Request;
      final sizes = await request.sizes();
      expect(sizes.requestBodySize, 0);
      expect(sizes.requestHeadersSize, greaterThanOrEqualTo(190));
    }, skip: _bugRequestHeadersSize);

    test('should set bodySize, headersSize, and transferSize', () async {
      t.server.setRoute('/get', (req, res) async {
        // In Firefox, |fetch| will be hanging until it receives |Content-Type| header
        // from server.
        res.headers.set('Content-Type', 'text/plain; charset=utf-8');
        _end(res, 'abc134');
        await res.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onResponse.first,
        page().evaluate("async () => fetch('./get').then(r => r.text())"),
        t.server.waitForRequest('/get'),
      ]);
      final response = results[0] as Response;
      final sizes = await response.request().sizes();
      expect(sizes.responseBodySize, 6);
      expect(sizes.responseHeadersSize, greaterThanOrEqualTo(100));
    },
        skip: t.isChromium
            ? _bugChromiumBodySize
            : t.isFirefox
                ? _bugFirefoxHeadersSize
                : false);

    test('should set bodySize to 0 when there was no response body', () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      final sizes = await response!.request().sizes();
      expect(sizes.responseBodySize, 0);
      expect(sizes.responseHeadersSize, greaterThanOrEqualTo(150));
    },
        skip: t.isChromium
            ? _bugChromiumBodySize
            : t.isFirefox
                ? _bugFirefoxHeadersSize
                : false);

    test('should have the correct responseBodySize', () async {
      serveSimplezip();
      final response = await page().goto('${t.server.PREFIX}/simplezip.json');
      final sizes = await response!.request().sizes();
      expect(sizes.responseBodySize, _simplezip.length);
    }, skip: t.isChromium ? _bugChromiumBodySize : false);

    test('should have the correct responseBodySize for chunked request',
        () async {
      final content = _simplezip;
      const amountOfChunks = 10;
      final chunkSize = (content.length / amountOfChunks).ceil();
      t.server.setRoute('/chunked-simplezip.json', (req, resp) async {
        resp.statusCode = 200;
        resp.headers.set('Content-Type', 'text/html; charset=utf-8');
        resp.headers.chunkedTransferEncoding = true;
        for (var start = 0; start < content.length; start += chunkSize) {
          final end = start + chunkSize < content.length
              ? start + chunkSize
              : content.length;
          resp.add(content.sublist(start, end));
          await resp.flush();
        }
        await resp.close();
      });
      final response =
          await page().goto('${t.server.PREFIX}/chunked-simplezip.json');
      final sizes = await response!.request().sizes();
      // The actual file size is 5100 bytes. The extra 75 bytes are coming from the chunked encoding headers and end bytes.
      if (t.isWebKit) {
        // WebKit on macOS reports 5173 with the legacy CFNetwork loader (builds <= 2346) and the
        // correct 5175 with NWLoader. TODO: expect 5175 once the NWLoader-based build ships.
        expect([5173, 5175], contains(sizes.responseBodySize));
      } else {
        expect(sizes.responseBodySize, 5175);
      }
    },
        skip: t.isFirefox
            ? 'fixme no upstream (firefox)'
            : t.isWebKit && !t.isMac
                ? 'fixme no upstream (webkit fora do macOS)'
                : t.isChromium
                    ? _bugChromiumBodySize
                    : false);

    test('should have the correct responseBodySize with gzip compression',
        () async {
      serveSimplezip(gzipped: true);
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onResponse.first,
        page().evaluate("() => fetch('./simplezip.json').then(r => r.text())"),
      ]);
      final response = results[0] as Response;
      final sizes = await response.request().sizes();

      expect(sizes.responseBodySize, gzip.encode(_simplezip).length);
    }, skip: t.isChromium ? _bugChromiumBodySize : false);

    test('should handle redirects', () async {
      t.server.setRedirect('/foo', '/bar');
      t.server.setRoute('/bar', (req, resp) async {
        _end(resp, 'bar');
        await resp.close();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onResponse.first,
        page().evaluate('''async () => fetch('/foo', {
      method: 'POST',
      body: '12345',
    }).then(r => r.text())'''),
      ]);
      final response = results[0] as Response;
      expect((await response.request().sizes()).requestBodySize, 5);
      final newRequest = response.request().redirectedTo()!;
      expect((await newRequest.sizes()).responseBodySize, 3);
    }, skip: t.isChromium || t.isWebKit ? _bugRedirectBodySize : false);

    test('should throw for failed requests', () async {
      t.server.setRoute('/one-style.css', (req, res) async {
        res.headers.set('Content-Type', 'text/css');
        final socket = await res.detachSocket(writeHeaders: false);
        socket.destroy();
      });
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().onRequestFailed.first,
        page().goto('${t.server.PREFIX}/one-style.html'),
      ]);
      final request = results[0] as Request;
      final error = await errorOf(request.sizes());
      expect(error.toString(),
          contains('Unable to fetch sizes for failed request'));
    });

    for (final statusCode in [200, 401, 404, 500]) {
      test('should work with $statusCode status code', () async {
        t.server.setRoute('/foo', (req, resp) async {
          resp.statusCode = statusCode;
          resp.headers.set('Content-Type', 'text/plain; charset=utf-8');
          resp.headers.set('Content-Length', '3');
          resp.write('bar');
          await resp.close();
        });
        await page().goto(t.server.EMPTY_PAGE);
        final results = await Future.wait<Object?>([
          page().onResponse.first,
          page().evaluate('''async () => fetch('/foo', {
        method: 'POST',
        body: '12345',
      }).then(r => r.text())'''),
        ]);
        final response = results[0] as Response;
        expect(response.status(), statusCode);
        final sizes = await response.request().sizes();
        expect(sizes.requestBodySize, 5);
        expect(sizes.responseBodySize, 3);
      }, skip: t.isChromium ? _bugChromiumBodySize : false);
    }

    test('should have correct responseBodySize for 404 with content', () async {
      t.server.setRoute('/broken-image.png', (req, resp) async {
        resp.statusCode = 404;
        _noContentType(resp);
        _end(resp, '<p>this should have a non-negative size</p>');
        await resp.close();
      });
      t.server.setRoute('/page-with-404-image.html', (req, resp) async {
        _noContentType(resp);
        _end(resp, '''
    <!DOCTYPE html>
    <html>
      <head><title>Page with Broken Image</title></head>
      <body>
        <img src="/broken-image.png" />
      </body>
    </html>
    ''');
        await resp.close();
      });

      final results = await Future.wait<Object?>([
        page().waitForRequest(url: RegExp(r'broken-image\.png$')),
        page().goto('${t.server.PREFIX}/page-with-404-image.html'),
      ]);
      final req = results[0] as Request;

      final responseBodySize = (await req.sizes()).responseBodySize;
      expect(responseBodySize, greaterThanOrEqualTo(0));
    }, skip: t.isChromium ? 'fixme no upstream (chromium)' : false);

    test('should return sizes without hanging', () async {
      t.server.setRoute('/has-abandoned-fetch', (req, resp) async {
        _noContentType(resp);
        _end(resp, '''
    <!DOCTYPE html>
    <html>
      <head><title>t</title></head>
      <body>
        <script>
          fetch("./404");
        </script>
      </body>
    </html>
    ''');
        await resp.close();
      });

      final results = await Future.wait<Object?>([
        page().waitForRequest(url: RegExp(r'404$')),
        page().goto('${t.server.PREFIX}/has-abandoned-fetch'),
      ]);
      final req = results[0] as Request;

      await req.sizes();
    }, skip: t.isChromium ? 'fixme no upstream (chromium)' : false);
  });
}
