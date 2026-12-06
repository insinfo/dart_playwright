// O que este teste prova: o codigo que o recorder gera roda.
//
// Uma sessao e gravada de verdade num navegador, o gerador Dart produz o
// arquivo, o arquivo e escrito dentro do workspace (onde `package:playwright`
// resolve), passa por `dart analyze` e entao e **executado** contra a mesma
// pagina de teste, que continua no ar neste processo. Um locator errado, um
// metodo que este porte nao tem ou uma acao que nao repete o que o usuario fez
// reprovam aqui, e nao numa comparacao de strings.
@Tags(['analyzer'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:playwright/recorder.dart';
import 'package:playwright/src/recorder/codegen_command.dart';
import 'package:test/test.dart';

import 'test_server.dart';

/// [path] as the generator writes it inside a Dart string literal: on
/// Windows its backslashes come escaped.
String _literal(String path) => path.replaceAll(r'\', r'\\');

/// Deletes [dir], retrying for a while as upstream's `removeFolders` does
/// (`maxRetries: 10`): on Windows a browser's helper processes can still hold
/// files of the profile for a moment after the browser itself is gone.
Future<void> _deleteDir(Directory dir) async {
  for (var attempt = 0;; attempt++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      if (attempt >= 10) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}

/// Sobe da pasta atual ate a raiz do workspace.
Directory _workspaceRoot() {
  var dir = Directory.current;
  while (true) {
    if (Directory('${dir.path}/packages/playwright_test').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('Nao achei a raiz do workspace a partir de '
          '${Directory.current.path}');
    }
    dir = parent;
  }
}

void main() {
  group('Codegen de ponta a ponta', () {
    late Playwright playwright;
    late TestServer server;
    late Directory checkDir;

    setUpAll(() async {
      server = await TestServer.start();
      playwright = await Playwright.create();
      // Dentro do `playwright_test` porque e de la que o sabor de test
      // runner importa `playwrightTest`. O nome e proprio desta frente: outra
      // suite ja usa `codegen_check` no mesmo pacote.
      checkDir = Directory('${_workspaceRoot().path}/packages/playwright_test'
          '/test/codegen_recorder_check');
      if (checkDir.existsSync()) checkDir.deleteSync(recursive: true);
      checkDir.createSync(recursive: true);
    });

    tearDownAll(() async {
      await server.stop();
      if (checkDir.existsSync()) checkDir.deleteSync(recursive: true);
    });

    test('[chromium] O Dart gravado compila e roda contra a mesma pagina',
        () async {
      final browser = await playwright.chromium.launch(headless: true);
      final context = await browser.newContext();
      final recorder = Recorder(context, isUnderTest: true);
      await recorder.install();
      final collection = RecorderCollection(
        recorder: recorder,
        // O sabor de biblioteca: um `main()` proprio, que roda com um
        // `dart run` e nao precisa do runner de teste aninhado.
        generatorId: 'dart',
        options: const LanguageGeneratorOptions(
          browserName: 'chromium',
          // O programa gerado roda num processo filho, sem tela.
          launchOptions: {'headless': true},
          contextOptions: {},
        ),
      );
      await recorder.setMode(RecorderMode.recording);

      final page = await context.newPage();
      await page.goto(server.url('/recorder-page'));
      await _waitForRecordingMode(page);

      // A sessao: uma de cada familia de acao que o gerador sabe escrever.
      await page.click('#submit-button');
      await page.fill('#name', 'Isaque');
      await page.fill('#search', 'playwright');
      await page.locator('#agree').check();
      await page.locator('#pet').selectOption('dog');
      await page.locator('#name').press('Tab');
      await page.click('#next');
      await page.waitForLoadState();
      // A chamada de binding do clique ainda pode estar voando quando a
      // navegacao comeca; espera ela chegar antes de fechar a gravacao.
      await Future<void>.delayed(const Duration(milliseconds: 800));

      recorder.flushPendingActions();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final source = collection.generate().text;
      final testFlavourSource = generateCode(
        collection.actions,
        generatorById('dart-test'),
        const LanguageGeneratorOptions(
          browserName: 'chromium',
          launchOptions: {'headless': true},
          contextOptions: {},
        ),
      ).text;
      await collection.dispose();
      await recorder.dispose();
      await browser.close();

      // O que foi gravado tem de ser o que o usuario fez, em locator legivel.
      expect(source, contains("getByRole('button', name: 'Submit').click()"));
      expect(source,
          contains("getByRole('textbox', name: 'Full name').fill('Isaque')"));
      // O placeholder entra no nome acessivel, e o upstream pontua
      // `getByRole` com nome acima de `getByPlaceholder`; e esse locator que
      // sai, e nao o do placeholder.
      expect(
          source,
          contains(
              "getByRole('textbox', name: 'Search here').fill('playwright')"));
      expect(source, contains("getByTestId('pet-picker').selectOption('dog')"));
      expect(source, contains('.check()'));
      expect(source, contains(".press('Tab')"));
      expect(source, contains("getByRole('link', name: 'Go to text')"));
      // Nenhum seletor cru sobreviveu ate o codigo.
      expect(source, isNot(contains('internal:')));

      final file = File('${checkDir.path}/generated_session.dart');
      file.writeAsStringSync(source);

      // O mesmo roteiro no sabor de test runner, que e o padrao do comando:
      // ele nao e executado aqui (seria um runner de teste dentro de outro),
      // mas passa pelo mesmo `dart analyze`.
      File('${checkDir.path}/generated_session_test_flavour.dart')
          .writeAsStringSync(testFlavourSource);

      // O programa gerado termina com `browser.close()` e nada mais; quem
      // encerra o processo e este invocador, que so existe para isso. Se
      // algum locator gravado nao achar o elemento, `generated.main()` lanca e
      // o processo sai com codigo diferente de zero.
      File('${checkDir.path}/run_generated.dart').writeAsStringSync('''
import 'dart:convert';
import 'dart:io';

import 'generated_session.dart' as generated;

Future<void> main() async {
  await generated.main();
  exit(0);
}
''');

      final analyze = await Process.run(
        Platform.resolvedExecutable,
        ['analyze', '--no-fatal-warnings', checkDir.path],
        workingDirectory: _workspaceRoot().path,
      );
      expect(analyze.exitCode, 0,
          reason: 'dart analyze recusou o codigo gerado:\n'
              '${analyze.stdout}\n${analyze.stderr}\n\n$source');

      // E agora a prova: rodar. O servidor de teste deste processo ainda
      // responde, entao o `goto` gravado encontra a mesma pagina.
      final run = await Process.run(
        Platform.resolvedExecutable,
        ['run', '${checkDir.path}/run_generated.dart'],
        workingDirectory: _workspaceRoot().path,
      ).timeout(const Duration(minutes: 3));
      expect(run.exitCode, 0,
          reason: 'o codigo gerado falhou ao rodar:\n'
              '${run.stdout}\n${run.stderr}\n\n$source');
    }, timeout: const Timeout(Duration(minutes: 6)));

    test('[chromium] O comando codegen devolve o codigo da sessao', () async {
      // O caminho do comando de linha, sem o parser de argumentos: abre o
      // navegador, grava e devolve o arquivo quando o contexto fecha.
      final code = await runCodegen(
        url: server.url('/recorder-page'),
        headless: true,
        quiet: true,
        isUnderTest: true,
        exitAfter: const Duration(seconds: 60),
        onReady: (page) async {
          await _waitForRecordingMode(page);
          await page.click('#submit-button');
          await Future<void>.delayed(const Duration(milliseconds: 800));
          await page.context().close();
        },
      );
      expect(code,
          contains("import 'package:playwright_test/playwright_test.dart'"));
      expect(code, contains("getByRole('button', name: 'Submit').click()"));
    }, timeout: const Timeout(Duration(minutes: 4)));

    // As opcoes de contexto do `codegen` chegam de verdade ao navegador, e os
    // arquivos de --save-storage, --save-har e --save-trace saem quando a
    // ultima pagina fecha -- o gesto de um usuario fechando a janela.
    for (final browserName in ['chromium', 'firefox']) {
      test('[$browserName] As opcoes do codegen valem na sessao e nos arquivos',
          () async {
        final outDir = Directory.systemTemp.createTempSync('codegen-opcoes');
        addTearDown(() => _deleteDir(outDir));
        final storagePath = p.join(outDir.path, 'state.json');
        final harPath = p.join(outDir.path, 'session.har');
        final tracePath = p.join(outDir.path, 'trace.zip');
        late Map<String, Object?> seen;

        final code = await runCodegen(
          options: OpenOptions(
            browser: browserName == 'firefox' ? 'ff' : 'cr',
            viewportSize: '800, 600',
            lang: 'pt-BR',
            timezone: 'Europe/Rome',
            colorScheme: 'dark',
            userAgent: 'codegen-agent/1.0',
            geolocation: '37.819722,-122.478611',
            saveStorage: storagePath,
            saveHar: harPath,
            saveTrace: tracePath,
            timeout: '5000',
          ),
          target: 'dart',
          url: server.url('/recorder-page'),
          headless: true,
          quiet: true,
          isUnderTest: true,
          exitAfter: const Duration(seconds: 60),
          onReady: (page) async {
            await _waitForRecordingMode(page);
            seen = Map<String, Object?>.from(await page.evaluate('''() => ({
              width: window.innerWidth,
              height: window.innerHeight,
              language: navigator.language,
              timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
              dark: matchMedia('(prefers-color-scheme: dark)').matches,
              userAgent: navigator.userAgent,
            })''') as Map);
            await page.evaluate('''() => {
              document.cookie = 'sessao=gravada; path=/';
              localStorage.setItem('chave', 'valor');
            }''');
            await page.click('#submit-button');
            await Future<void>.delayed(const Duration(milliseconds: 800));
            await page.close();
          },
        );

        expect(seen, {
          'width': 800,
          'height': 600,
          'language': 'pt-BR',
          'timeZone': 'Europe/Rome',
          'dark': true,
          'userAgent': 'codegen-agent/1.0',
        });

        // O cabecalho diz com o que a sessao rodou.
        expect(
            code, contains('playwright.$browserName.launch(headless: false)'));
        expect(
            code,
            contains('newContext(viewport: (width: 800, height: 600), '
                "userAgent: 'codegen-agent/1.0', locale: 'pt-BR', "
                "timezoneId: 'Europe/Rome', colorScheme: 'dark', "
                'geolocation: (latitude: 37.819722, longitude: -122.478611, '
                "accuracy: 0.0), permissions: ['geolocation'], "
                "serviceWorkers: 'block')"));
        // O HAR gravado e o que o codigo gerado reproduz.
        expect(code,
            contains("await context.routeFromHAR('${_literal(harPath)}');"));
        expect(
            code,
            contains("await File('${_literal(storagePath)}').writeAsString("
                'jsonEncode(await context.storageState()));'));
        expect(code, contains("getByRole('button', name: 'Submit').click()"));

        final state = jsonDecode(File(storagePath).readAsStringSync()) as Map;
        expect(
            (state['cookies'] as List)
                .map((c) => '${(c as Map)['name']}=${c['value']}'),
            contains('sessao=gravada'));
        expect(jsonEncode(state['origins']), contains('"chave"'));

        final har = jsonDecode(File(harPath).readAsStringSync()) as Map;
        expect(jsonEncode(har['log']), contains('/recorder-page'));

        expect(File(tracePath).lengthSync(), greaterThan(0));
      }, timeout: const Timeout(Duration(minutes: 4)));
    }

    test('[chromium] --device vira devices[...] e o arquivo compila', () async {
      late int width;
      late bool touch;
      final code = await runCodegen(
        options: const OpenOptions(device: 'Pixel 5', lang: 'en-GB'),
        target: 'dart',
        url: server.url('/recorder-page'),
        headless: true,
        quiet: true,
        isUnderTest: true,
        exitAfter: const Duration(seconds: 60),
        onReady: (page) async {
          await _waitForRecordingMode(page);
          // Sem meta viewport a pagina movel tem largura de layout 980; a
          // tela emulada e que tem a largura do dispositivo.
          width = await page.evaluate('() => screen.width') as int;
          touch =
              await page.evaluate('() => navigator.maxTouchPoints > 0') as bool;
          await page.click('#submit-button');
          await Future<void>.delayed(const Duration(milliseconds: 800));
          await page.close();
        },
      );

      expect(width, devices['Pixel 5']!.viewport.width);
      expect(touch, isTrue);
      expect(code, contains("final device = devices['Pixel 5']!;"));
      expect(
          code,
          contains('newContext(viewport: device.viewport, userAgent: '
              'device.userAgent, deviceScaleFactor: device.deviceScaleFactor, '
              'isMobile: device.isMobile, hasTouch: device.hasTouch, '
              "locale: 'en-GB')"));
      // A pagina que a sessao abriu e o `newPage()` do arquivo.
      expect(code, contains('final page = await context.newPage();'));

      final dir = Directory('${checkDir.path}/device');
      dir.createSync(recursive: true);
      File('${dir.path}/generated_device_session.dart').writeAsStringSync(code);
      final analyze = await Process.run(
        Platform.resolvedExecutable,
        ['analyze', '--no-fatal-warnings', dir.path],
        workingDirectory: _workspaceRoot().path,
      );
      expect(analyze.exitCode, 0,
          reason: 'dart analyze recusou o codigo gerado:\n'
              '${analyze.stdout}\n${analyze.stderr}\n\n$code');
    }, timeout: const Timeout(Duration(minutes: 4)));

    // As tres opcoes que o porte recusava ate o newContext ganhar
    // storageState, ignoreHTTPSErrors e serviceWorkers, e o --timeout como
    // timeout padrao do contexto -- antes ele so chegava ao primeiro goto.
    test(
        '[chromium] --load-storage, --block-service-workers, '
        '--ignore-https-errors e --timeout valem na sessao', () async {
      final outDir = Directory.systemTemp.createTempSync('codegen-carga');
      addTearDown(() => _deleteDir(outDir));
      final loadPath = p.join(outDir.path, 'load.json');
      final origin = Uri.parse(server.url('/')).origin;
      File(loadPath).writeAsStringSync(jsonEncode({
        'cookies': [
          {
            'name': 'carregado',
            'value': 'sim',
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
            'origin': origin,
            'localStorage': [
              {'name': 'chave', 'value': 'do-arquivo'}
            ],
          }
        ],
      }));

      late Map<String, Object?> seen;
      late Duration waited;
      final code = await runCodegen(
        options: OpenOptions(
          loadStorage: loadPath,
          blockServiceWorkers: true,
          ignoreHttpsErrors: true,
          // Curto o bastante para provar que nao e o padrao de 30 s, e longo
          // o bastante para o primeiro goto num runner Windows carregado.
          timeout: '3000',
        ),
        target: 'dart',
        url: server.url('/recorder-page'),
        headless: true,
        quiet: true,
        isUnderTest: true,
        exitAfter: const Duration(seconds: 60),
        onReady: (page) async {
          await _waitForRecordingMode(page);
          seen = Map<String, Object?>.from(await page.evaluate('''async () => ({
            cookie: document.cookie,
            stored: localStorage.getItem('chave'),
            registration: String(await navigator.serviceWorker
                .register('/nao-existe-sw.js')
                .then(r => r, () => 'rejeitado')),
          })''') as Map);
          final started = DateTime.now();
          try {
            await page.locator('#nao-existe').click();
          } on Object {
            // O que importa e quanto tempo levou para desistir.
          }
          waited = DateTime.now().difference(started);
          await page.close();
        },
      );

      expect(seen['cookie'], contains('carregado=sim'));
      expect(seen['stored'], 'do-arquivo');
      // Bloqueado, o register resolve sem registrar nada; liberado, um
      // script que nao existe faria a promessa rejeitar.
      expect(seen['registration'], 'undefined');
      // 3 s do --timeout, e nao os 30 s do padrao da biblioteca.
      expect(waited, lessThan(const Duration(seconds: 10)));
      expect(
          code,
          contains('newContext(ignoreHTTPSErrors: true, '
              "storageState: '${_literal(loadPath)}', serviceWorkers: 'block')"));
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('[chromium] --user-data-dir grava num perfil persistente', () async {
      final profile = Directory.systemTemp.createTempSync('codegen-perfil');
      addTearDown(() => _deleteDir(profile));
      final code = await runCodegen(
        options: OpenOptions(userDataDir: profile.path),
        target: 'dart',
        url: server.url('/recorder-page'),
        headless: true,
        quiet: true,
        isUnderTest: true,
        exitAfter: const Duration(seconds: 60),
        onReady: (page) async {
          await _waitForRecordingMode(page);
          await page.click('#submit-button');
          await Future<void>.delayed(const Duration(milliseconds: 800));
          await page.close();
        },
      );
      // A pagina que o perfil ja abre e reaproveitada, como no `openPage` do
      // upstream, e o perfil ficou no disco.
      expect(code, contains('final page = await context.newPage();'));
      expect(code, contains("getByRole('button', name: 'Submit').click()"));
      expect(profile.listSync(), isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}

/// Espera a pagina confirmar que ja leu o estado `recording`.
Future<void> _waitForRecordingMode(Page page) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (DateTime.now().isBefore(deadline)) {
    final mode = await page.evaluate(
        '() => window.__pwRecorder && window.__pwRecorder._recorder.state.mode');
    if (mode == 'recording') return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('O recorder da pagina nao entrou em modo recording');
}
