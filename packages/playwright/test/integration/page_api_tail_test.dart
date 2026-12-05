import 'dart:convert';
import 'dart:io';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

/// Parity coverage for the tail of the Page/Frame/ElementHandle/JSHandle
/// surface: the selector-based conveniences, `addScriptTag`/`addStyleTag`,
/// `emulateMedia`, default timeouts, the recorded console/errors/requests,
/// locator handlers, web storage and the `page()` back references of
/// Dialog, Download and ConsoleMessage.
///
/// The server is local to this file on purpose: it needs a handful of
/// routes nobody else does, and `test_server.dart` is shared.
void main() {
  group('Cauda da API de Page, Frame e handles', () {
    late Playwright playwright;
    late HttpServer server;
    late String base;

    setUpAll(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) {
        final response = request.response;
        switch (request.uri.path) {
          case '/script.js':
            response.headers.contentType =
                ContentType('application', 'javascript');
            response.write('window.__fromUrl = 42;');
          case '/style.css':
            response.headers.contentType = ContentType('text', 'css');
            response.write('body { margin-left: 13px; }');
          case '/download':
            response.headers
                .set('Content-Disposition', 'attachment; filename="a.txt"');
            response.headers.contentType =
                ContentType('application', 'octet-stream');
            response.write('conteudo baixado');
          case '/logs':
            response.headers.contentType = ContentType.html;
            response.write('<script>console.log("na carga");</script>'
                '<p>logs</p>');
          default:
            response.headers.contentType = ContentType.html;
            response.write('<html><body><p>vazio</p></body></html>');
        }
        response.close();
      });
      playwright = await Playwright.create();
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    for (final browserName in ['chromium', 'firefox', 'webkit']) {
      group('[$browserName]', () {
        late Browser browser;
        var browserLaunched = false;
        late BrowserContext context;
        late Page page;

        Future<Browser> launch() {
          switch (browserName) {
            case 'chromium':
              return playwright.chromium.launch(headless: true);
            case 'firefox':
              return playwright.firefox.launch(headless: true);
            default:
              return playwright.webkit.launch(headless: true);
          }
        }

        setUpAll(() async {
          browser = await launch();
          browserLaunched = true;
        });

        setUp(() async {
          context = await browser.newContext();
          page = await context.newPage();
        });

        tearDown(() async {
          await context.close();
        });

        tearDownAll(() async {
          if (browserLaunched) await browser.close();
        });

        const form = '''
          <div id="d" title="dica">Ola <b>mundo</b></div>
          <input id="i" value="abc">
          <input id="c" type="checkbox">
          <select id="s"><option value="a">A</option><option value="b">B</option></select>
          <button id="btn" onclick="window.__clicked = (window.__clicked || 0) + 1">ok</button>
          <button id="off" disabled>off</button>
          <ul><li>um</li><li>dois</li></ul>
        ''';

        // ------------------------------------------- selector conveniences

        test('Deve ler estado por seletor direto na pagina', () async {
          await page.setContent(form);
          expect(await page.textContent('#d'), 'Ola mundo');
          expect(await page.innerText('#d'), 'Ola mundo');
          expect(await page.innerHTML('#d'), 'Ola <b>mundo</b>');
          expect(await page.inputValue('#i'), 'abc');
          expect(await page.getAttribute('#d', 'title'), 'dica');
          expect(await page.isVisible('#d'), isTrue);
          expect(await page.isHidden('#nada'), isTrue);
          expect(await page.isEnabled('#btn'), isTrue);
          expect(await page.isDisabled('#off'), isTrue);
          expect(await page.isEditable('#i'), isTrue);
          expect(await page.isChecked('#c'), isFalse);
        });

        test('Deve agir por seletor direto na pagina', () async {
          await page.setContent(form);
          await page.check('#c');
          expect(await page.isChecked('#c'), isTrue);
          await page.setChecked('#c', false);
          expect(await page.isChecked('#c'), isFalse);
          await page.uncheck('#c');
          expect(await page.selectOption('#s', 'b'), ['b']);
          await page.fill('#i', '');
          await page.type('#i', 'xy');
          await page.press('#i', 'z');
          expect(await page.inputValue('#i'), 'xyz');
          await page.focus('#btn');
          expect(await page.evaluate('() => document.activeElement.id'), 'btn');
          await page.click('#btn');
          await page.dblclick('#btn');
          expect(await page.evaluate('() => window.__clicked'), 3);
          await page.evaluate(
              "() => document.querySelector('#d').addEventListener('custom', "
              "e => window.__detail = e.detail)");
          await page.dispatchEvent('#d', 'custom', eventInit: {'detail': 'ok'});
          // `detail` belongs to CustomEvent; a plain Event ignores it, as
          // upstream's dispatchEvent does for an unknown type.
          await page.hover('#btn');
        });

        test(r'Deve consultar com $, $$, $eval e $$eval', () async {
          await page.setContent(form);
          final element = await page.querySelector('#d');
          expect(element, isNotNull);
          expect(await element!.textContent(), 'Ola mundo');
          expect(await page.querySelector('#nada'), isNull);
          expect(await page.querySelectorAll('li'), hasLength(2));
          expect(
              await page.evalOnSelector(
                  '#d', '(el, suffix) => el.title + suffix',
                  arg: '!'),
              'dica!');
          expect(
              await page.evalOnSelectorAll(
                  'li', '(els, sep) => els.map(e => e.textContent).join(sep)',
                  arg: '+'),
              'um+dois');
        });

        test('Deve arrastar e soltar entre seletores', () async {
          await page.setContent('''
            <div id="a" style="width:50px;height:50px;background:red"></div>
            <div id="b" style="width:50px;height:50px;background:blue;margin-top:20px"></div>
            <script>
              window.__events = [];
              document.addEventListener('mousedown', e => window.__events.push('down:' + e.target.id));
              document.addEventListener('mouseup', e => window.__events.push('up:' + e.target.id));
            </script>
          ''');
          await page.dragAndDrop('#a', '#b');
          expect(
              await page.evaluate('() => window.__events'), ['down:a', 'up:b']);
        });

        // -------------------------------------------------- evaluation

        test('Deve passar arg ao evaluate e devolver handles', () async {
          await page.setContent(form);
          expect(await page.evaluate('(x) => x * 2', arg: 21), 42);
          expect(await page.evaluate('(o) => o.a + o.b', arg: {'a': 1, 'b': 2}),
              3);
          final primitive = await page.evaluateHandle('() => 7');
          expect(await primitive.jsonValue(), 7);
          expect(primitive.asElement(), isNull);

          final object =
              await page.evaluateHandle('() => ({ n: 1, inner: { m: 2 } })');
          expect(await object.jsonValue(), {
            'n': 1,
            'inner': {'m': 2}
          });
          final inner = await object.getProperty('inner');
          expect(await inner.jsonValue(), {'m': 2});
          final n = await object.getProperty('n');
          expect(await n.jsonValue(), 1);
          final doubled =
              await object.evaluateHandle('(o, k) => o.n * k', arg: 10);
          expect(await doubled.jsonValue(), 10);
          expect(await object.evaluate('(o, k) => o.n + k', arg: 5), 6);

          final body = await page.evaluateHandle('() => document.body');
          expect(body.asElement(), isNotNull);
        });

        // ---------------------------------------------- element handles

        test('Deve agir por ElementHandle com eventos confiaveis', () async {
          await page.setContent('$form<script>'
              "document.querySelector('#btn').addEventListener('click', "
              'e => window.__trusted = e.isTrusted);</script>');
          final button = (await page.querySelector('#btn'))!;
          await button.click();
          expect(await page.evaluate('() => window.__trusted'), isTrue);
          await button.dblclick();
          await button.hover();
          expect(await page.evaluate('() => window.__clicked'), 3);

          final input = (await page.querySelector('#i'))!;
          await input.fill('');
          await input.type('ab');
          await input.press('c');
          expect(await input.inputValue(), 'abc');
          await input.selectText();

          final checkbox = (await page.querySelector('#c'))!;
          await checkbox.check();
          expect(await checkbox.isChecked(), isTrue);
          await checkbox.setChecked(false);
          await checkbox.uncheck();
          expect(await checkbox.isChecked(), isFalse);

          final select = (await page.querySelector('#s'))!;
          expect(await select.selectOption('b'), ['b']);

          await input.dispatchEvent('change');
          final png = await button.screenshot();
          expect(png.length, greaterThan(0));
        });

        test('Deve consultar dentro de um ElementHandle', () async {
          await page.setContent('<ul id="l"><li>um</li><li>dois</li></ul>'
              '<li>fora</li>');
          final list = (await page.querySelector('#l'))!;
          expect(await list.querySelectorAll('li'), hasLength(2));
          final first = await list.querySelector('li');
          expect(await first!.textContent(), 'um');
          expect(await list.evalOnSelector('li', '(e) => e.textContent'), 'um');
          expect(
              await list.evalOnSelectorAll('li', '(es, n) => es.length * n',
                  arg: 10),
              20);
          await page.evaluate(
              "() => setTimeout(() => { const li = document.createElement('li');"
              " li.className = 'novo'; li.textContent = 'tres';"
              " document.querySelector('#l').appendChild(li); }, 100)");
          final late = await list.waitForSelector('.novo');
          expect(await late!.textContent(), 'tres');
        });

        test('Deve esperar estado do elemento e falhar se ele sair do DOM',
            () async {
          await page.setContent(
              '<div id="x" style="display:none">x</div><p id="gone">p</p>');
          final hidden = (await page.querySelector('#x'))!;
          final waiting = hidden.waitForElementState('visible');
          await page.evaluate(
              "() => setTimeout(() => document.querySelector('#x').style.display = 'block', 100)");
          await waiting;
          await hidden.waitForElementState('stable');

          final gone = (await page.querySelector('#gone'))!;
          await page.evaluate("() => document.querySelector('#gone').remove()");
          await gone.waitForElementState('hidden');
          await expectLater(
              gone.click(), throwsA(isA<ElementNotAttachedError>()));
        });

        // ------------------------------------------ script and style tags

        test('Deve adicionar script e estilo por conteudo e por url', () async {
          await page.goto('$base/');
          final script =
              await page.addScriptTag(content: 'window.__inline = "sim";');
          expect(await script.evaluate('(e) => e.tagName'), 'SCRIPT');
          expect(await page.evaluate('() => window.__inline'), 'sim');
          await page.addScriptTag(url: '$base/script.js');
          expect(await page.evaluate('() => window.__fromUrl'), 42);

          final style =
              await page.addStyleTag(content: 'body { padding-top: 7px; }');
          expect(await style.evaluate('(e) => e.tagName'), 'STYLE');
          expect(
              await page
                  .evaluate('() => getComputedStyle(document.body).paddingTop'),
              '7px');
          await page.addStyleTag(url: '$base/style.css');
          expect(
              await page
                  .evaluate('() => getComputedStyle(document.body).marginLeft'),
              '13px');

          await expectLater(
              page.addScriptTag(url: '$base/nao-existe.js'), throwsA(anything));
        });

        test('Deve adicionar script de arquivo com sourceURL', () async {
          final dir = await Directory.systemTemp.createTemp('pw_tail');
          addTearDown(() => dir.delete(recursive: true));
          final file = File('${dir.path}/arquivo.js');
          await file.writeAsString('window.__fromFile = "arquivo";');
          await page.setContent('<p>x</p>');
          final tag = await page.addScriptTag(path: file.path);
          expect(await page.evaluate('() => window.__fromFile'), 'arquivo');
          expect(await tag.evaluate('(e) => e.text'), contains('sourceURL='));
        });

        // ----------------------------------------------------- emulation

        test('Deve emular midia, esquema de cor e movimento reduzido',
            () async {
          await page.setContent('<p>x</p>');
          Future<bool> matches(String query) async =>
              await page.evaluate('() => matchMedia("$query").matches') == true;

          await page.emulateMedia(media: 'print');
          expect(await matches('print'), isTrue);
          await page.emulateMedia(media: 'no-override');
          expect(await matches('screen'), isTrue);

          // Checked with screen media: Firefox reports light for every
          // document emulating print, whatever the override says.
          await page.emulateMedia(colorScheme: 'dark');
          expect(await matches('(prefers-color-scheme: dark)'), isTrue);
          await page.emulateMedia(reducedMotion: 'reduce');
          expect(await matches('(prefers-reduced-motion: reduce)'), isTrue);
          // A feature left out keeps what was emulated before.
          expect(await matches('(prefers-color-scheme: dark)'), isTrue);
          await page.emulateMedia(colorScheme: 'light');
          expect(await matches('(prefers-color-scheme: light)'), isTrue);
        });

        test('Deve informar o viewport, trazer para frente e pedir GC',
            () async {
          // O viewport padrao do contexto, 1280x720, como o upstream.
          expect(page.viewportSize(),
              const ViewportSize(width: 1280, height: 720));
          await page.setViewportSize(640, 480);
          final size = page.viewportSize()!;
          expect((size.width, size.height), (640, 480));
          await page.bringToFront();
          await page.requestGC();

          final sized =
              await browser.newContext(viewport: (width: 500, height: 400));
          addTearDown(sized.close);
          final other = await sized.newPage();
          expect(other.viewportSize()!.width, 500);
        });

        // ------------------------------------------------------ timeouts

        test('Deve respeitar setDefaultTimeout e setDefaultNavigationTimeout',
            () async {
          await page.setContent('<p>x</p>');
          page.setDefaultTimeout(const Duration(milliseconds: 300));
          final watch = Stopwatch()..start();
          await expectLater(page.click('#nao-existe'),
              throwsA(isA<PlaywrightTimeoutException>()));
          expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
          await expectLater(page.locator('#nao-existe').textContent(),
              throwsA(isA<PlaywrightTimeoutException>()));

          page.setDefaultNavigationTimeout(const Duration(milliseconds: 300));
          await expectLater(
              page.waitForURL('**/nunca'), throwsA(isA<Exception>()));
        });

        // ------------------------------------------- recorded activity

        test('Deve guardar console, erros e requisicoes da pagina', () async {
          await page.goto('$base/logs');
          await page.evaluate(
              '() => { console.log("depois"); setTimeout(() => { throw new Error("falhou") }, 0); }');
          await page.waitForFunction('() => true');
          await Future<void>.delayed(const Duration(milliseconds: 300));

          final messages = await page.consoleMessages();
          final texts = messages.map((m) => m.text()).toList();
          expect(texts, containsAll(['na carga', 'depois']));
          final mine = messages.firstWhere((m) => m.text() == 'depois');
          expect(mine.page(), same(page));
          expect(mine.timestamp(), greaterThan(0));

          final errors = await page.pageErrors();
          expect(errors.map((e) => e.message), contains('falhou'));

          final requests = await page.requests();
          expect(requests.map((r) => r.url()), contains('$base/logs'));

          // A navigation starts a new "since-navigation" window.
          await page.goto('$base/');
          expect((await page.consoleMessages()).map((m) => m.text()),
              isNot(contains('depois')));
          expect(
              (await page.consoleMessages(filter: 'all')).map((m) => m.text()),
              contains('depois'));

          await page.clearConsoleMessages();
          await page.clearPageErrors();
          expect(await page.consoleMessages(filter: 'all'), isEmpty);
          expect(await page.pageErrors(filter: 'all'), isEmpty);
        });

        // -------------------------------------------- locator handlers

        test('Deve rodar o locator handler antes da acao', () async {
          await page.setContent('''
            <button id="alvo" onclick="window.__alvo = true">alvo</button>
            <div id="overlay" style="position:fixed;inset:0;background:rgba(0,0,0,.5)">
              <button id="fechar" onclick="document.querySelector('#overlay').remove()">fechar</button>
            </div>
          ''');
          var calls = 0;
          await page.addLocatorHandler(page.locator('#overlay'),
              (overlay) async {
            calls++;
            await page.click('#fechar');
          }, times: 1);
          await page.click('#alvo');
          expect(await page.evaluate('() => window.__alvo'), isTrue);
          expect(calls, 1);

          await page.removeLocatorHandler(page.locator('#overlay'));
          await page.evaluate('''() => {
            const o = document.createElement('div');
            o.id = 'overlay';
            document.body.appendChild(o);
          }''');
          await page.click('#alvo');
          expect(calls, 1);
        });

        test('Deve recusar locator handler de outro frame', () async {
          await page.setContent('<iframe srcdoc="<p>x</p>"></iframe>');
          await page.waitForFunction(
              '() => document.querySelector("iframe").contentDocument?.querySelector("p")');
          final child = page.frames().firstWhere((f) => f != page.mainFrame());
          await expectLater(page.addLocatorHandler(child.locator('p'), (_) {}),
              throwsA(isA<PlaywrightException>()));
        });

        // ------------------------------------------------------- the rest

        test('Deve aceitar pause sem inspector', () async {
          await page.pause();
          await page.setContent('<p>x</p>');
          expect(await page.textContent('p'), 'x');
        });

        test('Deve ler e escrever localStorage e sessionStorage', () async {
          await page.goto('$base/');
          await page.localStorage.setItem('a', '1');
          await page.localStorage.setItem('b', '2');
          expect(await page.localStorage.getItem('a'), '1');
          expect(await page.localStorage.getItem('nada'), isNull);
          expect((await page.localStorage.items()).map((e) => e.name),
              containsAll(['a', 'b']));
          await page.localStorage.removeItem('a');
          expect(
              await page.evaluate('() => localStorage.getItem("a")'), isNull);
          await page.localStorage.clear();
          expect(await page.localStorage.items(), isEmpty);

          await page.sessionStorage.setItem('s', 'v');
          expect(await page.evaluate('() => sessionStorage.getItem("s")'), 'v');
        });

        test('Deve ligar Dialog, Download e ConsoleMessage a pagina', () async {
          await page.goto('$base/');
          final closed = page.onDialogClosed.first;
          final dialogFuture = page.waitForDialog();
          final alert = page.evaluate('() => alert("oi")');
          final dialog = await dialogFuture;
          expect(dialog.page(), same(page));
          await dialog.accept();
          await alert;
          expect((await closed).message, 'oi');

          await page.setContent('<a href="$base/download">baixar</a>');
          final downloadFuture = page.waitForDownload();
          await page.click('a');
          final download = await downloadFuture;
          expect(download.page(), same(page));
          final bytes = await (await download.createReadStream())
              .expand((chunk) => chunk)
              .toList();
          expect(utf8.decode(bytes), 'conteudo baixado');

          final messageFuture =
              page.waitForConsoleMessage(predicate: (m) => m.text() == 'ping');
          await page.evaluate('() => console.log("ping")');
          final message = await messageFuture;
          expect(message.page(), same(page));
        });

        test('Deve descrever locators e ler todos os textos', () async {
          await page.setContent('<ul><li>um</li><li> dois </li></ul>');
          final items = page.locator('li').describe('itens da lista');
          expect(items.description(), 'itens da lista');
          expect(items.toString(), contains('itens da lista'));
          expect(items.first.description(), isNull);
          expect(page.locator('li').description(), isNull);
          expect(await items.count(), 2);
          expect(await items.allTextContents(), ['um', ' dois ']);
          expect(await items.allInnerTexts(), ['um', 'dois']);
        });

        test('Deve encadear um Locator dentro de outro', () async {
          await page.setContent('''
            <ul id="a"><li>a1</li><li>a2</li></ul>
            <ul id="b"><li>b1</li><li>b2</li></ul>
          ''');
          final firstItem = page.locator('li').first;
          // Chained, `first` applies inside each list, not over the union.
          final chained = page.locator('ul').locator(firstItem);
          expect(await chained.allTextContents(), ['a1', 'b1']);
          expect(chained.selector.description, contains('internal:chain='));
          expect(
              await page.locator('#b').locator(page.locator('li')).count(), 2);

          await page
              .setContent('<iframe srcdoc="<button>dentro</button>"></iframe>');
          final inside =
              page.frameLocator('iframe').locator(page.locator('button'));
          expect(await inside.textContent(), 'dentro');

          await page.setContent('<iframe srcdoc="<p>x</p>"></iframe>');
          await page.waitForFunction(
              '() => document.querySelector("iframe").contentDocument?.querySelector("p")');
          final child = page.frames().firstWhere((f) => f != page.mainFrame());
          expect(() => page.locator('body').locator(child.locator('p')),
              throwsA(isA<PlaywrightException>()));
        });

        test('Deve dar ao Frame os metodos de acao que faltavam', () async {
          await page.setContent(
              '<iframe srcdoc="<input id=c type=checkbox><p>p</p>"></iframe>');
          await page.waitForFunction(
              '() => document.querySelector("iframe").contentDocument?.querySelector("#c")');
          final frame = page.frames().firstWhere((f) => f != page.mainFrame());
          await frame.setChecked('#c', true);
          expect(await frame.isChecked('#c'), isTrue);
          await frame.waitForTimeout(const Duration(milliseconds: 10));
          await frame.addScriptTag(content: 'window.__noFrame = 1;');
          expect(await frame.evaluate('() => window.__noFrame'), 1);
          expect(await page.evaluate('() => window.__noFrame ?? null'), isNull);
          expect(await frame.evaluate('(x) => x + 1', arg: 1), 2);
          final owner = await frame.frameElement();
          expect(await owner!.evaluate('(e) => e.tagName'), 'IFRAME');
        });
      });
    }
  });
}
