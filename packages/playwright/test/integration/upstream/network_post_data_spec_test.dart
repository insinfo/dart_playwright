// Porte de tests/page/network-post-data.spec.ts.
//
// Os `it.fail(...)` do upstream (o teste roda e precisa falhar) viram `skip`
// nos navegadores em que o upstream espera a falha.
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

void main() {
  pageSpecs('network-post-data.spec.ts', (t) {
    Page page() => t.page;

    test('should return correct postData buffer for utf-8 body', () async {
      await page().goto(t.server.EMPTY_PAGE);
      const value = 'baẞ';
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**'),
        page().evaluate('''({ url, value }) => {
      const request = new Request(url, {
        method: 'POST',
        body: JSON.stringify(value),
      });
      request.headers.set('content-type', 'application/json;charset=UTF-8');
      return fetch(request);
    }''', arg: {'url': '${t.server.PREFIX}/title.html', 'value': value}),
      ]);
      final request = results[0] as Request;
      expect(request.postDataBuffer(), utf8.encode(jsonEncode(value)));
      expect(request.postDataJSON(), value);
    });

    test('should return post data w/o content-type @smoke', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**'),
        page().evaluate('''({ url }) => {
      const request = new Request(url, {
        method: 'POST',
        body: JSON.stringify({ value: 42 }),
      });
      request.headers.set('content-type', '');
      return fetch(request);
    }''', arg: {'url': '${t.server.PREFIX}/title.html'}),
      ]);
      final request = results[0] as Request;
      expect(request.postDataJSON(), {'value': 42});
    });

    test('should throw on invalid JSON in post data', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**'),
        page().evaluate('''({ url }) => {
      const request = new Request(url, {
        method: 'POST',
        body: '<not a json>',
      });
      return fetch(request);
    }''', arg: {'url': '${t.server.PREFIX}/title.html'}),
      ]);
      final request = results[0] as Request;
      Object? error;
      try {
        request.postDataJSON();
      } catch (e) {
        error = e;
      }
      expect(error.toString(),
          contains('POST data is not a valid JSON object: <not a json>'));
    });

    test('should return post data for PUT requests', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**'),
        page().evaluate('''({ url }) => {
      const request = new Request(url, {
        method: 'PUT',
        body: JSON.stringify({ value: 42 }),
      });
      return fetch(request);
    }''', arg: {'url': '${t.server.PREFIX}/title.html'}),
      ]);
      final request = results[0] as Request;
      expect(request.postDataJSON(), {'value': 42});
    });

    test('should get post data for file/blob', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**/*'),
        page().evaluate('''() => {
      const file = new File(['file-contents'], 'filename.txt');

      void fetch('/data', {
        method: 'POST',
        headers: {
          'content-type': 'application/octet-stream'
        },
        body: file
      });
    }'''),
      ]);
      final request = results[0] as Request;
      expect(request.postData(), 'file-contents');
    },
        skip: t.isWebKit || t.isChromium
            ? 'it.fail no upstream (webkit e chromium)'
            : false);

    test('should get post data for navigator.sendBeacon api calls', () async {
      // https://github.com/microsoft/playwright/issues/12231
      await page().goto(t.server.EMPTY_PAGE);
      final results = await Future.wait<Object?>([
        page().waitForRequest(url: '**/*'),
        page().evaluate(
            '() => navigator.sendBeacon(window.location.origin + \'/api/foo\', new Blob([JSON.stringify({ foo: \'bar\' })]))'),
      ]);
      final request = results[0] as Request;
      expect(request.method(), 'POST');
      expect(request.url(), '${t.server.PREFIX}/api/foo');
      expect(request.postDataJSON(), {'foo': 'bar'});
    },
        skip: t.isChromium
            ? 'it.fail no upstream (chromium): postData is empty'
            : t.isWebKit
                ? 'it.fail no upstream (webkit): postData is empty'
                : false);
  });
}
