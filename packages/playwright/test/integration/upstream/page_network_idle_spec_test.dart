// Porte de tests/page/page-network-idle.spec.ts.
//
// Os assets networkidle.html, networkidle.js, networkidle-frame.html e
// popup/popup.html do upstream nao existem em test/assets; este arquivo os
// serve com `setRoute`, com o mesmo conteudo. O servidor do porte nao tem o
// WebSocket em /ws que o networkidle.js abre; a conexao falha, o que nao
// muda a espera por networkidle. O `setTimeout` de 500ms que o upstream usa
// para medir o tempo ate o networkidle virou um `Stopwatch`.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

const _networkIdleHtml = "<script src='networkidle.js'></script>\n";

const _networkIdleJs = '''
async function main() {
  window.ws = new WebSocket('ws://localhost:' + window.location.port + '/ws');
  window.ws.addEventListener('message', message => {});

  fetch('fetch-request-a.js');
  window.top.fetchSecond = () => {
    // Do not return the promise here.
    fetch('fetch-request-b.js');
  };
}

main();
''';

const _networkIdleFrameHtml = "<iframe src='networkidle.html'></iframe>\n";

const _popupHtml = '''<!DOCTYPE html>
<html>
  <head>
    <title>Popup</title>
    <script>
      window.initialUserAgent = navigator.userAgent;
    </script>
  </head>
  <body>
    I am a popup
  </body>
</html>
''';

/// Serve os assets do upstream que faltam em test/assets, como o
/// `serveFile` do servidor (content-type pela extensao, sem cache).
void _serveUpstreamAssets(PageSpecsServer server) {
  void asset(String path, String body, String mimeType) =>
      server.setRoute(path, (req, res) async {
        res.headers.set('content-type', mimeType);
        res.headers.set('cache-control', 'no-cache, no-store');
        res.write(body);
        await res.close();
      });
  asset('/networkidle.html', _networkIdleHtml, 'text/html; charset=utf-8');
  asset('/networkidle.js', _networkIdleJs,
      'application/javascript; charset=utf-8');
  asset('/networkidle-frame.html', _networkIdleFrameHtml,
      'text/html; charset=utf-8');
  asset('/popup/popup.html', _popupHtml, 'text/html; charset=utf-8');
}

Future<void> _networkIdleTest(
    Frame frame, PageSpecsServer server, Future<Response?> Function() action,
    {bool isSetContent = false}) async {
  Future<void> waitForRequest(String suffix) => Future.wait([
        server.waitForRequest(suffix),
        frame.page().waitForRequest(url: server.PREFIX + suffix),
      ]);

  HttpResponse? responseA;
  HttpResponse? responseB;
  // Hold on to a bunch of requests without answering.
  server.setRoute('/fetch-request-a.js', (req, res) => responseA = res);
  final firstFetchResourceRequested = waitForRequest('/fetch-request-a.js');
  server.setRoute('/fetch-request-b.js', (req, res) => responseB = res);
  final secondFetchResourceRequested = waitForRequest('/fetch-request-b.js');

  final waitForLoadPromise = isSetContent
      ? Future<void>.value()
      : frame.waitForNavigation(waitUntil: WaitUntilState.load);

  // Navigate to a page which loads immediately and then does a bunch of
  // requests via javascript's fetch method.
  final actionPromise = action();

  // Track when the action gets completed.
  var actionFinished = false;
  unawaited(
      actionPromise.then((_) => actionFinished = true, onError: (Object _) {}));

  // Wait for the frame's 'load' event.
  await waitForLoadPromise;
  expect(actionFinished, false);

  // Wait for the initial resource to be requested.
  await firstFetchResourceRequested;
  expect(actionFinished, false);

  // Trigger the second request.
  await frame.page().evaluate("() => window['fetchSecond']()");
  // Finish the first request.
  responseA!.statusCode = 404;
  responseA!.write('File not found');
  unawaited(responseA!.close());

  // Wait for the second round to be requested.
  await secondFetchResourceRequested;
  expect(actionFinished, false);

  // Finishing the second response should trigger networkidle.
  final timer = Stopwatch()..start();
  responseB!.statusCode = 404;
  responseB!.write('File not found');
  unawaited(responseB!.close());

  final response = await actionPromise;
  timer.stop();
  expect(timer.elapsedMilliseconds, greaterThanOrEqualTo(500));
  if (!isSetContent) expect(response!.ok(), true);
}

