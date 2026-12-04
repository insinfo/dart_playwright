// Porte de tests/page/workers.spec.ts.
//
// Os assets de tests/assets/worker/ do upstream nao existem em
// test/assets; o `_serveWorkerAssets` os serve com o mesmo conteudo, por
// rota, em cada teste. `Worker.evaluate` do porte nao recebe argumento: o
// `worker.evaluate(fn, arg)` do upstream vira a funcao chamada com o
// argumento em JSON no proprio texto. `page.waitForEvent('worker')` e o
// `waitForWorker`, `page.waitForEvent('console', pred)` o
// `waitForConsoleMessage`, `worker.once('close')` o `onClose.first` e
// `worker.waitForEvent('console')` o `onConsole.first`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `kTargetClosedErrorMessage` de tests/config/errors.ts.
const _kTargetClosedErrorMessage =
    'Target page, context or browser has been closed';

const _workerHtml = '''<!DOCTYPE html>
<html>
  <head>
    <title>Worker test</title>
  </head>
  <body>
    <script>
      var worker = new Worker('worker.js');
      worker.onmessage = function(message) {
        console.log(message.data);
      };
    </script>
  </body>
</html>''';

const _workerJs = '''console.log('hello from the worker');

function workerFunction() {
  return 'worker function result';
}

self.addEventListener('message', event => {
  console.log('got this data: ' + event.data);
});

(async function() {
  while (true) {
    self.postMessage(workerFunction.toString());
    await new Promise(x => setTimeout(x, 100));
  }
})();
''';

/// tests/assets/worker/worker.html e worker.js do upstream.
void _serveWorkerAssets(PageSpecsServer server) {
  void serve(String path, String body, String mime) =>
      server.setRoute(path, (req, res) async {
        res.headers.set(HttpHeaders.contentTypeHeader, mime);
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache, no-store');
        res.write(body);
        await res.close();
      });
  serve('/worker/worker.html', _workerHtml, 'text/html; charset=utf-8');
  serve(
      '/worker/worker.js', _workerJs, 'application/javascript; charset=utf-8');
}

/// `worker.evaluate(fn, arg)`: [fn] chamada com [arg] em JSON.
Future<dynamic> _evaluateWith(Worker worker, String fn, Object? arg) =>
    worker.evaluate('($fn)(${jsonEncode(arg)})');

