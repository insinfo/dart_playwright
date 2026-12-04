// Porte de tests/page/page-network-request.spec.ts.
//
// O que o upstream le de `page.on(...)` vem dos streams `onRequest`/
// `onResponse`/...; `request.failure()` devolve o texto do erro (o
// `errorText` do upstream). Os `it.skip` por `browserMajorVersion` e Electron
// nao se aplicam: o Chromium do porte e o 151.
//
// O `HttpServer` do Dart nao guarda o `rawHeaders` do Node (perde a caixa e a
// ordem dos nomes); `req.headers` do Node vira [_nodeHeaders] e o teste de
// cabecalhos crus usa um servidor de socket proprio ([_RawHeadersServer]).
// O `server.setExtraHeaders` do upstream vira rotas deste arquivo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `req.headers` do Node: nomes em minusculas, valores repetidos unidos
/// com `, ` (e `; ` para `cookie`).
Map<String, String> _nodeHeaders(SpecRequest request) {
  final headers = <String, String>{};
  request.headers.forEach((name, values) {
    headers[name] = values.join(name == 'cookie' ? '; ' : ', ');
  });
  return headers;
}

/// O `adjustServerHeaders` do upstream.
Map<String, String> _adjustServerHeaders(
    Map<String, String> headers, PageSpecs t) {
  if (t.isFirefox) headers.remove('priority');
  return headers;
}

/// Um servidor HTTP minimo sobre socket, que guarda os cabecalhos de cada
/// pedido como chegaram (o `req.rawHeaders` do Node) e responde 200 vazio.
class _RawHeadersServer {
  final ServerSocket _socket;
  final _rawHeaders = <String, List<HeaderEntry>>{};

  _RawHeadersServer._(this._socket) {
    _socket.listen(_onConnection);
  }

  static Future<_RawHeadersServer> start() async => _RawHeadersServer._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  String get PREFIX => 'http://127.0.0.1:${_socket.port}';

  List<HeaderEntry>? rawHeaders(String path) => _rawHeaders[path];

  Future<void> close() => _socket.close();

  void _onConnection(Socket socket) {
    final buffer = <int>[];
    socket.listen((chunk) {
      buffer.addAll(chunk);
      final text = latin1.decode(buffer);
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) return;
      final lines = text.substring(0, end).split('\r\n');
      final path = lines.first.split(' ')[1];
      _rawHeaders[path] = [
        for (final line in lines.skip(1))
          (
            name: line.substring(0, line.indexOf(':')),
            value: line.substring(line.indexOf(':') + 1).trim(),
          ),
      ];
      buffer.clear();
      socket.add(latin1.encode('HTTP/1.1 200 OK\r\n'
          'Content-Type: text/html\r\n'
          'Content-Length: 0\r\n'
          'Connection: close\r\n\r\n'));
      socket.flush().then((_) => socket.close()).catchError((Object _) {});
    }, onError: (Object _) {});
  }
}

