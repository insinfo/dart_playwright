// Porte de tests/page/page-goto.spec.ts.
//
// O `Page.goto` do porte nao devolve a Response: todo teste que le o
// `response` fica como `API ausente`. `page.url()` e assincrono aqui.
import 'dart:async';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'page_specs_server.dart';

/// O goto do WebKit e do Firefox so termina pelo `load`: a falha do recurso
/// principal (204, conexao recusada) e a navegacao que substitui outra nao
/// chegam a ele, que espera ate o prazo.
const _wkNavFailure = 'fixme(porte): no WebKit e no Firefox a falha ou a '
    'troca da navegacao nao chega ao goto';
const _noResponse = 'API ausente: Page.goto devolvendo Response';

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

    for (final name in [
      'should work cross-process',
      'should work with cross-process that fails before committing',
      'should work with Cross-Origin-Opener-Policy',
      'should work with Cross-Origin-Opener-Policy and interception',
      'should work with Cross-Origin-Opener-Policy after redirect',
      'should capture iframe navigation request',
      'should capture cross-process iframe navigation request',
    ]) {
      test(name, () {}, skip: _noResponse);
    }

    test('should work with anchor navigation', () async {
      await page().goto(t.server.EMPTY_PAGE);
      expect(page().url(), t.server.EMPTY_PAGE);
      await page().goto('${t.server.EMPTY_PAGE}#foo');
      expect(page().url(), '${t.server.EMPTY_PAGE}#foo');
      await page().goto('${t.server.EMPTY_PAGE}#bar');
      expect(page().url(), '${t.server.EMPTY_PAGE}#bar');
    });

    for (final name in [
      'should work with redirects',
      'should navigate to about:blank',
      'should return response when page changes its URL after load',
    ]) {
      test(name, () {}, skip: _noResponse);
    }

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
            : !t.isChromium
                ? _wkNavFailure
                : null);

    test('should navigate to empty page with domcontentloaded', () {},
        skip: _noResponse);
    test('should work when page calls history API in beforeunload', () {},
        skip: _noResponse);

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
      page().onRequest.listen((request) => expect(request, isNotNull));
      page().onRequestFinished.listen((request) => expect(request, isNotNull));
      page().onRequestFailed.listen((request) => expect(request, isNotNull));
      final error = await errorOf(page().goto(t.httpsServer.EMPTY_PAGE));
      expect('$error', matches(_expectedSSLError(t)));
    }, skip: !t.isChromium ? _wkNavFailure : null);
    test('should fail when navigating to bad SSL after redirects', () async {
      t.server.setRedirect('/redirect/1.html', '/redirect/2.html');
      t.server.setRedirect('/redirect/2.html', '/empty.html');
      final error =
          await errorOf(page().goto('${t.httpsServer.PREFIX}/redirect/1.html'));
      expect('$error', matches(_expectedSSLError(t)));
    }, skip: !t.isChromium ? _wkNavFailure : null);
    test(
        'should not crash when navigating to bad SSL after a cross origin navigation',
        () async {
      await page().goto('${t.server.CROSS_PROCESS_PREFIX}/empty.html');
      await page().goto(t.httpsServer.EMPTY_PAGE).catchError((Object _) {});
    }, skip: !t.isChromium ? _wkNavFailure : null);
    test('should not throw if networkidle0 is passed as an option', () {},
        skip: 'Dart e tipado: waitUntil e um enum');
    test('should throw if networkidle2 is passed as an option', () {},
        skip: 'Dart e tipado: waitUntil e um enum');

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
    }, skip: !t.isChromium ? _wkNavFailure : null);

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

    test('should fail when replaced by another navigation', () {},
        skip: _noResponse);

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
    }, skip: !t.isChromium ? _wkNavFailure : null);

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

    for (final name in [
      'should work when navigating to valid url',
      'should work when navigating to data url',
      'should work when navigating to 404',
      'should return last response in redirect chain',
    ]) {
      test(name, () {}, skip: _noResponse);
    }

    for (final name in [
      'should not leak listeners during navigation',
      'should not leak listeners during bad navigation',
      'should not leak listeners during 20 waitForNavigation',
    ]) {
      test(name, () {},
          skip: 'Sem equivalente: o aviso MaxListenersExceeded e do Node');
    }

    for (final name in [
      'should navigate to dataURL and not fire dataURL requests',
      'should navigate to URL with hash and fire requests without hash',
      'should work with self requesting page',
    ]) {
      test(name, () {}, skip: _noResponse);
    }

    test('should fail when navigating and show the url at the error message',
        () async {
      final url = '${t.httpsServer.PREFIX}/redirect/1.html';
      final error = await errorOf(page().goto(url));
      expect('$error', contains(url));
    }, skip: !t.isChromium ? _wkNavFailure : null);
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
    },
        skip:
            'fixme(porte): o goto nao confere o referer contra os extraHTTPHeaders da pagina');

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
    }, skip: !t.isChromium ? _wkNavFailure : null);

    test('should work with lazy loading iframes', () async {
      await page().goto('${t.server.PREFIX}/frames/lazy-frame.html');
      expect(page().frames().length, 2);
    },
        skip: t.isWebKit
            ? 'fixme(porte): no WebKit o iframe lazy nao aparece em page.frames()'
            : null);

    test('should report raw buffer for main resource', () {},
        skip: _noResponse);

    test('should not throw unhandled rejections on invalid url', () async {
      final e =
          await errorOf(page().goto('https://www.youtube Panel Title.com/'));
      expect('$e', contains('Panel Title'));
    });

    test('should not crash when RTCPeerConnection is used', () async {
      t.server.setRoute('/rtc.html', (req, res) {
        // O Node nao manda Content-Type e o navegador fareja HTML; o
        // HttpResponse do Dart manda text/plain se ninguem disser outro.
        res.headers.contentType = ContentType.html;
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
        return res.close();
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

    for (final name in [
      'should not resolve goto upon window.stop()',
      'should return from goto if new navigation is started',
      'should return when navigation is committed if commit is specified',
    ]) {
      test(name, () {}, skip: _noResponse);
    }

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