void main() {
  pageSpecs('page-network-idle.spec.ts', (t) {
    Page page() => t.page;

    setUp(() => _serveUpstreamAssets(t.server));

    test('should navigate to empty page with networkidle', () async {
      final response = await page()
          .goto(t.server.EMPTY_PAGE, waitUntil: WaitUntilState.networkidle);
      expect(response!.status(), 200);
    });

    test('should wait for networkidle to succeed navigation', () async {
      await _networkIdleTest(page().mainFrame(), t.server, () {
        return page().goto('${t.server.PREFIX}/networkidle.html',
            waitUntil: WaitUntilState.networkidle);
      });
    });

    test(
        'should wait for networkidle to succeed navigation with request from previous navigation',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/foo.js', (req, res) {});
      await page().setContent("<script>fetch('foo.js');</script>");
      await _networkIdleTest(page().mainFrame(), t.server, () {
        return page().goto('${t.server.PREFIX}/networkidle.html',
            waitUntil: WaitUntilState.networkidle);
      });
    });

    test('should wait for networkidle in waitForNavigation', () async {
      await _networkIdleTest(page().mainFrame(), t.server, () {
        final promise =
            page().waitForNavigation(waitUntil: WaitUntilState.networkidle);
        unawaited(page()
            .goto('${t.server.PREFIX}/networkidle.html')
            .then((_) {}, onError: (Object _) {}));
        return promise;
      });
    });

    test('should wait for networkidle in setContent', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await _networkIdleTest(page().mainFrame(), t.server, () async {
        await page().setContent("<script src='networkidle.js'></script>",
            waitUntil: WaitUntilState.networkidle);
        return null;
      }, isSetContent: true);
    });

    test(
        'should wait for networkidle in setContent with request from previous navigation',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRoute('/foo.js', (req, res) {});
      await page().setContent("<script>fetch('foo.js');</script>");
      await _networkIdleTest(page().mainFrame(), t.server, () async {
        await page().setContent("<script src='networkidle.js'></script>",
            waitUntil: WaitUntilState.networkidle);
        return null;
      }, isSetContent: true);
    });

    test('should wait for networkidle when navigating iframe', () async {
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
      final frame = page().mainFrame().childFrames()[0];
      await _networkIdleTest(
          frame,
          t.server,
          () => frame.goto('${t.server.PREFIX}/networkidle.html',
              waitUntil: WaitUntilState.networkidle));
    });

    test('should wait for networkidle in setContent from the child frame',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      await _networkIdleTest(page().mainFrame(), t.server, () async {
        await page().setContent("<iframe src='networkidle.html'></iframe>",
            waitUntil: WaitUntilState.networkidle);
        return null;
      }, isSetContent: true);
    });

    test('should wait for networkidle from the child frame', () async {
      await _networkIdleTest(page().mainFrame(), t.server, () {
        return page().goto('${t.server.PREFIX}/networkidle-frame.html',
            waitUntil: WaitUntilState.networkidle);
      });
    });

    test('should wait for networkidle from the popup', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''
    <button id=box1 onclick="window.open('./popup/popup.html')">Button1</button>
    <button id=box2 onclick="window.open('./popup/popup.html')">Button2</button>
    <button id=box3 onclick="window.open('./popup/popup.html')">Button3</button>
    <button id=box4 onclick="window.open('./popup/popup.html')">Button4</button>
    <button id=box5 onclick="window.open('./popup/popup.html')">Button5</button>
  ''');
      for (var i = 1; i < 6; ++i) {
        final results = await Future.wait<Object?>([
          page().onPopup.first,
          page().click('#box$i'),
        ]);
        final popup = results[0] as Page;
        await popup.waitForLoadState(state: WaitUntilState.networkidle);
      }
    });

    test('should wait for networkidle when iframe attaches and detaches',
        () async {
      t.server.setRoute('/empty.html', (req, res) {});
      var done = false;
      final promise = page().setContent('''
    <body>
      <script>
        const iframe = document.createElement('iframe');
        iframe.src = ${jsonEncode(t.server.EMPTY_PAGE)};
        document.body.appendChild(iframe);
      </script>
    </body>
  ''', waitUntil: WaitUntilState.networkidle).then((_) => done = true);
      await page().waitForTimeout(const Duration(milliseconds: 600));
      expect(done, false);
      await page()
          .evaluate("() => { document.querySelector('iframe').remove(); }");
      await promise;
      expect(done, true);
    });

    test('should work after repeated navigations in the same page', () async {
      // https://github.com/microsoft/playwright/issues/18283
      var requestCount = 0;
      await page().route('**/empty.html', (route) {
        unawaited(route.fulfill(
          contentType: 'text/html',
          body: '''
        <script>
          fetch('http://localhost:8000/sample').then(res => console.log(res.json()))
        </script>''',
        ));
      });

      await page().route('**/sample', (route) {
        requestCount++;
        unawaited(route.fulfill(
          contentType: 'application/json',
          body: '{"content":"sample"}',
        ));
      });

      await page()
          .goto(t.server.EMPTY_PAGE, waitUntil: WaitUntilState.networkidle);
      expect(requestCount, 1);
      await page()
          .goto(t.server.EMPTY_PAGE, waitUntil: WaitUntilState.networkidle);
      expect(requestCount, 2);
    });

    void sseRoute() => t.server.setRoute('/sse', (req, res) async {
          // Sem buffer: o HttpServer do Dart seguraria o evento.
          res.bufferOutput = false;
          res.headers.set('Content-Type', 'text/event-stream');
          res.headers.set('Connection', 'keep-alive');
          res.headers.set('Cache-Control', 'no-cache');
          res.write('data: hello\n\n');
          await res.flush();
        });

    test('should not wait for an open EventSource connection', () async {
      // https://github.com/microsoft/playwright/issues/37226
      sseRoute();
      t.server.setRoute('/sse-page.html', (req, res) async {
        res.headers.set('Content-Type', 'text/html');
        res.write("<script>new EventSource('/sse');</script>");
        await res.close();
      });

      final response = await page().goto('${t.server.PREFIX}/sse-page.html',
          waitUntil: WaitUntilState.networkidle);
      expect(response!.status(), 200);
    });

    test('should not wait for an open EventSource connection in setContent',
        () async {
      // https://github.com/microsoft/playwright/issues/37226
      sseRoute();

      await page().goto(t.server.EMPTY_PAGE);
      await page().setContent('''<script>
    window.__sseOpened = new Promise(resolve => {
      const es = new EventSource('/sse');
      es.onmessage = () => resolve();
    });
  </script>''', waitUntil: WaitUntilState.networkidle);
      await page().evaluate("() => window['__sseOpened']");
    });
  });
}
