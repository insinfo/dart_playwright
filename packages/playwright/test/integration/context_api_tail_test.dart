import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

/// Parity coverage for the tail of the context-level API: Browser,
/// BrowserContext, BrowserType, Request/Response/Route, Worker,
/// APIRequest/APIRequestContext/APIResponse and Selectors, on the three
/// engines.
///
/// The server lives in this file so the routes it needs do not grow the
/// shared one.
void main() {
  group('Cauda da API de contexto', () {
    late Playwright playwright;
    late _Server server;

    setUpAll(() async {
      server = await _Server.start();
      playwright = await Playwright.create();
      // Process-wide, so it is registered once for every engine below.
      await playwright.selectors.register('tagdart', '''({
        query(root, selector) { return root.querySelector(selector); },
        queryAll(root, selector) { return Array.from(root.querySelectorAll(selector)); }
      })''');
    });

    tearDownAll(() async {
      await server.stop();
    });

    test('selectors.register valida o nome e recusa repeticao', () async {
      await expectLater(
          playwright.selectors.register('tagdart', '({})'), throwsA(anything));
      await expectLater(
          playwright.selectors.register('css', '({})'), throwsA(anything));
      await expectLater(
          playwright.selectors.register('bad name', '({})'), throwsA(anything));
    });

    test('APIRequest autonomo guarda cookies e devolve storageState', () async {
      final request =
          await playwright.request.newContext(baseURL: server.url('/'));
      final set = await request.get('/set-cookie?name=sid&value=abc');
      expect(set.status(), 200);
      final echoed = await request.get('/echo-headers');
      expect((echoed.json() as Map)['cookie'], 'sid=abc');
      final state = await request.storageState();
      expect((state['cookies'] as List).single['name'], 'sid');
      await request.dispose();

      final restored = await playwright.request
          .newContext(baseURL: server.url('/'), storageState: state);
      final again = await restored.get('/echo-headers');
      expect((again.json() as Map)['cookie'], 'sid=abc');
      await restored.dispose(reason: 'fim do teste');
      await expectLater(restored.get('/empty'),
          throwsA(predicate((e) => '$e'.contains('fim do teste'))));
    });

    test('APIRequest: failOnStatusCode, maxRedirects, multipart e timing',
        () async {
      final request = await playwright.request.newContext();
      await expectLater(
          request.get(server.url('/status/404'), failOnStatusCode: true),
          throwsA(predicate((e) => '$e'.contains('404'))));
      final redirect =
          await request.get(server.url('/redirect'), maxRedirects: 0);
      expect(redirect.status(), 302);
      final followed = await request.get(server.url('/redirect'));
      expect(followed.url(), server.url('/empty'));
      final multipart =
          await request.post(server.url('/echo-body'), multipart: {
        'campo': 'valor',
        'arquivo': (
          name: 'a.txt',
          mimeType: 'text/plain',
          buffer: utf8.encode('conteudo'),
        ),
      });
      final body = multipart.text();
      expect(body, contains('name="campo"'));
      expect(body, contains('filename="a.txt"'));
      expect(body, contains('conteudo'));
      expect(multipart.timing().responseEnd, greaterThanOrEqualTo(0));
      final addr = await multipart.serverAddr();
      expect(addr?.port, server.port);
      expect(await multipart.securityDetails(), isNull);
      await multipart.dispose();
      expect(() => multipart.body(), throwsA(anything));
      await request.dispose();
    });

    test('APIRequest manda credenciais depois do 401', () async {
      final request = await playwright.request.newContext(httpCredentials: (
        username: 'user',
        password: 'pass',
        origin: null,
        send: null,
      ));
      final response = await request.get(server.url('/auth'));
      expect(response.status(), 200);
      expect(response.text(), 'autenticado');
      await request.dispose();
    });

    for (final browserName in ['chromium', 'firefox', 'webkit']) {
      group('[$browserName]', () {
        late Browser browser;
        var browserLaunched = false;
        late BrowserContext context;
        late Page page;
        late Directory tmp;

        BrowserType type() => switch (browserName) {
              'chromium' => playwright.chromium,
              'firefox' => playwright.firefox,
              _ => playwright.webkit,
            };

        setUpAll(() async {
          browser = await type().launch(headless: true);
          browserLaunched = true;
        });

        setUp(() async {
          tmp = await Directory.systemTemp.createTemp('ctx-api-tail');
          context = await browser.newContext();
          page = await context.newPage();
        });

        tearDown(() async {
          await context.close();
          try {
            await tmp.delete(recursive: true);
          } catch (_) {}
        });

        tearDownAll(() async {
          if (browserLaunched) await browser.close();
        });

        // ------------------------------------------------------- Browser

        test('browser.newPage cria um contexto que fecha com a pagina',
            () async {
          final created = browser.onContext.first;
          final owned = await browser.newPage();
          final ownedContext = owned.context();
          expect(await created, same(ownedContext));
          expect(browser.contexts(), contains(ownedContext));
          await expectLater(ownedContext.newPage(),
              throwsA(predicate((e) => '$e'.contains('browser.newContext'))));
          final closed = ownedContext.onClose.first;
          await owned.close();
          await closed.timeout(const Duration(seconds: 10));
          expect(browser.contexts(), isNot(contains(ownedContext)));
        });

        test('browserType, version, executablePath e context.browser',
            () async {
          expect(browser.browserType().name, browserName);
          expect(await browser.version(), isNotEmpty);
          expect(File(browser.browserType().executablePath()).existsSync(),
              isTrue);
          expect(context.browser(), same(browser));
          expect(context.backgroundPages(), isEmpty);
        });

        test('startTracing/stopTracing so no Chromium', () async {
          if (browserName != 'chromium') {
            await expectLater(
                browser.startTracing(),
                throwsA(predicate(
                    (e) => '$e'.contains('only available in Chromium'))));
            return;
          }
          final path = '${tmp.path}/trace.json';
          await browser.startTracing(page: page, path: path);
          await page.goto(server.url('/empty'));
          final bytes = await browser.stopTracing();
          final decoded = jsonDecode(utf8.decode(bytes)) as Map;
          expect(decoded['traceEvents'], isA<List>());
          expect(File(path).lengthSync(), bytes.length);
        });

        test('newCDPSession so no Chromium', () async {
          if (browserName != 'chromium') {
            await expectLater(
                context.newCDPSession(page),
                throwsA(predicate(
                    (e) => '$e'.contains('only available in Chromium'))));
            await expectLater(
                browser.newBrowserCDPSession(), throwsA(anything));
            return;
          }
          final session = await context.newCDPSession(page);
          final result = await session.send('Runtime.evaluate',
              {'expression': '6 * 7', 'returnByValue': true});
          expect((result['result'] as Map)['value'], 42);
          await session.detach();
          // The driver's own session is untouched by the user's detaching.
          expect(await page.evaluate('() => 1 + 1'), 2);
          final browserSession = await browser.newBrowserCDPSession();
          final version = await browserSession.send('Browser.getVersion');
          expect(version['product'], isNotEmpty);
          await browserSession.detach();
        });

        // ------------------------------------------------ emulation

        test('setOffline corta e devolve a rede', () async {
          await page.goto(server.url('/empty'));
          await context.setOffline(true);
          final failed = await page.evaluate('''async () => {
            try { await fetch('${server.url('/json')}'); return 'ok'; }
            catch (e) { return 'falhou'; }
          }''');
          expect(failed, 'falhou');
          await context.setOffline(false);
          final ok = await page.evaluate(
              '''async () => (await fetch('${server.url('/json')}')).status''');
          expect(ok, 200);
        });

        test('setExtraHTTPHeaders vale para as paginas existentes', () async {
          await context.setExtraHTTPHeaders({'x-contexto': 'sim'});
          await page.goto(server.url('/echo-headers'));
          final headers = jsonDecode(await page
              .evaluate('() => document.body.textContent') as String) as Map;
          expect(headers['x-contexto'], 'sim');
        });

        test('grantPermissions por origem e clearPermissions', () async {
          await page.goto(server.url('/empty'));
          Future<String> state() async => await page.evaluate('''async () =>
              (await navigator.permissions.query({name: 'geolocation'})).state''')
              as String;
          expect(await state(), isNot('granted'));
          await context
              .grantPermissions(['geolocation'], origin: server.url('/'));
          expect(await state(), 'granted');
          await context.clearPermissions();
          expect(await state(), isNot('granted'));
        },
            // tests/library/permissions.spec.ts: it.fixme(browserName ===
            // 'webkit' && isWindows, 'Permissions API is disabled on Windows
            // WebKit'). There navigator.permissions.query throws
            // "NotSupportedError: Permissions::query does not support this
            // API".
            skip: browserName == 'webkit' && Platform.isWindows
                ? 'upstream fixme: Permissions API is disabled on Windows '
                    'WebKit'
                : null);

        test('setGeolocation muda o que navigator.geolocation reporta',
            () async {
          await context.grantPermissions(['geolocation']);
          await page.goto(server.url('/empty'));
          await context
              .setGeolocation((latitude: 10, longitude: 20, accuracy: 0));
          final coords = await page.evaluate('''() => new Promise((ok, ko) =>
              navigator.geolocation.getCurrentPosition(
                  p => ok({lat: p.coords.latitude, lng: p.coords.longitude}),
                  e => ko(e.message)))''') as Map;
          expect(coords['lat'], 10);
          expect(coords['lng'], 20);
          expect(
              () => context
                  .setGeolocation((latitude: 200, longitude: 0, accuracy: 0)),
              throwsA(anything));
        });

        test('setHTTPCredentials responde ao desafio basic', () async {
          await context.setHTTPCredentials(
              (username: 'user', password: 'pass', origin: null));
          final fresh = await context.newPage();
          await fresh.goto(server.url('/auth'));
          expect(await fresh.evaluate('() => document.body.textContent'),
              'autenticado');
        });

        test('setDefaultNavigationTimeout vale para goto', () async {
          context
              .setDefaultNavigationTimeout(const Duration(milliseconds: 500));
          final watch = Stopwatch()..start();
          await expectLater(page.goto(server.url('/slow')), throwsA(anything));
          expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
          context.setDefaultNavigationTimeout(null);
        });

        // ------------------------------------------------------ cookies

        test('cookies(urls) filtra e clearCookies aceita filtros', () async {
          await context.addCookies([
            {'name': 'a', 'value': '1', 'url': server.url('/')},
            {'name': 'b', 'value': '2', 'url': server.url('/')},
            {'name': 'c', 'value': '3', 'domain': 'example.com', 'path': '/'},
          ]);
          final local = await context.cookies([server.url('/')]);
          expect(local.map((c) => c['name']).toSet(), {'a', 'b'});
          await context.clearCookies(name: 'a');
          final left = (await context.cookies()).map((c) => c['name']).toSet();
          expect(left, {'b', 'c'});
          await context.clearCookies(domain: RegExp('example'));
          expect(
              (await context.cookies()).map((c) => c['name']).toSet(), {'b'});
          await context.clearCookies();
          expect(await context.cookies(), isEmpty);
        });

        // ------------------------------------------------ storage state

        test('storageState com IndexedDB faz ida e volta por arquivo',
            () async {
          await page.goto(server.url('/empty'));
          await page.evaluate('''async () => {
            localStorage.setItem('chave', 'valor');
            await new Promise((ok, ko) => {
              const open = indexedDB.open('banco', 1);
              open.onupgradeneeded = () => open.result.createObjectStore('loja', { keyPath: 'id' });
              open.onsuccess = () => {
                const tx = open.result.transaction('loja', 'readwrite');
                tx.objectStore('loja').put({ id: 1, quando: new Date(0), nome: 'um' });
                tx.oncomplete = () => { open.result.close(); ok(); };
                tx.onerror = () => ko(tx.error);
              };
              open.onerror = () => ko(open.error);
            });
          }''');
          await context.addCookies([
            {'name': 'sessao', 'value': 'x', 'url': server.url('/')},
          ]);
          // Close the page: the origin must still be collected.
          await page.close();
          final path = '${tmp.path}/state.json';
          final state = await context.storageState(path: path, indexedDB: true);
          final origin = (state['origins'] as List).single as Map;
          expect(
              origin['origin'], server.url('/').replaceAll(RegExp(r'/$'), ''));
          expect((origin['localStorage'] as List).single['value'], 'valor');
          expect((origin['indexedDB'] as List).single['name'], 'banco');
          expect(File(path).existsSync(), isTrue);

          final restored = await browser.newContext(storageState: path);
          try {
            expect((await restored.cookies()).single['name'], 'sessao');
            final other = await restored.newPage();
            await other.goto(server.url('/empty'));
            expect(await other.evaluate('() => localStorage.getItem("chave")'),
                'valor');
            final record =
                await other.evaluate('''() => new Promise((ok, ko) => {
              const open = indexedDB.open('banco');
              open.onsuccess = () => {
                const get = open.result.transaction('loja').objectStore('loja').get(1);
                get.onsuccess = () => ok({ nome: get.result.nome, data: get.result.quando instanceof Date });
                get.onerror = () => ko(get.error);
              };
              open.onerror = () => ko(open.error);
            })''') as Map;
            expect(record['nome'], 'um');
            expect(record['data'], isTrue);
          } finally {
            await restored.close();
          }
        });

        test('setStorageState substitui o estado do contexto', () async {
          await page.goto(server.url('/empty'));
          await page.evaluate('() => localStorage.setItem("velho", "1")');
          await context.setStorageState({
            'cookies': [
              {
                'name': 'novo',
                'value': '1',
                'domain': '127.0.0.1',
                'path': '/',
                'expires': -1,
                'httpOnly': false,
                'secure': false,
                'sameSite': 'Lax',
              }
            ],
            'origins': [
              {
                'origin': server.url('/').replaceAll(RegExp(r'/$'), ''),
                'localStorage': [
                  {'name': 'novo', 'value': '2'}
                ],
              }
            ],
          });
          expect((await context.cookies()).single['name'], 'novo');
          final fresh = await context.newPage();
          await fresh.goto(server.url('/empty'));
          expect(await fresh.evaluate('() => localStorage.getItem("velho")'),
              isNull);
          expect(
              await fresh.evaluate('() => localStorage.getItem("novo")'), '2');
        });

        // ---------------------------------------------- request/response

        test('Request.frame, Response.frame, httpVersion e existingResponse',
            () async {
          final requestFuture =
              page.waitForRequest(predicate: (r) => r.url().endsWith('/empty'));
          await page.goto(server.url('/empty'));
          final request = await requestFuture;
          expect(request.frame(), page.mainFrame());
          final response = request.existingResponse();
          expect(response, isNotNull);
          expect(response!.frame(), page.mainFrame());
          expect(await response.httpVersion(), 'HTTP/1.1');
          expect(request.serviceWorker(), isNull);
        });

        // ---------------------------------------------------------- route

        test('route.fallback com overrides chega ao servidor', () async {
          await context.route('**/echo-headers', (route) {
            route.continue_();
          });
          await page.route('**/echo-headers', (route) async {
            final headers = await route.request().allHeaders();
            await route.fallback(headers: {...headers, 'x-fallback': 'sim'});
          });
          await page.route('**/echo-headers', (route) async {
            await route.fallback(url: server.url('/echo-headers?mudou=1'));
          });
          await page.goto(server.url('/echo-headers'));
          final headers = jsonDecode(await page
              .evaluate('() => document.body.textContent') as String) as Map;
          expect(headers['x-fallback'], 'sim');
          expect(headers['x-query'], 'mudou=1');
        });

        test('route.fetch e fulfill(response:) remendam a resposta', () async {
          await page.route('**/json', (route) async {
            final response = await route.fetch();
            final body = response.json() as Map;
            body['remendado'] = true;
            await route.fulfill(response: response, json: body);
          });
          await page.goto(server.url('/empty'));
          final result = await page.evaluate(
                  '''async () => (await fetch('${server.url('/json')}')).json()''')
              as Map;
          expect(result['ok'], isTrue);
          expect(result['remendado'], isTrue);
        });

        test('route.fulfill(path:) serve um arquivo', () async {
          final file = File('${tmp.path}/pagina.html')
            ..writeAsStringSync('<title>do arquivo</title>');
          await page.route('**/arquivo', (route) {
            route.fulfill(path: file.path);
          });
          await page.goto(server.url('/arquivo'));
          expect(await page.title(), 'do arquivo');
        });

        test('route(times:) atende so as primeiras vezes', () async {
          var calls = 0;
          await context.route('**/json', (route) {
            calls++;
            route.fulfill(json: {'interceptado': true});
          }, times: 1);
          await page.goto(server.url('/empty'));
          Future<Map> get() async => await page.evaluate(
                  '''async () => (await fetch('${server.url('/json')}')).json()''')
              as Map;
          expect((await get())['interceptado'], isTrue);
          expect((await get())['ok'], isTrue);
          expect(calls, 1);
        });

        test('unrouteAll(behavior: wait) espera o handler em curso', () async {
          final started = Completer<void>();
          var finished = false;
          await context.route('**/json', (route) async {
            started.complete();
            await Future<void>.delayed(const Duration(milliseconds: 300));
            finished = true;
            await route.continue_();
          });
          await page.goto(server.url('/empty'));
          final fetching = page.evaluate(
              '''async () => (await fetch('${server.url('/json')}')).status''');
          await started.future;
          await context.unrouteAll(behavior: 'wait');
          expect(finished, isTrue);
          expect(await fetching, 200);
        });

        // ---------------------------------------------------- routeFromHAR

        /// A HAR written by hand, so the replay is tested apart from the
        /// recorder.
        String writeHar(String name) {
          Map<String, dynamic> entry(
                  String path,
                  int status,
                  List<Map<String, String>> headers,
                  Map<String, String> content) =>
              {
                'request': {
                  'method': 'GET',
                  'url': server.url(path),
                  'headers': <Object>[],
                },
                'response': {
                  'status': status,
                  'headers': headers,
                  'content': content,
                },
              };
          final har = '${tmp.path}/$name';
          File(har).writeAsStringSync(jsonEncode({
            'log': {
              'version': '1.2',
              'entries': [
                entry('/har-page', 200, [
                  {'name': 'Content-Type', 'value': 'text/html'}
                ], {
                  'text': '<title>original</title>'
                }),
                entry('/har-redirect', 302, [
                  {'name': 'Location', 'value': '/har-page'}
                ], {
                  'text': ''
                }),
                entry('/har-data', 200, [
                  {'name': 'Content-Type', 'value': 'application/json'}
                ], {
                  'text': base64Encode(utf8.encode('{"do":"har"}')),
                  'encoding': 'base64',
                }),
              ],
            }
          }));
          return har;
        }

        test('routeFromHAR reproduz um HAR', () async {
          final har = writeHar('replay.har');
          server.harPageBody = '<title>mudou</title>';
          try {
            await context.routeFromHAR(har, url: RegExp('har-'));
            await page.goto(server.url('/har-page'));
            expect(await page.title(), 'original');
            // A redirected navigation serves the final document. Only
            // Chromium also moves the document URL: Firefox skips
            // interception after a fulfilled redirect and WebKit does not
            // follow one, so there the content arrives under the asked URL.
            await page.goto(server.url('/har-redirect'));
            expect(
                await page.url(),
                server.url(
                    browserName == 'chromium' ? '/har-page' : '/har-redirect'));
            expect(await page.title(), 'original');
            final data = await page.evaluate(
                '''async () => (await fetch('${server.url('/har-data')}')).json()''');
            expect(data, {'do': 'har'});
          } finally {
            server.harPageBody = null;
          }
        });

        test('routeFromHAR aborta ou deixa passar o que nao esta no HAR',
            () async {
          final har = writeHar('notfound.har');
          await page.goto(server.url('/empty'));
          await context.routeFromHAR(har, url: '**/json');
          final aborted = await page.evaluate('''async () => {
            try { await fetch('${server.url('/json')}'); return 'passou'; }
            catch (e) { return 'abortado'; }
          }''');
          expect(aborted, 'abortado');
          await context.unrouteAll();
          await context.routeFromHAR(har, url: '**/json', notFound: 'fallback');
          final passed = await page.evaluate(
              '''async () => (await fetch('${server.url('/json')}')).status''');
          expect(passed, 200);
        });

        test('routeFromHAR(update: true) grava ao fechar', () async {
          final har = '${tmp.path}/atualizado.har';
          final updating = await browser.newContext();
          await updating.routeFromHAR(har, update: true);
          final p = await updating.newPage();
          await p.goto(server.url('/har-page'));
          await updating.close();
          final document = jsonDecode(File(har).readAsStringSync()) as Map;
          final urls = [
            for (final entry in (document['log'] as Map)['entries'] as List)
              ((entry as Map)['request'] as Map)['url']
          ];
          expect(urls, contains(server.url('/har-page')));
        });

        // -------------------------------------------- service workers

        test('serviceWorkers e evento serviceworker', () async {
          if (browserName != 'chromium') {
            await page.goto(server.url('/sw.html'));
            await page.evaluate('() => window.registered');
            expect(context.serviceWorkers(), isEmpty);
            return;
          }
          final workerFuture = context.waitForServiceWorker(
              timeout: const Duration(seconds: 15));
          await page.goto(server.url('/sw.html'));
          final worker = await workerFuture;
          expect(worker.url(), server.url('/sw.js'));
          expect(context.serviceWorkers(), contains(worker));
          expect(await worker.evaluate('() => self.__marca'), 'service worker');
        });

        test('newContext(serviceWorkers: block) impede o registro', () async {
          final blocked = await browser.newContext(serviceWorkers: 'block');
          try {
            final p = await blocked.newPage();
            await p.goto(server.url('/sw.html'));
            final registered = await p.evaluate('() => window.registered');
            expect(registered, 'nada');
            expect(blocked.serviceWorkers(), isEmpty);
          } finally {
            await blocked.close();
          }
        });

        // ------------------------------------------------------- events

        test('onWebError, onPageLoad, onPageClose e onFrameNavigated',
            () async {
          final errors = <WebError>[];
          final loads = <Page>[];
          final navigations = <Frame>[];
          final subs = [
            context.onWebError.listen(errors.add),
            context.onPageLoad.listen(loads.add),
            context.onFrameNavigated.listen(navigations.add),
          ];
          addTearDown(() async {
            for (final sub in subs) {
              await sub.cancel();
            }
          });
          await page.goto(server.url('/empty'));
          await page.evaluate(
              '() => setTimeout(() => { throw new Error("boom") }, 0)');
          await _until(() => errors.isNotEmpty);
          expect(errors.first.error().message, contains('boom'));
          expect(errors.first.page(), page);
          expect(loads, contains(page));
          expect(
              navigations.map((f) => f.url()), contains(server.url('/empty')));
          final closing = context.onPageClose.first;
          await page.close();
          expect(await closing, page);
        });

        test('worker.onConsole recebe o console do worker', () async {
          final workerFuture = page.waitForWorker();
          await page.goto(server.url('/worker.html'));
          final worker = await workerFuture;
          final message = worker.onConsole.first;
          await worker.evaluate('() => console.log("do worker")');
          expect((await message.timeout(const Duration(seconds: 10))).text(),
              'do worker');
        });

        test('selectors.register funciona num locator', () async {
          await page.goto(server.url('/empty'));
          await page.evaluate(
              '() => document.body.innerHTML = "<section><b>um</b><b>dois</b></section>"');
          expect(await page.locator('tagdart=b').count(), 2);
          expect(
              await page
                  .locator('tagdart=section >> tagdart=b')
                  .last
                  .textContent(),
              'dois');
        });

        test('page.routeFromHAR reproduz um HAR so naquela pagina', () async {
          final har = writeHar('page.har');
          server.harPageBody = '<title>mudou</title>';
          try {
            await page.routeFromHAR(har, url: '**/har-page');
            await page.goto(server.url('/har-page'));
            expect(await page.title(), 'original');
            final other = await context.newPage();
            await other.goto(server.url('/har-page'));
            expect(await other.title(), 'mudou');
          } finally {
            server.harPageBody = null;
          }
        });

        test('waitForRequest e waitForResponse casam a URL', () async {
          await page.goto(server.url('/empty'));
          final request = page.waitForRequest(url: '**/json');
          final response = page.waitForResponse(url: RegExp(r'/json$'));
          await page.evaluate('''() => {
            fetch('${server.url('/echo-headers')}');
            fetch('${server.url('/json')}');
          }''');
          expect((await request).url(), server.url('/json'));
          expect((await response).url(), server.url('/json'));
        });

        test('close(runBeforeUnload:) roda o beforeunload; close() nao',
            () async {
          await page.goto(server.url('/beforeunload'));
          // A beforeunload handler only counts after a user gesture.
          await page.click('body');
          final dialog = page.onDialog.first;
          final closed = page.onClose.first;
          await page.close(runBeforeUnload: true);
          final shown = await dialog.timeout(const Duration(seconds: 10));
          expect(shown.type, 'beforeunload');
          await shown.accept();
          await closed.timeout(const Duration(seconds: 10));
          expect(page.isClosed(), isTrue);

          final other = await context.newPage();
          await other.goto(server.url('/beforeunload'));
          await other.click('body');
          var dialogs = 0;
          final sub = other.onDialog.listen((d) {
            dialogs++;
            d.dismiss();
          });
          await other.close(reason: 'sem perguntar');
          await sub.cancel();
          expect(other.isClosed(), isTrue);
          expect(dialogs, 0);
        });

        test('context.request herda baseURL e cabecalhos do contexto',
            () async {
          final ctx = await browser.newContext(
              baseURL: server.url('/'),
              extraHTTPHeaders: {'x-do-contexto': '1'});
          try {
            final response = await ctx.request.get('/echo-headers');
            expect((response.json() as Map)['x-do-contexto'], '1');
            final state = await ctx.request.storageState();
            expect(state, contains('cookies'));
          } finally {
            await ctx.close();
          }
        });
      });
    }
  });
}