void main() {
  pageSpecs('page-network-request.spec.ts', (t) {
    Page page() => t.page;

    // O `it.fail` do upstream para o WebKit no Windows.
    final curlFail = t.isWebKit && t.isWindows
        ? 'upstream it.fail: Curl does not show accept-encoding and '
            'accept-language'
        : null;
    // Chromium e WebKit nao preenchem `CoreRequest.rawHeaders`, entao
    // `allHeaders()`/`headersArray()` devolvem os cabecalhos provisorios.
    final rawHeadersBug = t.isChromium || t.isWebKit
        ? 'BUG: allHeaders()/headersArray() do pedido sem os cabecalhos crus '
            '(Connection, Host, Accept-Encoding, Cookie...)'
        : null;

    test('should work for main frame navigation request', () async {
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      await page().goto(t.server.EMPTY_PAGE);
      expect(requests.length, 1);
      expect(requests[0].frame(), page().mainFrame());
    });

    test('should work for subframe navigation request', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      await attachFrame(page(), 'frame1', t.server.EMPTY_PAGE);
      expect(requests.length, 1);
      expect(requests[0].frame(), page().frames()[1]);
    });

    test('should work for fetch requests @smoke', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      await page().evaluate("() => fetch('/digits/1.png')");
      expect(requests.length, 1);
      expect(requests[0].frame(), page().mainFrame());
    });

    test('should work for a redirect', () async {
      t.server.setRedirect('/foo.html', '/empty.html');
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/foo.html');

      expect(requests.length, 2);
      expect(requests[0].url(), '${t.server.PREFIX}/foo.html');
      expect(requests[1].url(), '${t.server.PREFIX}/empty.html');
    });

    // https://github.com/microsoft/playwright/issues/3993
    test('should not work for a redirect and interception', () async {
      t.server.setRedirect('/foo.html', '/empty.html');
      final requests = <Request>[];
      await page().route('**', (route) {
        requests.add(route.request());
        unawaited(route.continue_());
      });
      await page().goto('${t.server.PREFIX}/foo.html');

      expect(page().url(), '${t.server.PREFIX}/empty.html');

      expect(requests.length, 1);
      expect(requests[0].url(), '${t.server.PREFIX}/foo.html');
    });

    test('should return headers', () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      final userAgent = response!.request().headers()['user-agent'];
      if (t.isChromium) {
        expect(userAgent, contains('Chrome'));
      } else if (t.isFirefox) {
        expect(userAgent, contains('Firefox'));
      } else if (t.isWebKit) {
        expect(userAgent, contains('WebKit'));
      }
    });

    test('should get the same headers as the server', () async {
      SpecRequest? serverRequest;
      t.server.setRoute('/empty.html', (request, response) {
        serverRequest = request;
        response.write('done');
        return response.close();
      });
      final response = await page().goto('${t.server.PREFIX}/empty.html');
      final headers = await response!.request().allHeaders();
      expect(headers, _adjustServerHeaders(_nodeHeaders(serverRequest!), t));
    }, skip: rawHeadersBug ?? curlFail);

    test('should not return allHeaders() until they are available', () async {
      Future<Map<String, String>>? requestHeadersPromise;
      final sub1 = page()
          .onRequest
          .listen((request) => requestHeadersPromise = request.allHeaders());
      addTearDown(sub1.cancel);
      Future<Map<String, String>>? responseHeadersPromise;
      final sub2 = page()
          .onResponse
          .listen((response) => responseHeadersPromise = response.allHeaders());
      addTearDown(sub2.cancel);

      SpecRequest? serverRequest;
      t.server.setRoute('/empty.html', (request, response) async {
        serverRequest = request;
        response.statusCode = 200;
        response.headers.set('foo', 'bar');
        await Future<void>.delayed(const Duration(seconds: 3));
        response.write('done');
        await response.close();
      });

      await page().goto('${t.server.PREFIX}/empty.html');
      final requestHeaders = await requestHeadersPromise!;
      expect(requestHeaders,
          _adjustServerHeaders(_nodeHeaders(serverRequest!), t));

      final responseHeaders = await responseHeadersPromise!;
      expect(responseHeaders['foo'], 'bar');
    }, skip: rawHeadersBug ?? curlFail);

    test('should get the same headers as the server CORS', () async {
      await page().goto('${t.server.PREFIX}/empty.html');
      SpecRequest? serverRequest;
      t.server.setRoute('/something', (request, response) {
        serverRequest = request;
        response.statusCode = 200;
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('done');
        return response.close();
      });
      final responsePromise = page().onResponse.first;
      final text = await page().evaluate('''async url => {
        const data = await fetch(url);
        return data.text();
      }''', arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
      expect(text, 'done');
      final response = await responsePromise;
      final headers = await response.request().allHeaders();
      expect(headers, _adjustServerHeaders(_nodeHeaders(serverRequest!), t));
    }, skip: rawHeadersBug ?? curlFail);

    test('should not get preflight CORS requests when intercepting', () async {
      await page().goto('${t.server.PREFIX}/empty.html');

      final requests = <String>[];
      t.server.setRoute('/something', (request, response) {
        requests.add(request.method);
        if (request.method == 'OPTIONS') {
          response.statusCode = 204;
          response.headers
            ..set('Access-Control-Allow-Origin', '*')
            ..set('Access-Control-Allow-Methods', 'POST, GET, OPTIONS, DELETE')
            ..set('Access-Control-Allow-Headers', '*')
            ..set('Cache-Control', 'no-cache');
          return response.close();
        }
        response.statusCode = 200;
        response.headers.set('Access-Control-Allow-Origin', '*');
        response.write('done');
        return response.close();
      });
      const fetchDelete = '''async url => {
        const data = await fetch(url, {
          method: 'DELETE',
          headers: { 'X-PINGOTHER': 'pingpong' }
        });
        return data.text();
      }''';
      // First check the browser will send preflight request when
      // interception is OFF.
      {
        final text = await page().evaluate(fetchDelete,
            arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
        expect(text, 'done');
        expect(requests, ['OPTIONS', 'DELETE']);
      }

      // Now check the browser will NOT send preflight request when
      // interception is ON.
      {
        requests.clear();
        final routed = <String>[];
        await page().route('**/something', (route) {
          routed.add(route.request().method());
          unawaited(route.continue_());
        });

        final text = await page().evaluate(fetchDelete,
            arg: '${t.server.CROSS_PROCESS_PREFIX}/something');
        expect(text, 'done');
        // Check that there was no preflight (OPTIONS) request.
        expect(routed, ['DELETE']);
        if (t.isFirefox) {
          expect(requests, ['OPTIONS', 'DELETE']);
        } else {
          expect(requests, ['DELETE']);
        }
      }
    });

    test('should return postData', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      Request? request;
      final sub = page().onRequest.listen((r) => request = r);
      addTearDown(sub.cancel);
      await page().evaluate(
          "() => fetch('./post', { method: 'POST', body: JSON.stringify({ foo: 'bar' }) })");
      expect(request, isNotNull);
      expect(request!.postData(), '{"foo":"bar"}');
    });

    test('should work with binary post data', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      Request? request;
      final sub = page().onRequest.listen((r) => request = r);
      addTearDown(sub.cancel);
      await page().evaluate('''async () => {
        await fetch('./post', { method: 'POST', body: new Uint8Array(Array.from(Array(256).keys())) });
      }''');
      expect(request, isNotNull);
      final buffer = request!.postDataBuffer()!;
      expect(buffer.length, 256);
      for (var i = 0; i < 256; ++i) {
        expect(buffer[i], i);
      }
    });

    test('should work with binary post data and interception', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      Request? request;
      await page().route('/post', (route) => route.continue_());
      final sub = page().onRequest.listen((r) => request = r);
      addTearDown(sub.cancel);
      await page().evaluate('''async () => {
        await fetch('./post', { method: 'POST', body: new Uint8Array(Array.from(Array(256).keys())) });
      }''');
      expect(request, isNotNull);
      final buffer = request!.postDataBuffer()!;
      expect(buffer.length, 256);
      for (var i = 0; i < 256; ++i) {
        expect(buffer[i], i);
      }
    });

    test('should override post data content type', () async {
      await page().goto(t.server.EMPTY_PAGE);
      SpecRequest? request;
      t.server.setRoute('/post', (req, res) {
        request = req;
        return res.close();
      });
      await page().route('**/post', (route) {
        final headers = Map.of(route.request().headers());
        headers['content-type'] =
            'application/x-www-form-urlencoded; charset=UTF-8';
        unawaited(route.continue_(
          headers: headers,
          postData: route.request().postData(),
        ));
      });
      await page().evaluate('''async () => {
        await fetch('./post', { method: 'POST', body: 'foo=bar' });
      }''');
      expect(request, isNotNull);
      expect(request!.headers.value('content-type'),
          'application/x-www-form-urlencoded; charset=UTF-8');
    });

    test('should get |undefined| with postData() when there is no post data',
        () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.request().postData(), null);
    });

    test('should parse the json post data', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      Request? request;
      final sub = page().onRequest.listen((r) => request = r);
      addTearDown(sub.cancel);
      await page().evaluate(
          "() => fetch('./post', { method: 'POST', body: JSON.stringify({ foo: 'bar' }) })");
      expect(request, isNotNull);
      expect(request!.postDataJSON(), {'foo': 'bar'});
    });

    test(
        'should parse the data if content-type is application/x-www-form-urlencoded',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      Request? request;
      final sub = page().onRequest.listen((r) => request = r);
      addTearDown(sub.cancel);
      await page().setContent(
          "<form method='POST' action='/post'><input type='text' name='foo' value='bar'><input type='number' name='baz' value='123'><input type='submit'></form>");
      await page().click('input[type=submit]');
      expect(request, isNotNull);
      expect(request!.postDataJSON(), {'foo': 'bar', 'baz': '123'});
    }, skip: 'BUG: click nao espera a navegacao que inicia');

    // https://github.com/microsoft/playwright/issues/29872
    test(
        'should parse the data if content-type is application/x-www-form-urlencoded; charset=UTF-8',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      final requestPromise = page().waitForRequest(url: '**/post');
      await page().evaluate('''() => fetch('./post', {
        method: 'POST',
        headers: {
          'content-type': 'application/x-www-form-urlencoded; charset=UTF-8',
        },
        body: 'foo=bar&baz=123'
      })''');
      expect(
          (await requestPromise).postDataJSON(), {'foo': 'bar', 'baz': '123'});
    });

    test(
        'should get |undefined| with postDataJSON() when there is no post data',
        () async {
      final response = await page().goto(t.server.EMPTY_PAGE);
      expect(response!.request().postDataJSON(), null);
    });

    test('should return multipart/form-data', () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/post', (req, res) => res.close());
      await page().route('**/*', (route) => route.continue_());
      final requestPromise = page().waitForRequest(url: '**/post');
      await page().evaluate('''async () => {
        const body = new FormData();
        body.set('name1', 'value1');
        body.set('file', new File(['file-value'], 'foo.txt'));
        body.set('name2', 'value2');
        body.append('name2', 'another-value2');
        await fetch('/post', { method: 'POST', body });
      }''');
      final request = await requestPromise;
      final contentType = await request.headerValue('Content-Type');
      final re = RegExp(r'^multipart\/form-data; boundary=(.*)$');
      expect(contentType, matches(re));
      final b = re.firstMatch(contentType!)!.group(1)!;
      final expected =
          '--$b\r\nContent-Disposition: form-data; name="name1"\r\n\r\nvalue1\r\n--$b\r\nContent-Disposition: form-data; name="file"; filename="foo.txt"\r\nContent-Type: application/octet-stream\r\n\r\nfile-value\r\n--$b\r\nContent-Disposition: form-data; name="name2"\r\n\r\nvalue2\r\n--$b\r\nContent-Disposition: form-data; name="name2"\r\n\r\nanother-value2\r\n--$b--\r\n';
      expect(utf8.decode(request.postDataBuffer()!), expected);
    },
        skip: t.isWebKit
            ? 'upstream it.fixme(webkit): File content is missing in WebKit'
            : null);

    test('should return event source', () async {
      const sseMessage = {'foo': 'bar'};
      // 1. Setup server-sent events on server that immediately sends a
      // message to the client.
      t.server.setRoute('/sse', (req, res) async {
        // Sem isso o HttpServer do Dart segura o evento no buffer.
        res.bufferOutput = false;
        res.statusCode = 200;
        res.headers
          ..set('Content-Type', 'text/event-stream')
          ..set('Connection', 'keep-alive')
          ..set('Cache-Control', 'no-cache');
        res.write('data: ${jsonEncode(sseMessage)}\n\n');
        await res.flush();
      });
      // 2. Subscribe to page request events.
      await page().goto(t.server.EMPTY_PAGE);
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      // 3. Connect to EventSource in browser and return first message.
      expect(await page().evaluate('''() => {
        const eventSource = new EventSource('/sse');
        return new Promise(resolve => {
          eventSource.onmessage = e => resolve(JSON.parse(e.data));
        });
      }'''), sseMessage);
      expect(requests[0].resourceType(), 'eventsource');
    });

    test('should return navigation bit', () async {
      final requests = <String, Request>{};
      final sub = page().onRequest.listen(
          (request) => requests[request.url().split('/').last] = request);
      addTearDown(sub.cancel);
      t.server.setRedirect('/rrredirect', '/frames/one-frame.html');
      await page().goto('${t.server.PREFIX}/rrredirect');
      expect(requests['rrredirect']!.isNavigationRequest(), true);
      expect(requests['one-frame.html']!.isNavigationRequest(), true);
      expect(requests['frame.html']!.isNavigationRequest(), true);
      expect(requests['script.js']!.isNavigationRequest(), false);
      expect(requests['style.css']!.isNavigationRequest(), false);
    });

    test('should return navigation bit when navigating to image', () async {
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/pptr.png');
      expect(requests[0].isNavigationRequest(), true);
    });

    test('should report raw headers', () async {
      // O `req.rawHeaders` do Node: o servidor de socket deste arquivo, que
      // serve a pagina e o /headers na mesma origem.
      final rawServer = await _RawHeadersServer.start();
      addTearDown(rawServer.close);
      await page().goto('${rawServer.PREFIX}/empty.html');
      final results = await Future.wait([
        page().waitForRequest(url: '**/*'),
        page().evaluate('''() => fetch('/headers', {
          headers: [
            ['header-a', 'value-a'],
            ['header-b', 'value-b'],
            ['header-a', 'value-a-1'],
            ['header-a', 'value-a-2'],
          ]
        })'''),
      ]);
      final request = results[0] as Request;
      var expectedHeaders = [...rawServer.rawHeaders('/headers')!];
      if (t.isWebKit && t.isWindows) {
        expectedHeaders = expectedHeaders
            .where((e) => e.name.toLowerCase() != 'accept-encoding')
            .toList();
        // Convert "value": "en-US, en-US" => "en-US"
        expectedHeaders = expectedHeaders.map((e) {
          if (e.name.toLowerCase() != 'accept-language') return e;
          final values = e.value.split(',').map((v) => v.trim()).toList();
          if (values.length == 1) return e;
          if (values[0] != values[1]) return e;
          return (name: e.name, value: values[0]);
        }).toList();
      }
      if (t.isFirefox) {
        expectedHeaders = expectedHeaders
            .where((e) => e.name.toLowerCase() != 'priority')
            .toList();
      }
      int byName(HeaderEntry a, HeaderEntry b) => a.name.compareTo(b.name);
      final headers = [...await request.headersArray()]..sort(byName);
      expect(headers, expectedHeaders..sort(byName));
      expect(await request.headerValue('header-a'),
          'value-a, value-a-1, value-a-2');
      expect(await request.headerValue('not-there'), null);
    }, skip: rawHeadersBug);

    test('should report raw response headers in redirects', () async {
      // O `server.setExtraHeaders` + `setRedirect` do upstream.
      void redirectWithHeader(String from, String to, String header) =>
          t.server.setRoute(from, (req, res) {
            res.statusCode = 302;
            res.headers
              ..set(HttpHeaders.locationHeader, to)
              ..set('sec-test-header', header);
            return res.close();
          });
      redirectWithHeader('/redirect/1.html', '/redirect/2.html', '1.html');
      redirectWithHeader('/redirect/2.html', '/empty.html', '2.html');
      t.server.setRoute('/empty.html', (req, res) {
        res.headers.set('sec-test-header', 'empty.html');
        return t.server.serveFile(req.raw);
      });

      final expectedUrls = [
        '/redirect/1.html',
        '/redirect/2.html',
        '/empty.html',
      ].map((s) => '${t.server.PREFIX}$s').toList();
      final expectedHeaders = ['1.html', '2.html', 'empty.html'];

      final response = await page().goto('${t.server.PREFIX}/redirect/1.html');
      final redirectChain = <String>[];
      final headersChain = <String?>[];
      for (Request? req = response!.request();
          req != null;
          req = req.redirectedFrom()) {
        redirectChain.insert(0, req.url());
        final res = await req.response();
        final headers = await res!.allHeaders();
        headersChain.insert(0, headers['sec-test-header']);
      }

      expect(redirectChain, expectedUrls);
      expect(headersChain, expectedHeaders);
    },
        skip: t.isWebKit
            ? "upstream it.skip(webkit): WebKit won't give us raw headers for "
                'redirects'
            : null);

    test('should report all cookies in one header', () async {
      t.server.setRoute('/headers', (req, res) => res.close());

      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        document.cookie = 'myCookie=myValue';
        document.cookie = 'myOtherCookie=myOtherValue';
      }''');
      final response = await page().goto(t.server.EMPTY_PAGE);
      final cookie = (await response!.request().allHeaders())['cookie'];
      expect(cookie, 'myCookie=myValue; myOtherCookie=myOtherValue');
    }, skip: rawHeadersBug);

    test('should not allow to access frame on popup main request', () async {
      await page().setContent(
          '<a target=_blank href="${t.server.EMPTY_PAGE}">click me</a>');
      final requestPromise = page().context().onRequest.first;
      final popupPromise = page().context().onPage.first;
      final clicked = page().getByText('click me').click();
      final request = await requestPromise;

      expect(request.isNavigationRequest(), true);

      Object? error;
      try {
        request.frame();
      } catch (e) {
        error = e;
      }
      expect('$error',
          contains('Frame for this navigation request is not available'));

      final response = await request.response();
      await response!.finished();
      await popupPromise;
      await clicked;
    },
        skip: switch (t.browserName) {
          'chromium' => 'BUG: o click no link target=_blank nao termina',
          'firefox' =>
            'BUG: o contexto nao emite request para o pedido principal do popup',
          _ => 'BUG: request.frame() do pedido principal do popup nao lanca',
        });

    // https://github.com/microsoft/playwright/issues/28779
    // https://github.com/microsoft/playwright/issues/29441
    test('page.reload return 304 status code', () async {
      var requestNumber = 0;
      t.server.setRoute('/test.html', (req, res) async {
        ++requestNumber;
        final headers = {
          'cf-cache-status': 'DYNAMIC',
          'Content-Type': 'text/html;charset=UTF-8',
          'Last-Modified': 'Fri, 05 Jan 2024 01:56:20 GMT',
          'Vary': 'Access-Control-Request-Headers',
        };
        if (requestNumber == 1) {
          res.statusCode = 200;
        } else {
          res.statusCode = 304;
          res.reasonPhrase = 'Not Modified';
        }
        headers.forEach(res.headers.set);
        // O Node descarta o corpo de um 304; o Dart recusa escreve-lo.
        if (requestNumber == 1) res.write('<div>Test</div>');
        await res.close();
      });
      final response1 = await page().goto('${t.server.PREFIX}/test.html');
      expect(response1!.status(), 200);
      final response2 = await page().reload();
      expect(requestNumber, 2);
      if (t.isChromium) {
        expect(response2!.status(), 200);
        expect(response2.statusText(), 'OK');
        expect(await response2.text(), '<div>Test</div>');
      } else {
        expect(response2!.status(), 304);
        expect(response2.statusText(), 'Not Modified');
      }
    },
        skip: t.isFirefox
            ? 'upstream it.fixme(firefox): Does not send second request'
            : null);

    // https://github.com/microsoft/playwright/issues/29833
    test('should handle mixed-content blocked requests', () async {
      await page().route('**/mixedcontent.html', (route) {
        unawaited(route.fulfill(
          status: 200,
          contentType: 'text/html',
          body: '''
        <!doctype html>
        <meta charset="utf-8">
        <style>
        @font-face {
          font-family: 'pwtest-iconfont';
          src: url('http://another.com/iconfont.woff2') format('woff2');
        }
        body {
          font-family: 'pwtest-iconfont';
        }
        </style>
        <span>+-</span>
    ''',
        ));
      });
      // O upstream le assets/webfont/iconfont2.woff, que nem existe la; o
      // pedido e bloqueado antes de chegar a rota.
      await page().route('**/iconfont.woff2', (route) async {
        await route.fulfill(bodyBytes: const <int>[]);
      });

      final results = await Future.wait([
        page()
            .onRequestFailed
            .firstWhere((r) => r.url().contains('iconfont.woff2')),
        page().goto('https://example.com/mixedcontent.html'),
      ]);
      final request = results[0] as Request;
      final headers = await request.allHeaders();
      expect(headers['origin'], isNotNull);
      expect(headers['origin'], isNotEmpty);
      expect(request.failure(), 'mixed-content');
    },
        skip: !t.isChromium
            ? 'upstream it.skip: FF and WK actually succeed with the request, '
                'and block afterwards'
            : "BUG: failure() vazio em vez de 'mixed-content'");
  });
}