void main() {
  pageSpecs('workers.spec.ts', (t) {
    Page page() => t.page;

    setUp(() => _serveWorkerAssets(t.server));

    test(
      'Page.workers @smoke',
      () async {
        await Future.wait<Object?>([
          page().waitForWorker(),
          page().goto('${t.server.PREFIX}/worker/worker.html'),
        ]);
        final worker = page().workers()[0];
        expect(worker.url(), contains('worker.js'));

        expect(await worker.evaluate("() => self['workerFunction']()"),
            'worker function result');

        await page().goto(t.server.EMPTY_PAGE);
        expect(page().workers().length, 0);
      },
    );

    test('should emit created and destroyed events', () async {
      final workerCreatedPromise = page().waitForWorker();
      final workerObj = await page().evaluateHandle(
          "() => new Worker(URL.createObjectURL(new Blob(['1'], { type: 'application/javascript' })))");
      final worker = await workerCreatedPromise;
      final workerThisObj = await worker.evaluateHandle('this');
      final workerDestroyedPromise = worker.onClose.first;
      await page()
          .evaluate('workerObj => workerObj.terminate()', arg: workerObj);
      expect(identical(await workerDestroyedPromise, worker), isTrue);
      final error = await errorOf(workerThisObj.getProperty('self'));
      expect('$error', contains('jsHandle.getProperty'));
      expect('$error', contains(_kTargetClosedErrorMessage));
    });

    test('should report console logs', () async {
      final results = await Future.wait<Object?>([
        page().waitForConsoleMessage(),
        page().evaluate(
            "() => new Worker(URL.createObjectURL(new Blob(['console.log(1)'], { type: 'application/javascript' })))"),
      ]);
      final message = results[0] as ConsoleMessage;
      expect(message.text(), '1');
      // Firefox's juggler had an issue that reported worker blob urls as
      // frame urls.
      expect(page().url(), isNot(contains('blob')));
    });

    test('should have timestamp on worker console messages', () async {
      // Account for the rounding of fractional timestamps.
      final before = DateTime.now().millisecondsSinceEpoch - 1;
      final results = await Future.wait<Object?>([
        page().waitForConsoleMessage(),
        page().evaluate(
            '''() => new Worker(URL.createObjectURL(new Blob(['console.log("ts")'], { type: 'application/javascript' })))'''),
      ]);
      final after = DateTime.now().millisecondsSinceEpoch + 1;
      final message = results[0] as ConsoleMessage;
      expect(message.text(), 'ts');
      expect(message.timestamp(), greaterThanOrEqualTo(before));
      expect(message.timestamp(), lessThanOrEqualTo(after));
    });

    test('should not report console logs from workers twice', () async {
      final messages = <String>[];
      final sub = page().onConsole.listen((msg) => messages.add(msg.text()));
      addTearDown(sub.cancel);
      await Future.wait<Object?>([
        page().evaluate(
            "() => new Worker(URL.createObjectURL(new Blob(['console.log(1); console.log(2);'], { type: 'application/javascript' })))"),
        page().waitForConsoleMessage(predicate: (msg) => msg.text() == '1'),
        page().waitForConsoleMessage(predicate: (msg) => msg.text() == '2'),
      ]);
      expect(messages, ['1', '2']);
      // Firefox's juggler had an issue that reported worker blob urls as
      // frame urls.
      expect(page().url(), isNot(contains('blob')));
    });

    test('should have JSHandles for console logs', () async {
      final logPromise = page().onConsole.first;
      await page().evaluate(
          "() => new Worker(URL.createObjectURL(new Blob(['console.log(1,2,3,this)'], { type: 'application/javascript' })))");
      final log = await logPromise;
      if (!t.isFirefox) {
        expect(log.text(), '1 2 3 DedicatedWorkerGlobalScope');
      } else {
        expect(log.text(), '1 2 3 JSHandle@object');
      }
      // expect(log.args().length).toBe(4);
      // expect(await (await log.args()[3].getProperty('origin')).jsonValue())
      //     .toBe('null');
    }, skip: 'API: ConsoleMessage.args() nao existe');

    test('should evaluate', () async {
      final workerCreatedPromise = page().waitForWorker();
      await page().evaluate(
          "() => new Worker(URL.createObjectURL(new Blob(['console.log(1)'], { type: 'application/javascript' })))");
      final worker = await workerCreatedPromise;
      expect(await worker.evaluate('1+1'), 2);
    });

    test('should report console event on the worker', () async {
      final results = await Future.wait<Object?>([
        page().waitForWorker(),
        page().evaluate('''() => {
          window.worker = new Worker(URL.createObjectURL(new Blob(['42'], { type: 'application/javascript' })));
        }'''),
      ]);
      final worker = results[0] as Worker;
      final messages = await Future.wait<Object?>([
        worker.onConsole.first,
        page().waitForConsoleMessage(),
        page().context().waitForConsoleMessage(),
        worker.evaluate('''() => {
          console.log('hello from worker');
        }'''),
      ]);
      final message1 = messages[0] as ConsoleMessage;
      expect(message1.text(), 'hello from worker');
      expect(identical(message1, messages[1]), isTrue);
      expect(identical(message1, messages[2]), isTrue);
    });

    test(
        'should report console event on the worker when not listening on page or context',
        () async {
      final results = await Future.wait<Object?>([
        page().waitForWorker(),
        page().evaluate('''() => {
          window.worker = new Worker(URL.createObjectURL(new Blob(['42'], { type: 'application/javascript' })));
        }'''),
      ]);
      final worker = results[0] as Worker;
      final messages = await Future.wait<Object?>([
        worker.onConsole.first,
        worker.evaluate('''() => {
          console.log('hello from worker');
        }'''),
      ]);
      expect((messages[0] as ConsoleMessage).text(), 'hello from worker');
    });

    test('should report errors', () async {
      final errorPromise = page().onPageError.first;
      await page().evaluate('''() => new Worker(URL.createObjectURL(new Blob([`
        setTimeout(() => {
          // Do a console.log just to check that we do not confuse it with an error.
          console.log('hey');
          throw new Error('this is my error');
        })
      `], { type: 'application/javascript' })))''');
      final errorLog = await errorPromise;
      expect(errorLog.message, contains('this is my error'));
    });

    test('should clear upon navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      final workerCreatedPromise = page().waitForWorker();
      await page().evaluate(
          "() => new Worker(URL.createObjectURL(new Blob(['console.log(1)'], { type: 'application/javascript' })))");
      final worker = await workerCreatedPromise;
      expect(page().workers().length, 1);
      var destroyed = false;
      unawaited(worker.onClose.first.then((_) => destroyed = true));
      await page().goto('${t.server.PREFIX}/one-style.html');
      expect(destroyed, true);
      expect(page().workers().length, 0);
    });

    test(
      'should clear upon cross-process navigation',
      () async {
        await page().goto(t.server.EMPTY_PAGE);
        final workerCreatedPromise = page().waitForWorker();
        await page().evaluate(
            "() => new Worker(URL.createObjectURL(new Blob(['console.log(1)'], { type: 'application/javascript' })))");
        final worker = await workerCreatedPromise;
        expect(page().workers().length, 1);
        var destroyed = false;
        unawaited(worker.onClose.first.then((_) => destroyed = true));
        await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
        expect(destroyed, true);
        expect(page().workers().length, 0);
      },
    );

    test(
      'should attribute network activity for worker inside iframe to the iframe',
      () async {
        await page().goto('${t.server.PREFIX}/empty.html');
        final results = await Future.wait<Object?>([
          page().waitForWorker(),
          attachFrame(
              page(), 'frame1', '${t.server.PREFIX}/worker/worker.html'),
        ]);
        final worker = results[0] as Worker;
        final frame = results[1] as Frame;
        final url = '${t.server.PREFIX}/one-style.css';
        final requests = await Future.wait<Object?>([
          page().waitForRequest(url: url),
          _evaluateWith(
              worker,
              'url => fetch(url).then(response => response.text()).then(console.log)',
              url),
        ]);
        final request = requests[0] as Request;
        expect(request.url(), url);
        expect(request.frame(), frame);
      },
    );

    test(
      'should report network activity',
      () async {
        final results = await Future.wait<Object?>([
          page().waitForWorker(),
          page().goto('${t.server.PREFIX}/worker/worker.html'),
        ]);
        final worker = results[0] as Worker;
        final url = '${t.server.PREFIX}/one-style.css';
        final requestPromise = page().waitForRequest(url: url);
        final responsePromise = page().waitForResponse(url: url);
        await _evaluateWith(
            worker,
            'url => fetch(url).then(response => response.text()).then(console.log)',
            url);
        final request = await requestPromise;
        final response = await responsePromise;
        expect(request.url(), url);
        expect(response.request(), request);
        expect(response.ok(), true);
        expect(await response.text(),
            File(t.server.asset('one-style.css')).readAsStringSync());
      },
    );

    test(
      'should report network activity on worker creation',
      () async {
        await page().goto(t.server.EMPTY_PAGE);
        final url = '${t.server.PREFIX}/one-style.css';
        final requestPromise = page().waitForRequest(url: url);
        final responsePromise = page().waitForResponse(url: url);
        await page()
            .evaluate('''url => new Worker(URL.createObjectURL(new Blob([`
        fetch("\${url}").then(response => response.text()).then(console.log);
      `], { type: 'application/javascript' })))''', arg: url);
        final request = await requestPromise;
        final response = await responsePromise;
        expect(request.url(), url);
        expect(response.request(), request);
        expect(response.ok(), true);
      },
    );

    // https://github.com/microsoft/playwright/issues/33107
    // https://github.com/microsoft/playwright/issues/35678
    test(
      'should report worker script as network request',
      () async {
        await page().goto(t.server.EMPTY_PAGE);
        final results = await Future.wait<Object?>([
          page()
              .waitForRequest(predicate: (r) => r.url().contains('worker.js')),
          page()
              .onRequestFinished
              .firstWhere((r) => r.url().contains('worker.js')),
          page().evaluate(
              "() => { window.w = new Worker('/worker/worker.js'); }"),
        ]);
        final request1 = results[0] as Request;
        final request2 = results[1] as Request;
        expect(request1.url(), '${t.server.PREFIX}/worker/worker.js');
        expect(request1, request2);
        final response = await request1.response();
        final text = await response!.text();
        expect(text, contains("console.log('hello from the worker');"));
      },
    );

    // https://github.com/microsoft/playwright/issues/35678
    test('should report worker script as network request after redirect',
        () async {
      await page().goto(t.server.EMPTY_PAGE);
      t.server.setRedirect('/worker.js', '/worker2.js');
      t.server.setRoute('/worker2.js', (req, res) async {
        res.headers.set('Content-Type', 'text/javascript');
        res.write("console.log('hello from the worker');");
        await res.close();
      });
      final results = await Future.wait<Object?>([
        page().waitForRequest(predicate: (r) => r.url().contains('worker.js')),
        page().waitForConsoleMessage(
            predicate: (msg) => msg.text().contains('hello from the worker')),
        page().evaluate("() => { window.w = new Worker('/worker.js'); }"),
      ]);
      final request = results[0] as Request;
      expect(request.url(), '${t.server.PREFIX}/worker.js');
      final redirect = request.redirectedTo();
      expect(redirect, isNotNull);
      expect(redirect!.url(), '${t.server.PREFIX}/worker2.js');
      final response = await redirect.response();
      final text = await response!.text();
      expect(text, contains("console.log('hello from the worker');"));
    },
        skip: t.isChromium
            ? 'fixme no upstream: Chromium does not report the redirect '
                'because it is not plumbed to the worker target'
            : null);

    // https://github.com/microsoft/playwright/issues/15550
    test('should dispatch console messages when page has workers', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await Future.wait<Object?>([
        page().waitForWorker(),
        page().evaluate(
            "() => new Worker(URL.createObjectURL(new Blob(['const x = 1;'], { type: 'application/javascript' })))"),
      ]);
      final results = await Future.wait<Object?>([
        page().waitForConsoleMessage(),
        page().evaluate("() => console.log('foo')"),
      ]);
      expect((results[0] as ConsoleMessage).text(), 'foo');
    });

    test('should report and intercept network from nested worker', () async {
      await page().route('**/simple.json', (route) async {
        const json = {'foo': 'not bar'};
        await route.fulfill(json: json);
      });

      await page().goto(t.server.EMPTY_PAGE);
      final url = '${t.server.PREFIX}/simple.json';
      final workers = <Worker>[];
      final messages = <String>[];

      final subs = [
        page().onWorker.listen(workers.add),
        page().onConsole.listen((msg) => messages.add(msg.text())),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });

      await page().evaluate('''url => new Worker(URL.createObjectURL(new Blob([`
        fetch("\${url}").then(response => response.text()).then(t => console.log(t.trim()));
      `], { type: 'application/javascript' })))''', arg: url);
      await expectPoll(() async => workers.length, 1);

      await _evaluateWith(
          workers[0],
          '''url => { new Worker(URL.createObjectURL(new Blob([`
        fetch("\${url}").then(response => response.text()).then(t => console.log(t.trim()));
      `], { type: 'application/javascript' }))); }''',
          url);

      await expectPoll(() async => workers.length, 2);

      await expectPoll(
          () async => messages, ['{"foo":"not bar"}', '{"foo":"not bar"}']);
    },
        skip: t.isWebKit
            ? 'fixme no upstream: '
                'https://github.com/microsoft/playwright/issues/27376'
            : t.isChromium
                ? 'BUG: o porte roda o Chrome completo com --headless em vez '
                    'do chrome-headless-shell; ele pede /favicon.ico e o '
                    '"Failed to load resource" do 404 chega ao onConsole '
                    '(os dois workers aninhados ja funcionam)'
                : null);

    // https://github.com/microsoft/playwright/issues/31747
    test(
      'should support extra http headers',
      () async {
        await page().setExtraHTTPHeaders({'foo': 'bar'});
        final results = await Future.wait<Object?>([
          page().waitForWorker(),
          t.server.waitForRequest('/worker/worker.js'),
          page().goto('${t.server.PREFIX}/worker/worker.html'),
        ]);
        final worker = results[0] as Worker;
        final request1 = results[1] as SpecRequest;
        final results2 = await Future.wait<Object?>([
          t.server.waitForRequest('/one-style.css'),
          _evaluateWith(
              worker, 'url => fetch(url)', '${t.server.PREFIX}/one-style.css'),
        ]);
        final request2 = results2[0] as SpecRequest;
        expect(request1.headers.value('foo'), 'bar');
        expect(request2.headers.value('foo'), 'bar');
      },
    );

    test('should support offline', () async {
      final results = await Future.wait<Object?>([
        page().waitForWorker(),
        page().waitForConsoleMessage(
            predicate: (msg) => msg.text().contains('hello from the worker')),
        page().goto('${t.server.PREFIX}/worker/worker.html'),
      ]);
      final worker = results[0] as Worker;
      await page().context().setOffline(true);
      await expectPoll(() => worker.evaluate('() => navigator.onLine'), false);
      expect(
          await worker
              .evaluate("() => fetch('/one-style.css').catch(e => 'error')"),
          'error');
      await page().context().setOffline(false);
      await expectPoll(() => worker.evaluate('() => navigator.onLine'), true);
    },
        skip: t.isWebKit
            ? 'fixme no upstream: flaky on all platforms'
            : t.isFirefox
                ? 'fixme no upstream: does not plumb setOffline into '
                    'WorkerNavigator::OnLine'
                : null);

    // https://github.com/microsoft/playwright/issues/39948
    test(
      'should resolve worker script allHeaders in main frame',
      () async {
        final results = await Future.wait<Object?>([
          page().onRequestFinished.firstWhere((request) =>
              request.url() == '${t.server.PREFIX}/worker/worker.js'),
          page().goto('${t.server.PREFIX}/worker/worker.html'),
        ]);
        final request = results[0] as Request;
        final response = await request.response();
        final requestHeaders = await request.allHeaders();
        expect(requestHeaders['host'], allOf(isNotNull, isNotEmpty));
        final responseHeaders = await response!.allHeaders();
        expect(responseHeaders['content-type'], allOf(isNotNull, isNotEmpty));
      },
    );

    // https://github.com/microsoft/playwright/issues/39948
    test(
      'should resolve worker script allHeaders in iframe',
      () async {
        final results = await Future.wait<Object?>([
          page().onRequestFinished.firstWhere((request) =>
              request.url() == '${t.server.PREFIX}/worker/worker.js'),
          attachFrame(
              page(), 'frame1', '${t.server.PREFIX}/worker/worker.html'),
        ]);
        final request = results[0] as Request;
        final response = await request.response();
        final requestHeaders = await request.allHeaders();
        expect(requestHeaders['host'], allOf(isNotNull, isNotEmpty));
        final responseHeaders = await response!.allHeaders();
        expect(responseHeaders['content-type'], allOf(isNotNull, isNotEmpty));
      },
    );

    // https://github.com/microsoft/playwright/issues/39948
    test(
        'should resolve worker script allHeaders in nested worker inside iframe',
        () async {
      final url = '${t.server.PREFIX}/worker/worker.js';
      final results = await Future.wait<Object?>([
        page().waitForWorker(),
        page().onRequestFinished.firstWhere((request) => request.url() == url),
        attachFrame(page(), 'frame1', '${t.server.PREFIX}/worker/worker.html'),
      ]);
      final worker = results[0] as Worker;

      final results2 = await Future.wait<Object?>([
        page().onRequestFinished.firstWhere((request) => request.url() == url),
        _evaluateWith(worker, 'url => { self.w = new Worker(url); }', url),
      ]);
      final request = results2[0] as Request;

      final response = await request.response();
      final headers = await response!.allHeaders();
      expect(headers['content-type'], allOf(isNotNull, isNotEmpty));
    },
        skip: t.isWebKit
            ? 'fixme no upstream: cannot evaluate in nested worker'
            : t.isFirefox
                ? 'fixme no upstream: nested worker script request is not '
                    'reported at all'
                : null);
  });
}