Future<void> _until(bool Function() condition,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('condition not met after $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class _Server {
  final HttpServer _server;
  final int port;

  /// When set, `/har-page` serves this instead of the original document.
  String? harPageBody;

  _Server._(this._server) : port = _server.port;

  static Future<_Server> start() async {
    final http = await HttpServer.bind('127.0.0.1', 0);
    final server = _Server._(http);
    http.listen(server._handle);
    return server;
  }

  String url(String path) => 'http://127.0.0.1:$port$path';

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    void html(String body) {
      response.headers.contentType = ContentType.html;
      response.write(body);
    }

    try {
      switch (request.uri.path) {
        case '/empty':
          html('<html><body>vazio</body></html>');
        case '/json':
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode({'ok': true}));
        case '/echo-headers':
          final headers = <String, String>{};
          request.headers.forEach((name, values) {
            headers[name] = values.join(', ');
          });
          if (request.uri.query.isNotEmpty) {
            headers['x-query'] = request.uri.query;
          }
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode(headers));
        case '/echo-body':
          response.headers.contentType = ContentType.text;
          response.add(await request
              .fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk)));
        case '/set-cookie':
          final q = request.uri.queryParameters;
          response.headers
              .add('set-cookie', '${q['name']}=${q['value']}; Path=/');
          response.write('ok');
        case '/redirect':
          response.statusCode = 302;
          response.headers.set('location', '/empty');
        case '/auth':
          final auth = request.headers.value('authorization');
          final expected = 'Basic ${base64Encode(utf8.encode('user:pass'))}';
          if (auth != expected) {
            response.statusCode = 401;
            response.headers.set('www-authenticate', 'Basic realm="teste"');
            response.write('negado');
          } else {
            html('autenticado');
          }
        case '/slow':
          await Future<void>.delayed(const Duration(seconds: 10));
          html('lento');
        case '/beforeunload':
          html('<body style="height: 100vh">sair?<script>'
              'window.addEventListener("beforeunload", e => {'
              ' e.preventDefault(); e.returnValue = ""; });'
              '</script></body>');
        case '/har-page':
          html(harPageBody ?? '<title>original</title>');
        case '/sw.html':
          html('''<script>
            window.registered = navigator.serviceWorker
              .register('/sw.js')
              .then(r => r ? 'registrado' : 'nada', e => 'erro: ' + e.message);
          </script>''');
        case '/sw.js':
          response.headers.contentType =
              ContentType('application', 'javascript');
          response.write("self.__marca = 'service worker';");
        case '/worker.html':
          html("<script>window.w = new Worker('/worker.js');</script>");
        case '/worker.js':
          response.headers.contentType =
              ContentType('application', 'javascript');
          response.write('self.onmessage = () => {};');
        default:
          final status =
              RegExp(r'^/status/(\d+)$').firstMatch(request.uri.path);
          if (status != null) {
            response.statusCode = int.parse(status.group(1)!);
            response.write('status ${status.group(1)}');
          } else {
            response.statusCode = 404;
          }
      }
    } catch (_) {
      // A client that went away mid-response is no failure of the server.
    }
    try {
      await response.close();
    } catch (_) {}
  }
}
