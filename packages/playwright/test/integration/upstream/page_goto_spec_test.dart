// Porte de tests/page/page-goto.spec.ts.
//
// `page.url()` e sincrono, como no upstream. O que o upstream le de
// `page.on(...)` aqui vem dos streams `onRequest`/`onResponse`/...
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpResponse;

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O `expectedSSLError` de tests/config/utils.ts.
RegExp _expectedSSLError(PageSpecs t) {
  if (t.isChromium) {
    return RegExp(r'net::(ERR_CERT_AUTHORITY_INVALID|ERR_CERT_INVALID)');
  }
  if (t.isWebKit) {
    if (t.isMac) return RegExp('The certificate for this server is invalid');
    if (t.isWindows) {
      return RegExp('SSL peer certificate or SSH remote key was not OK');
    }
    return RegExp('Unacceptable TLS certificate|Operation was cancelled');
  }
  return RegExp('SSL_ERROR_UNKNOWN');
}

void main() {
  pageSpecs('page-goto.spec.ts', (t) {
    Page page() => t.page;

    void htmlRoute(String path, String body,
        {Duration? delay, List<String>? log, String? name}) {
      t.server.setRoute(path, (req, res) async {
        if (name != null) log?.add('started $name');
        if (delay != null) await Future<void>.delayed(delay);
        res.headers.set('content-type', 'text/html');
        res.write(body);
        await res.close();
        if (name != null) log?.add('finished $name');
      });
    }

    /// Os eventos de rede da pagina na ordem em que chegam, como os
    /// `page.on('request' | 'requestfailed' | 'requestfinished' | 'response')`
    /// dos testes de Cross-Origin-Opener-Policy.
    ({List<String> events, Set<Request> requests}) recordNetwork() {
      final events = <String>[];
      final requests = <Request>{};
      final subs = [
        page().onRequest.listen((r) {
          events.add('request');
          requests.add(r);
        }),
        page().onRequestFailed.listen((r) {
          events.add('requestfailed');
          requests.add(r);
        }),
        page().onRequestFinished.listen((r) {
          events.add('requestfinished');
          requests.add(r);
        }),
        page().onResponse.listen((r) {
          events.add('response');
          requests.add(r.request());
        }),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });
      return (events: events, requests: requests);
    }

    void coopRoute() => t.server.setRoute('/empty.html', (req, res) async {
          res.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
          res.headers.set('content-type', 'text/html');
          // Note: without 'onload', Firefox sometimes does not fire the load
          // event over the protocol. The reason is unclear.
          res.write('''
            <div>Hello there!</div>
            <script>window.onload = () => console.log('onload')</script>
          ''');
          await res.close();
        });

    test('should work @smoke', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);
    });

    test('should work with file URL', () async {
      final fileurl = Uri.file(t.server.asset('empty.html')).toString();
      await page().goto(fileurl);
      expect((page().url()).toLowerCase(), fileurl.toLowerCase());
      expect(page().frames().length, 1);
    });

    test('should navigate from file URL to about:blank', () async {
      await page().goto(Uri.file(t.server.asset('empty.html')).toString());
      await page().goto('about:blank');
    });

    test('should work with file URL with subframes', () async {
      final fileurl =
          Uri.file(t.server.asset('frames/two-frames.html')).toString();
      await page().goto(fileurl);
      expect((page().url()).toLowerCase(), fileurl.toLowerCase());
      expect(page().frames().length, 3);
    });

    test('should use http for no protocol', () async {
      await page().goto(t.server.EMPTY_PAGE.substring('http://'.length));
      expect(page().url(), t.server.EMPTY_PAGE);
    });

    test('should work cross-process', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);

      final url = '${t.server.CROSS_PROCESS_PREFIX}/empty.html';
      Frame? requestFrame;
      final sub = page().onRequest.listen((r) {
        if (r.url() == url) requestFrame = r.frame();
      });
      addTearDown(sub.cancel);
      final response = (await page().goto(url))!;
      expect(page().url(), url);
      expect(response.frame(), page().mainFrame());
      expect(requestFrame, page().mainFrame());
      expect(response.url(), url);
    });

    test('should work with cross-process that fails before committing',
        () async {
      t.server.setRoute('/empty.html', (req, res) async {
        final socket = await res.detachSocket(writeHeaders: false);
        socket.destroy();
      });
      final response1 =
          (await page().goto('${t.server.CROSS_PROCESS_PREFIX}/title.html'))!;
      await response1.finished();
      final error = await errorOf(page().goto(t.server.EMPTY_PAGE));
      expect(error, isA<Exception>());
    });

    test('should work with Cross-Origin-Opener-Policy', () async {
      coopRoute();
      final recorded = recordNetwork();
      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(page().url(), t.server.EMPTY_PAGE);
      await response.finished();
      await expectPoll(() async => List.of(recorded.events),
          ['request', 'response', 'requestfinished']);
      expect(recorded.requests.length, 1);
      expect(response.request().failure(), isNull);
    });

    test('should work with Cross-Origin-Opener-Policy and interception',
        () async {
      coopRoute();
      final recorded = recordNetwork();
      await page().route('**/*', (route) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await route.continue_();
      });
      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(page().url(), t.server.EMPTY_PAGE);
      await response.finished();
      await expectPoll(() async => List.of(recorded.events),
          ['request', 'response', 'requestfinished']);
      expect(recorded.requests.length, 1);
      expect(response.request().failure(), isNull);
    });

    test('should work with Cross-Origin-Opener-Policy after redirect',
        () async {
      t.server.setRedirect('/redirect', '/empty.html');
      coopRoute();
      final recorded = recordNetwork();
      final response = (await page().goto('${t.server.PREFIX}/redirect'))!;
      expect(page().url(), t.server.EMPTY_PAGE);
      await response.finished();
      await expectPoll(() async => List.of(recorded.events), [
        'request',
        'response',
        'requestfinished',
        'request',
        'response',
        'requestfinished'
      ]);
      expect(recorded.requests.length, 2);
      expect(response.request().failure(), isNull);
      final firstRequest = response.request().redirectedFrom();
      expect(firstRequest, isNotNull);
      expect(firstRequest!.url(), '${t.server.PREFIX}/redirect');
    });

    test('should capture iframe navigation request', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);

      Frame? requestFrame;
      final sub = page().onRequest.listen((r) {
        if (r.url() == '${t.server.PREFIX}/frames/frame.html') {
          requestFrame = r.frame();
        }
      });
      addTearDown(sub.cancel);
      final response =
          (await page().goto('${t.server.PREFIX}/frames/one-frame.html'))!;
      expect(page().url(), '${t.server.PREFIX}/frames/one-frame.html');
      expect(response.frame(), page().mainFrame());
      expect(response.url(), '${t.server.PREFIX}/frames/one-frame.html');

      expect(page().frames().length, 2);
      expect(requestFrame, page().frames()[1]);
    });

    test('should capture cross-process iframe navigation request', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);

      Frame? requestFrame;
      final sub = page().onRequest.listen((r) {
        if (r.url() == '${t.server.CROSS_PROCESS_PREFIX}/frames/frame.html') {
          requestFrame = r.frame();
        }
      });
      addTearDown(sub.cancel);
      final response = (await page()
          .goto('${t.server.CROSS_PROCESS_PREFIX}/frames/one-frame.html'))!;
      expect(page().url(),
          '${t.server.CROSS_PROCESS_PREFIX}/frames/one-frame.html');
      expect(response.frame(), page().mainFrame());
      expect(response.url(),
          '${t.server.CROSS_PROCESS_PREFIX}/frames/one-frame.html');

      expect(page().frames().length, 2);
      expect(requestFrame, page().frames()[1]);
    });

    test('should work with anchor navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);
      await page().goto('${t.server.EMPTY_PAGE}#foo');
      expect(page().url(), '${t.server.EMPTY_PAGE}#foo');
      await page().goto('${t.server.EMPTY_PAGE}#bar');
      expect(page().url(), '${t.server.EMPTY_PAGE}#bar');
    });

    test('should work with redirects', () async {
      t.server.setRedirect('/redirect/1.html', '/redirect/2.html');
      t.server.setRedirect('/redirect/2.html', '/empty.html');
      final response =
          (await page().goto('${t.server.PREFIX}/redirect/1.html'))!;
      expect(response.status(), 200);
      expect(page().url(), t.server.EMPTY_PAGE);
    });

    test('should navigate to about:blank', () async {
      final response = await page().goto('about:blank');
      expect(response, isNull);
    });

    test('should return response when page changes its URL after load',
        () async {
      final response =
          (await page().goto('${t.server.PREFIX}/historyapi.html'))!;
      expect(response.status(), 200);
    });

    void frame204() => t.server.setRoute('/frames/frame.html', (req, res) {
          res.statusCode = 204;
          return res.close();
        });

    test('should work with subframes return 204', () async {
      frame204();
      await page().goto('${t.server.PREFIX}/frames/one-frame.html');
    });

    test('should work with subframes return 204 with domcontentloaded',
        () async {
      frame204();
      await page().goto('${t.server.PREFIX}/frames/one-frame.html',
          waitUntil: WaitUntilState.domcontentloaded);
    });

    test('should fail when server returns 204', () async {
      t.server.setRoute('/empty.html', (req, res) {
        res.statusCode = 204;
        return res.close();
      });
      final error = await errorOf(page().goto(t.server.EMPTY_PAGE));
      if (t.isChromium) {
        expect('$error', contains('net::ERR_ABORTED'));
      } else if (t.isWebKit) {
        expect('$error', contains('Aborted: 204 No Content'));
      } else {
        expect('$error', contains('NS_BINDING_ABORTED'));
      }
    },
        skip: t.isWebKit && t.isLinux
            ? 'fixme: Regressed in playwright-browsers#1297'
            : null);

    test('should navigate to empty page with domcontentloaded', () async {
      final response = (await page().goto(t.server.EMPTY_PAGE,
          waitUntil: WaitUntilState.domcontentloaded))!;
      expect(response.status(), 200);
    });

    test('should work when page calls history API in beforeunload', () async {
      await page().goto(t.server.EMPTY_PAGE);
      await page().evaluate('''() => {
        window.addEventListener('beforeunload', () => history.replaceState(null, 'initial', window.location.href), false);
      }''');
      final response = (await page().goto('${t.server.PREFIX}/grid.html'))!;
      expect(response.status(), 200);
    });

    test('should fail when navigating to bad url', () async {
      final error = await errorOf(page().goto('asdfasdf'));
      if (t.isChromium || t.isWebKit) {
        expect('$error', contains('Cannot navigate to invalid URL'));
      } else {
        expect('$error', contains('Invalid url'));
      }
    });

    test('should fail when navigating to bad SSL', () async {
      // Make sure that network events do not emit 'undefined'.
      // @see https://crbug.com/750469
      final subs = [
        page().onRequest.listen((request) => expect(request, isNotNull)),
        page()
            .onRequestFinished
            .listen((request) => expect(request, isNotNull)),
        page().onRequestFailed.listen((request) => expect(request, isNotNull)),
      ];
      addTearDown(() => Future.wait(subs.map((s) => s.cancel())));
      final error = await errorOf(page().goto(t.httpsServer.EMPTY_PAGE));
      expect('$error', matches(_expectedSSLError(t)));
    });
    test('should fail when navigating to bad SSL after redirects', () async {
      t.server.setRedirect('/redirect/1.html', '/redirect/2.html');
      t.server.setRedirect('/redirect/2.html', '/empty.html');
      final error =
          await errorOf(page().goto('${t.httpsServer.PREFIX}/redirect/1.html'));
      expect('$error', matches(_expectedSSLError(t)));
    });
    test(
        'should not crash when navigating to bad SSL after a cross origin navigation',
        () async {
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      await page()
          .goto(t.httpsServer.EMPTY_PAGE)
          .catchError((Object _) => null);
    });

    test('should fail when main resources failed to load', () async {
      final error =
          await errorOf(page().goto('http://localhost:44123/non-existing-url'));
      if (t.isChromium) {
        expect('$error', contains('net::ERR_CONNECTION_REFUSED'));
      } else if (t.isWebKit && t.isWindows) {
        expect('$error', contains('Could not connect to server'));
      } else if (t.isWebKit) {
        expect('$error', contains('Could not connect'));
      } else {
        expect('$error', contains('NS_ERROR_CONNECTION_REFUSED'));
      }
    });

    test('should fail when exceeding maximum navigation timeout', () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html',
          timeout: const Duration(milliseconds: 1)));
      expect('$error', contains('Timeout 1ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });
    test('should fail when exceeding default maximum navigation timeout',
        () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      page()
          .context()
          .setDefaultNavigationTimeout(const Duration(milliseconds: 2));
      page().setDefaultNavigationTimeout(const Duration(milliseconds: 1));
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      expect('$error', contains('Timeout 1ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });
    test('should fail when exceeding browser context navigation timeout',
        () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      page()
          .context()
          .setDefaultNavigationTimeout(const Duration(milliseconds: 2));
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      expect('$error', contains('Timeout 2ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });
    test('should fail when exceeding default maximum timeout', () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      page().context().setDefaultNavigationTimeout(null);
      page().context().setDefaultTimeout(const Duration(milliseconds: 2));
      page().setDefaultTimeout(const Duration(milliseconds: 1));
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      expect('$error', contains('Timeout 1ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });
    test('should fail when exceeding browser context timeout', () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      page().context().setDefaultNavigationTimeout(null);
      page().context().setDefaultTimeout(const Duration(milliseconds: 2));
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      expect('$error', contains('Timeout 2ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });
    test('should prioritize default navigation timeout over default timeout',
        () async {
      t.server.setRoute('/empty.html', (req, res) => Completer<void>().future);
      page().setDefaultTimeout(Duration.zero);
      page().setDefaultNavigationTimeout(const Duration(milliseconds: 1));
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      expect('$error', contains('Timeout 1ms exceeded.'));
      expect('$error', contains('${t.server.PREFIX}/empty.html'));
      expect(error, isA<TimeoutException>());
    });

    test('should disable timeout when its set to 0', () async {
      var loaded = false;
      final sub = page().onLoad.listen((_) => loaded = true);
      addTearDown(sub.cancel);
      await page().goto('${t.server.PREFIX}/grid.html',
          timeout: Duration.zero, waitUntil: WaitUntilState.load);
      // O evento chega pelo stream, uma volta de microtarefa depois.
      await expectPoll(() async => loaded, true);
    });

    test('should fail when replaced by another navigation', () async {
      Future<Response?>? anotherPromise;
      t.server.setRoute('/empty.html', (req, res) {
        anotherPromise = page().goto('${t.server.PREFIX}/one-style.html');
        // Hang request to empty.html.
        return Completer<void>().future;
      });
      final error = await errorOf(page().goto('${t.server.PREFIX}/empty.html'));
      await anotherPromise;
      if (t.isChromium) {
        expect('$error', contains('net::ERR_ABORTED'));
      } else if (t.isWebKit) {
        expect(
            '$error',
            contains('Navigation to "${t.server.PREFIX}/empty.html" is '
                'interrupted by another navigation to '
                '"${t.server.PREFIX}/one-style.html"'));
      } else {
        // Firefox might yield either NS_BINDING_ABORTED or 'navigation
        // interrupted by another one'.
        expect(
            '$error'.contains('Navigation to "${t.server.PREFIX}/empty.html" '
                    'is interrupted by another navigation to '
                    '"${t.server.PREFIX}/one-style.html"') ||
                '$error'.contains('NS_BINDING_ABORTED'),
            isTrue,
            reason: '$error');
      }
    });

    test('js redirect overrides url bar navigation ', () async {
      htmlRoute('/a', '''
        <body>
          <script>
            setTimeout(() => {
              window.location.pathname = '/c';
            }, 1000);
          </script>
        </body>
      ''');
      final events = <String>[];
      htmlRoute('/b', 'BBB',
          delay: const Duration(seconds: 2), log: events, name: 'b');
      htmlRoute('/c', 'CCC',
          delay: const Duration(seconds: 2), log: events, name: 'c');
      await page().goto('${t.server.PREFIX}/a');
      final error = await page()
          .goto('${t.server.PREFIX}/b')
          .then<Object?>((_) => null, onError: (Object e) => e);
      final expectEvents = t.isChromium
          ? ['started b', 'finished b']
          : ['started b', 'started c', 'finished b', 'finished c'];
      await expectPoll(() async => List.of(events), expectEvents,
          timeout: const Duration(seconds: 10));
      if (t.isChromium) {
        expect(error, isNull);
        await expectPoll(() async => page().url(), '${t.server.PREFIX}/b');
      } else if (t.isWebKit) {
        expect(
            '$error',
            contains('Navigation to "${t.server.PREFIX}/b" is interrupted by '
                'another navigation to "${t.server.PREFIX}/c"'));
        await expectPoll(() async => page().url(), '${t.server.PREFIX}/c');
      } else {
        expect('$error', contains('NS_BINDING_ABORTED'));
        await expectPoll(() async => page().url(), '${t.server.PREFIX}/c');
      }
    });

    test(
        'should succeed on url bar navigation when there is pending navigation',
        () async {
      htmlRoute('/a', '''
      <body>
        <script>
          setTimeout(() => {
            window.location.pathname = '/c';
          }, 10);
        </script>
      </body>
    ''');
      final events = <String>[];
      htmlRoute('/b', 'BBB',
          delay: const Duration(seconds: 2), log: events, name: 'b');
      htmlRoute('/c', 'CCC',
          delay: const Duration(seconds: 2), log: events, name: 'c');
      await page().goto('${t.server.PREFIX}/a');
      await page().waitForTimeout(const Duration(seconds: 1));
      final error = await page()
          .goto('${t.server.PREFIX}/b')
          .then<Object?>((_) => null, onError: (Object e) => e);
      await expectPoll(() async => List.of(events),
          ['started c', 'started b', 'finished c', 'finished b']);
      expect(error, isNull);
      expect(page().url(), '${t.server.PREFIX}/b');
    });

    test('should work when navigating to valid url', () async {
      final response = (await page().goto(t.server.EMPTY_PAGE))!;
      expect(response.ok(), isTrue);
    });

    test('should work when navigating to data url', () async {
      final response = await page().goto('data:text/html,hello');
      expect(response, isNull);
    });

    test('should work when navigating to 404', () async {
      final response = (await page().goto('${t.server.PREFIX}/not-found'))!;
      expect(response.ok(), isFalse);
      expect(response.status(), 404);
    });

    test('should return last response in redirect chain', () async {
      t.server.setRedirect('/redirect/1.html', '/redirect/2.html');
      t.server.setRedirect('/redirect/2.html', '/redirect/3.html');
      t.server.setRedirect('/redirect/3.html', t.server.EMPTY_PAGE);
      final response =
          (await page().goto('${t.server.PREFIX}/redirect/1.html'))!;
      expect(response.ok(), isTrue);
      expect(response.url(), t.server.EMPTY_PAGE);
    });

    test('should navigate to dataURL and not fire dataURL requests', () async {
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      const dataURL = 'data:text/html,<div>yo</div>';
      final response = await page().goto(dataURL);
      expect(response, isNull);
      expect(requests.length, 0);
    });

    test('should navigate to URL with hash and fire requests without hash',
        () async {
      final requests = <Request>[];
      final sub = page().onRequest.listen(requests.add);
      addTearDown(sub.cancel);
      final response = (await page().goto('${t.server.EMPTY_PAGE}#hash'))!;
      expect(response.status(), 200);
      expect(response.url(), t.server.EMPTY_PAGE);
      expect(requests.length, 1);
      expect(requests[0].url(), t.server.EMPTY_PAGE);
    });

    test('should work with self requesting page', () async {
      final response =
          (await page().goto('${t.server.PREFIX}/self-request.html'))!;
      expect(response.status(), 200);
      expect(response.url(), contains('self-request.html'));
    });

    test('should fail when navigating and show the url at the error message',
        () async {
      final url = '${t.httpsServer.PREFIX}/redirect/1.html';
      final error = await errorOf(page().goto(url));
      expect('$error', contains(url));
    });
    test('should be able to navigate to a page controlled by service worker',
        () async {
      await page().goto('${t.server.PREFIX}/serviceworkers/fetch/sw.html');
      await page().evaluate("() => window['activationPromise']");
      await page().goto('${t.server.PREFIX}/serviceworkers/fetch/sw.html');
    });

    Future<void> refererCase(String referer, {bool noReferrer = false}) async {
      final requests = await Future.wait<Object?>([
        t.server.waitForRequest('/grid.html'),
        t.server.waitForRequest('/digits/1.png'),
        page().goto('${t.server.PREFIX}/grid.html', referer: referer),
      ]);
      final request1 = requests[0] as SpecRequest;
      final request2 = requests[1] as SpecRequest;
      expect(request1.headers.value('referer'), referer);
      expect(request2.headers.value('referer'),
          noReferrer ? isNull : '${t.server.PREFIX}/grid.html');
      expect(page().url(), '${t.server.PREFIX}/grid.html');
    }

    test('should send referer', () => refererCase('http://google.com/'));
    test('should send referer of cross-origin URL',
        () => refererCase('https://microsoft.com/xbox/'));

    test(
        'should reject referer option when setExtraHTTPHeaders provides referer',
        () async {
      await page().setExtraHTTPHeaders({'referer': 'http://microsoft.com/'});
      final error = await errorOf(page()
          .goto('${t.server.PREFIX}/grid.html', referer: 'http://google.com/'));
      expect('$error',
          contains('"referer" is already specified as extra HTTP header'));
      expect('$error', contains('${t.server.PREFIX}/grid.html'));
    });

    test('should override referrer-policy', () async {
      t.server.setRoute('/grid.html', (req, res) {
        res.headers.set('Referrer-Policy', 'no-referrer');
        return t.server.serveFile(req.raw);
      });
      await refererCase('http://microsoft.com/', noReferrer: true);
    });

    test('should fail when canceled by another navigation', () async {
      t.server
          .setRoute('/one-style.html', (req, res) => Completer<void>().future);
      final failed = errorOf(page().goto('${t.server.PREFIX}/one-style.html'));
      await t.server.waitForRequest('/one-style.html');
      await page().goto('${t.server.PREFIX}/empty.html');
      expect('${await failed}', isNotEmpty);
    });

    test('should work with lazy loading iframes', () async {
      await page().goto('${t.server.PREFIX}/frames/lazy-frame.html');
      expect(page().frames().length, 2);
    },
        skip: t.isWebKit
            ? 'fixme(porte): no WebKit o iframe lazy nao aparece em page.frames()'
            : null);

    test('should report raw buffer for main resource', () async {
      t.server.setRoute('/empty.html', (req, res) async {
        res.statusCode = 200;
        res.add(utf8.encode('Ü (lowercase ü)'));
        await res.close();
      });
      final response = (await page().goto('${t.server.PREFIX}/empty.html'))!;
      final body = await response.body();
      expect(utf8.decode(body), 'Ü (lowercase ü)');
    },
        // it.fail do upstream: o Chromium (e o WebKit no Windows) manda o
        // recurso principal como texto.
        skip: t.isChromium || (t.isWebKit && t.isWindows)
            ? 'upstream it.fail: Chromium sends main resource as text'
            : null);

    test('should not throw unhandled rejections on invalid url', () async {
      final e =
          await errorOf(page().goto('https://www.youtube Panel Title.com/'));
      expect('$e', contains('Panel Title'));
    });

    test('should not crash when RTCPeerConnection is used', () async {
      t.server.setRoute('/rtc.html', (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('''
          <!DOCTYPE html>
          <html>
            <body>
              <script>
                window.RTCPeerConnection && new window.RTCPeerConnection({
                  iceServers: []
                });
              </script>
            </body>
          </html>
        ''');
        await res.close();
      });
      await page().goto('${t.server.PREFIX}/rtc.html');
      await page().evaluate('''() => {
        // RTCPeerConnection is not present on WebKit Linux
        window.RTCPeerConnection && new window.RTCPeerConnection({
          iceServers: []
        });
      }''');
    });

    test('should properly wait for load', () async {
      t.server.setRoute('/slow.js', (req, res) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        res.headers.set('Content-Type', 'application/javascript');
        res.write(
            "window.results.push('slow module');export const foo = 'slow';");
        await res.close();
      });
      await page().goto('${t.server.PREFIX}/load-event/load-event.html');
      expect(await page().evaluate('window.results'), [
        'script tag after after module',
        'slow module',
        'module',
        'DOMContentLoaded',
        'load'
      ]);
    });

    test('should not resolve goto upon window.stop()', () async {
      final response = Completer<HttpResponse>();
      t.server.setRoute('/module.js', (req, res) {
        res.headers.set('Content-Type', 'text/javascript');
        response.complete(res);
        return Completer<void>().future;
      });
      var done = false;
      unawaited(page()
          .goto('${t.server.PREFIX}/window-stop.html')
          .then((_) => done = true)
          .catchError((Object _) => false));
      await t.server.waitForRequest('/module.js');
      expect(done, isFalse);
      // give it some time to erroneously resolve
      await page().waitForTimeout(const Duration(seconds: 1));
      await (await response.future).close();
      // give it more time to erroneously resolve
      await page().waitForTimeout(const Duration(seconds: 1));
      expect(done, isFalse);
    },
        skip: t.isFirefox
            ? 'upstream fixme: load/domcontentloaded events are flaky'
            : null);

    test('should return from goto if new navigation is started', () async {
      t.server.setRoute('/slow.js', (req, res) => Completer<void>().future);
      var finished = false;
      final navigation = page()
          .goto('${t.server.PREFIX}/load-event/load-event.html')
          .then((r) {
        finished = true;
        return r;
      });
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(finished, isFalse);
      await page().goto(t.server.EMPTY_PAGE);
      expect((await navigation)!.status(), 200);
    });

    test('should return when navigation is committed if commit is specified',
        () async {
      t.server.setRoute('/script.js', (req, res) => Completer<void>().future);
      t.server.setRoute('/empty.html', (req, res) async {
        res.headers.set('content-type', 'text/html');
        res.write('<title>Hello</title><script src="script.js"></script>');
        await res.close();
      });
      final response = (await page()
          .goto(t.server.EMPTY_PAGE, waitUntil: WaitUntilState.commit))!;
      expect(response.status(), 200);
      expect(await page().title(), 'Hello');
    });

    test('should wait for load when iframe attaches and detaches', () async {
      htmlRoute('/empty.html', '''
      <body>
        <script>
          const iframe = document.createElement('iframe');
          iframe.src = './iframe.html';
          document.body.appendChild(iframe);
          setTimeout(() => iframe.remove(), 1000);
        </script>
      </body>
    ''');
      htmlRoute('/iframe.html', '<link rel="stylesheet" href="./style2.css">');
      t.server.setRoute('/style2.css', (req, res) => Completer<void>().future);
      final frameDetached = page().onFrameDetached.first;
      final done =
          page().goto(t.server.EMPTY_PAGE, waitUntil: WaitUntilState.load);
      await frameDetached;
      await done;
      expect(await page().mainFrame().querySelector('iframe'), isNull);
    });

    test('should return url with basic auth info', () async {
      final url = 'http://admin:admin@localhost:${t.server.port}/empty.html';
      await page().goto(url);
      expect(page().url(), url);
    }, skip: 'fixme(porte): page.url() devolve a URL sem as credenciais');
  });
}
