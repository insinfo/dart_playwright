import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'fixture.dart';
import 'reporting_protocol.dart';
import 'soft_failures.dart';
import 'source_maps.dart';
import 'step.dart';
import 'storage_state.dart';
import 'web_server.dart';

/// What a Playwright test body receives.
///
/// The page is fresh for every test, in a context of its own, so nothing
/// leaks between tests: no cookies, no storage, no leftover tabs.
class PlaywrightFixtures implements FixtureContext {
  /// Which engine this run is using: `chromium`, `firefox` or `webkit`.
  @override
  final String browserName;

  /// The browser, shared by every test in this file for this engine.
  @override
  final Browser browser;

  /// A context created for this test alone.
  @override
  final BrowserContext context;

  /// A page created for this test alone.
  @override
  final Page page;

  final FixtureResolver _resolver;

  /// O servidor que [playwrightGroup] subiu para este grupo, se houver.
  ///
  /// Nulo quando o grupo nao pediu nenhum -- o caso de uma suite que testa um
  /// site que ja esta no ar.
  final PlaywrightWebServer? webServer;

  PlaywrightFixtures({
    required this.browserName,
    required this.browser,
    required this.context,
    required this.page,
    FixtureResolver? resolver,
    this.webServer,
  }) : _resolver = resolver ??
            FixtureResolver.test(
              worker: FixtureResolver.worker(
                  browserName: browserName, browser: browser),
              context: context,
              page: page,
            );

  /// O valor de [fixture], criando-a na primeira vez que este teste a pede.
  ///
  /// ```dart
  /// final page = await t.use(loggedInPage);
  /// ```
  ///
  /// Uma fixture de escopo [FixtureScope.test] e criada e desfeita dentro
  /// deste teste; uma de [FixtureScope.worker] e compartilhada pelo arquivo
  /// inteiro, por motor, e so e desfeita quando o `playwrightGroup` acaba.
  ///
  /// O tipo do retorno vem de [fixture]: nao ha `dynamic` nem `as` no corpo do
  /// teste, que e o ponto onde uma traducao literal do `test.extend()` do JS
  /// daria errado em Dart.
  @override
  Future<T> use<T>(Fixture<T> fixture) => _resolver.use(fixture);

  /// Registra uma limpeza que roda no fim deste teste, mesmo que ele falhe.
  @override
  void onTeardown(Future<void> Function() callback) =>
      _resolver.onTeardown(callback);
}

/// What goes to `BrowserType.launch` when a test's browser starts:
/// upstream's `use: { launchOptions: {...} }`.
///
/// ```dart
/// // The Chrome the CI runner already has, with a flag of your own.
/// const options = PlaywrightTestOptions(
///   launchOptions: LaunchOptions(
///     executablePath: '/usr/bin/google-chrome',
///     args: ['--use-gl=swiftshader'],
///   ),
/// );
/// ```
///
/// The same options launch every engine in [PlaywrightTestOptions.browsers]:
/// an [executablePath] only makes sense with a single engine there.
class LaunchOptions {
  /// Extra command-line arguments for the browser.
  final List<String> args;

  /// The browser binary to run instead of the one Playwright downloaded.
  final String? executablePath;

  /// Default arguments of Playwright's to leave out.
  final List<String> ignoreDefaultArgs;

  /// Leave out every default argument of Playwright's.
  final bool ignoreAllDefaultArgs;

  /// Environment of the browser process. Null inherits the test's.
  final Map<String, String>? env;

  /// Slows every Playwright operation down by this much.
  final Duration? slowMo;

  /// How long to wait for the browser to start.
  final Duration timeout;

  final bool chromiumSandbox;
  final Map<String, dynamic>? firefoxUserPrefs;
  final ProxySettings? proxy;
  final String? downloadsPath;
  final String? tracesDir;

  const LaunchOptions({
    this.args = const [],
    this.executablePath,
    this.ignoreDefaultArgs = const [],
    this.ignoreAllDefaultArgs = false,
    this.env,
    this.slowMo,
    this.timeout = const Duration(seconds: 30),
    this.chromiumSandbox = false,
    this.firefoxUserPrefs,
    this.proxy,
    this.downloadsPath,
    this.tracesDir,
  });

  /// Two equal sets of options share a browser, whether or not they are the
  /// same object.
  String get _key => jsonEncode({
        'args': args,
        'executablePath': executablePath,
        'ignoreDefaultArgs': ignoreDefaultArgs,
        'ignoreAllDefaultArgs': ignoreAllDefaultArgs,
        'env': env,
        'slowMo': slowMo?.inMicroseconds,
        'timeout': timeout.inMicroseconds,
        'chromiumSandbox': chromiumSandbox,
        'firefoxUserPrefs': firefoxUserPrefs,
        'proxy': proxy?.toString(),
        'downloadsPath': downloadsPath,
        'tracesDir': tracesDir,
      });
}

/// When to record a trace of a test: upstream's `use: { trace }`.
enum TraceMode {
  /// No trace.
  off,

  /// A trace for every test.
  on,

  /// A trace for every test, kept only when the test fails.
  retainOnFailure,

  /// A trace only on the first retry of a failed test, kept when it fails
  /// again. Costs nothing on a run where everything passes first time.
  onFirstRetry,
}

/// When to film a test: upstream's `use: { video }`. Needs ffmpeg
/// (`dart run playwright install ffmpeg`).
enum VideoMode {
  off,
  on,

  /// Filmed always, kept only when the test fails.
  retainOnFailure,
}

/// When to take a screenshot at the end of a test: upstream's
/// `use: { screenshot }`.
enum ScreenshotMode {
  off,
  on,
  onlyOnFailure,
}

/// Options for [playwrightTest] and [playwrightGroup].
class PlaywrightTestOptions {
  /// Engines to run the body on. Defaults to Chromium only, because running
  /// three browsers per test is a choice, not a default.
  final List<String> browsers;

  final bool headless;

  /// A browser installed on the machine instead of the one Playwright
  /// downloaded: `chrome`, `chrome-beta`, `msedge`... Upstream's
  /// `use: { channel }`.
  final String? channel;

  /// The rest of what goes to `BrowserType.launch`: `args`,
  /// `executablePath`, `slowMo`, `env`... Upstream's `use: { launchOptions }`.
  final LaunchOptions launchOptions;

  /// The viewport of every test's context: 1280x720, upstream's default.
  /// Null turns the emulation off and the page takes the window's size.
  final ({int width, int height})? viewport;
  final String? locale;
  final String? timezoneId;
  final String? colorScheme;
  final bool hasTouch;
  final String? baseURL;

  /// Where the screenshot, trace and video of a test are written. Null turns
  /// all of them off.
  final String? artifactsPath;

  /// A screenshot of the page at the end of the test, under
  /// [artifactsPath]. Defaults to [ScreenshotMode.onlyOnFailure].
  final ScreenshotMode screenshot;

  /// A `trace.zip` of the test (screenshots, DOM snapshots and sources),
  /// under [artifactsPath], to open with `dart run playwright show-trace
  /// <file>` once package:playwright_trace_viewer_ui is among the project's
  /// dev_dependencies.
  final TraceMode trace;

  /// A `video.webm` of the test's page, under [artifactsPath].
  final VideoMode video;

  /// Fixtures automaticas e trocas de opcao que valem para estes testes.
  ///
  /// Uma fixture comum nao precisa aparecer aqui: `t.use(f)` ja traz tudo de
  /// que ela depende. Esta lista e para o que o teste nao pede pelo nome —
  /// `minhaFixture.asAuto` e `minhaOpcao.overrideWith(valor)`.
  final List<FixtureRegistration> fixtures;

  /// Um login gravado em disco e reaproveitado pelos testes.
  ///
  /// O estado e produzido uma vez por arquivo e motor, e aplicado ao contexto
  /// de cada teste antes de a pagina abrir. Ver [StorageState].
  final StorageState? storageState;

  /// Reescreve, na mensagem de falha, os stack traces que vierem do navegador
  /// em JavaScript compilado pelo dart2js.
  ///
  /// Ligado por padrao: `main.dart.js:4821:3` nao diz nada a ninguem, e o
  /// source map que o compilador emite ao lado do bundle transforma isso em
  /// `main.dart 11:3`. Desligue se o app sob teste nao for Dart.
  final bool translateDartStackTraces;

  const PlaywrightTestOptions({
    this.browsers = const ['chromium'],
    this.headless = true,
    this.channel,
    this.launchOptions = const LaunchOptions(),
    this.viewport = defaultViewport,
    this.locale,
    this.timezoneId,
    this.colorScheme,
    this.hasTouch = false,
    this.baseURL,
    this.artifactsPath = 'test-results',
    this.screenshot = ScreenshotMode.onlyOnFailure,
    this.trace = TraceMode.off,
    this.video = VideoMode.off,
    this.fixtures = const [],
    this.storageState,
    this.translateDartStackTraces = true,
  });
}

/// One browser per (file, engine), launched on first use and closed by the
/// test runner's tearDownAll.
class _BrowserPool {
  static final Map<String, Future<Browser>> _browsers = {};
  static Playwright? _playwright;

  /// What tells two browsers of the same engine apart: a different binary,
  /// different flags.
  static String launchKey(PlaywrightTestOptions options) =>
      '${options.headless}:${options.channel}:${options.launchOptions._key}';

  static Future<Browser> get(String name, PlaywrightTestOptions options) {
    final key = '$name:${launchKey(options)}';
    return _browsers.putIfAbsent(key, () async {
      final playwright = _playwright ??= await Playwright.create();
      final type = switch (name) {
        'firefox' => playwright.firefox,
        'webkit' => playwright.webkit,
        'chromium' => playwright.chromium,
        _ => throw ArgumentError.value(
            name, 'browser', 'Expected chromium, firefox or webkit'),
      };
      final launch = options.launchOptions;
      return type.launch(
        headless: options.headless,
        channel: options.channel,
        args: launch.args,
        executablePath: launch.executablePath,
        ignoreDefaultArgs: launch.ignoreDefaultArgs,
        ignoreAllDefaultArgs: launch.ignoreAllDefaultArgs,
        env: launch.env,
        slowMo: launch.slowMo,
        timeout: launch.timeout,
        chromiumSandbox: launch.chromiumSandbox,
        firefoxUserPrefs: launch.firefoxUserPrefs,
        proxy: launch.proxy,
        downloadsPath: launch.downloadsPath,
        tracesDir: launch.tracesDir,
      );
    });
  }

  static Future<void> closeAll() async {
    final pending = _browsers.values.toList();
    _browsers.clear();
    for (final browser in pending) {
      await (await browser).close();
    }
  }
}

/// Registers a test that runs once per browser in [options].
///
/// ```dart
/// void main() {
///   playwrightTest('the heading is there', (t) async {
///     await t.page.goto('https://example.com');
///     await expectLocator(t.page.getByRole('heading')).toBeVisible();
///   }, options: const PlaywrightTestOptions(
///        browsers: ['chromium', 'firefox', 'webkit']));
/// }
/// ```
///
/// The browser is shared across the tests in the file; the context and the
/// page are not. When a test fails and `artifactsPath` is set, a screenshot
/// is written next to the failure and its path is added to the error, which
/// is usually the fastest way to see what the page actually looked like.
void playwrightTest(
  String description,
  Future<void> Function(PlaywrightFixtures fixtures) body, {
  PlaywrightTestOptions options = const PlaywrightTestOptions(),
  Timeout? timeout,
  Object? skip,
  Object? tags,
}) {
  for (final browserName in options.browsers) {
    test(
      options.browsers.length == 1
          ? description
          : '$description [$browserName]',
      () => _runAttempt(description, browserName, options, body),
      timeout: timeout ?? const Timeout(Duration(minutes: 2)),
      skip: skip,
      tags: tags,
    );
  }
}

/// Groups Playwright tests and closes every browser they launched.
///
/// Call this once per test file, around the `playwrightTest` calls, or the
/// browsers stay open until the process exits.
///
/// [webServer], quando dado, sobe o servidor no `setUpAll` do grupo, entrega-o
/// aos testes em `PlaywrightFixtures.webServer` e o derruba no fim. E opcional
/// porque nem toda suite serve a propria aplicacao; quem prefere controlar o
/// ciclo de vida a mao chama [PlaywrightWebServer.start] no seu proprio
/// `setUpAll`.
///
/// ```dart
/// playwrightGroup(
///   'meu app',
///   webServer: () => PlaywrightWebServer.start(
///     command: 'webdev serve web:8080',
///     url: 'http://127.0.0.1:8080/',
///   ),
///   () {
///     playwrightTest('abre', (t) async {
///       await t.page.goto(t.webServer!.baseURL);
///     });
///   },
/// );
/// ```
void playwrightGroup(
  String description,
  void Function() body, {
  Future<PlaywrightWebServer> Function()? webServer,
}) {
  group(description, () {
    // Ordem importa em todo este bloco: `tearDownAll` roda na ordem inversa
    // do registro.
    if (webServer != null) {
      setUpAll(() async => _grupoWebServer = await webServer());
      // Registrado antes do fechamento dos navegadores e portanto executado
      // depois dele: derrubar o servidor com paginas ainda abertas encheria o
      // log de erros de rede que nao sao a falha de ninguem.
      tearDownAll(() async {
        final servidor = _grupoWebServer;
        _grupoWebServer = null;
        await servidor?.stop();
      });
    }
    // As fixtures de worker podem guardar contextos deste navegador:
    // desfaze-las depois de fecha-lo daria um erro em cima de cada uma. Por
    // isso o pool e registrado antes delas, e portanto fechado depois.
    tearDownAll(_BrowserPool.closeAll);
    tearDownAll(WorkerFixtureScopes.tearDownAll);
    body();
  });
}

/// O servidor do grupo em execucao, entre o `setUpAll` e o `tearDownAll`.
///
/// Estado de escopo, como o proprio `package:test` faz com os seus ganchos: um
/// grupo de cada vez roda, porque `dart test` executa um arquivo por isolate e
/// os grupos de um arquivo em sequencia.
PlaywrightWebServer? _grupoWebServer;

/// Quantas vezes cada teste ja rodou nesta isolate.
///
/// `package:test` faz o retry por dentro: ele chama o corpo de novo, e nada no
/// fluxo do runner diz qual tentativa produziu um anexo. Este contador diz, e e
/// o que faz o screenshot da tentativa que falhou aparecer na aba dela e nao na
/// da tentativa que passou.
final Map<String, int> _tentativas = {};

Future<void> _runAttempt(
  String description,
  String browserName,
  PlaywrightTestOptions options,
  Future<void> Function(PlaywrightFixtures) body,
) {
  final chave = '$description\u0000$browserName';
  final tentativa = _tentativas[chave] ?? 0;
  _tentativas[chave] = tentativa + 1;
  return runAsAttempt(tentativa,
      () => _runOne(description, browserName, options, body, tentativa));
}

Future<void> _runOne(
  String description,
  String browserName,
  PlaywrightTestOptions options,
  Future<void> Function(PlaywrightFixtures) body,
  int attempt,
) async {
  final browser = await _BrowserPool.get(browserName, options);
  final worker = WorkerFixtureScopes.of(
    browserName,
    browser,
    headless: options.headless,
    launchKey: _BrowserPool.launchKey(options),
    registrations: options.fixtures,
  );
  await worker.ensureAutoFixtures();

  // O estado de login sai do escopo de worker, entao o login roda uma vez por
  // arquivo e motor. Resolve-se antes do contexto porque e ele que diz o que o
  // contexto ja nasce sabendo.
  final storageState = options.storageState;
  final state =
      storageState == null ? null : await worker.use(storageState.fixture);

  // upstream's trace / video options: what to record, decided before the
  // context exists, since the video is a context option.
  final artifactsPath = options.artifactsPath;
  final artifactDir = artifactsPath == null
      ? null
      : p.join(artifactsPath, '${_safeName(description)}-$browserName');
  final recordTrace = artifactDir != null &&
      switch (options.trace) {
        TraceMode.off => false,
        TraceMode.on || TraceMode.retainOnFailure => true,
        TraceMode.onFirstRetry => attempt == 1,
      };
  final videoDir = artifactDir != null && options.video != VideoMode.off
      ? (await Directory.systemTemp.createTemp('pw-test-video-')).path
      : null;

  final context = await browser.newContext(
    viewport: options.viewport,
    locale: options.locale,
    timezoneId: options.timezoneId,
    colorScheme: options.colorScheme,
    hasTouch: options.hasTouch,
    recordVideo: videoDir == null ? null : RecordVideoOptions(dir: videoDir),
  );
  if (recordTrace) {
    await context.tracing.start(
        title: description, screenshots: true, snapshots: true, sources: true);
  }
  if (state != null) await applyStorageState(context, state);
  final page = await context.newPage();
  final resolver = FixtureResolver.test(
    worker: worker,
    context: context,
    page: page,
    registrations: options.fixtures,
  );

  // Coletados durante o teste porque depois da falha a pagina ja foi fechada.
  final errosDaPagina = <PageError>[];
  final assinatura = options.translateDartStackTraces
      ? page.onPageError.listen(errosDaPagina.add)
      : null;
  final fixtures = PlaywrightFixtures(
    browserName: browserName,
    browser: browser,
    context: context,
    page: page,
    resolver: resolver,
    webServer: _grupoWebServer,
  );

  var failed = false;
  // Paths of the trace and video kept for a failure, for its message.
  final kept = <String>[];
  final screenshotOnFailure = options.screenshot != ScreenshotMode.off;
  try {
    await resolver.ensureAutoFixtures();
    await runWithCurrentPage(page, () => body(fixtures));
    // Uma falha soft nao interrompe o corpo, entao o screenshot dela tem de
    // ser tirado aqui, com a pagina ainda aberta.
    if (hasPendingSoftFailures) {
      failed = true;
      final soft = screenshotOnFailure
          ? await _captureFailure(
              page, description, browserName, options.artifactsPath)
          : null;
      if (soft != null) noteSoftFailureArtifact(soft);
    } else if (options.screenshot == ScreenshotMode.on) {
      await _captureFailure(
          page, description, browserName, options.artifactsPath);
    }
  } catch (error, stack) {
    failed = true;
    final detalhe = options.translateDartStackTraces
        ? await _traduzirErrosDart(error, errosDaPagina)
        : '$error';
    final shot = screenshotOnFailure
        ? await _captureFailure(
            page, description, browserName, options.artifactsPath)
        : null;
    // The trace and the video are only complete once the context is closed,
    // which happens below; their paths are known now.
    if (artifactDir != null) {
      if (recordTrace) kept.add('Trace: ${p.join(artifactDir, 'trace.zip')}');
      if (videoDir != null) {
        kept.add('Video: ${p.join(artifactDir, 'video.webm')}');
      }
    }
    if (shot == null && kept.isEmpty) {
      // Sem traducao e sem screenshot nao ha o que acrescentar: preserva o
      // erro original, com o tipo e o stack que ele ja tinha.
      if (detalhe == '$error') rethrow;
      _rethrowWithMessage(error, detalhe, stack);
    }
    // Keep the original error first: the screenshot is a hint, not the
    // failure.
    _rethrowWithMessage(
        error,
        [
          detalhe,
          if (shot != null) 'Screenshot of the failure: $shot',
          ...kept,
        ].join('\n\n'),
        stack);
  } finally {
    await assinatura?.cancel();
    // As fixtures do teste saem antes do contexto: uma delas pode guardar uma
    // pagina, e fechar o contexto primeiro faria o teardown falhar em cima de
    // um recurso ja morto.
    try {
      await resolver.tearDown();
    } finally {
      await _finishTrace(
          context, options.trace, recordTrace, failed, artifactDir);
      final video = page.video();
      await context.close();
      await _finishVideo(video, options.video, videoDir, failed, artifactDir);
    }
  }
}

/// Throws [error] again with [message] in place of its own (the original
/// text plus where the failure's artifacts are), keeping what the test
/// runner reads from it: an `expect` that failed stays a [TestFailure], so it
/// is reported as a failure and not as an error, and the original [stack]
/// still points at the test's line, not at this file.
Never _rethrowWithMessage(Object error, String message, StackTrace stack) {
  Error.throwWithStackTrace(
      error is TestFailure ? TestFailure(message) : _TestError(message), stack);
}

/// Any other error of the test, with the artifacts appended. Its text is
/// [message] as is: the original error's own `toString` is already in it, so
/// a `StateError` would print `Bad state: Bad state: ...`.
class _TestError implements Exception {
  final String message;

  _TestError(this.message);

  @override
  String toString() => message;
}

/// Stops the test's trace, writing `trace.zip` when the mode keeps it.
/// Never throws: a trace that could not be written must not replace the
/// test's own result.
Future<void> _finishTrace(BrowserContext context, TraceMode mode,
    bool recording, bool failed, String? artifactDir) async {
  if (!recording || artifactDir == null) return;
  final keep = mode == TraceMode.on || failed;
  try {
    if (!keep) {
      await context.tracing.stop();
      return;
    }
    final file = p.join(artifactDir, 'trace.zip');
    await Directory(artifactDir).create(recursive: true);
    await context.tracing.stop(path: file);
    reportAttachment('trace',
        path: p.normalize(file), contentType: 'application/zip');
  } catch (_) {}
}

/// Moves the test's video to `video.webm` when the mode keeps it, and
/// removes the recording directory either way.
Future<void> _finishVideo(Video? video, VideoMode mode, String? videoDir,
    bool failed, String? artifactDir) async {
  if (videoDir == null) return;
  try {
    if (video != null &&
        artifactDir != null &&
        (mode == VideoMode.on || failed)) {
      final file = p.join(artifactDir, 'video.webm');
      await video.saveAs(file);
      reportAttachment('video',
          path: p.normalize(file), contentType: 'video/webm');
    }
  } catch (_) {
  } finally {
    try {
      await Directory(videoDir).delete(recursive: true);
    } catch (_) {}
  }
}

String _safeName(String description) => description
    .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '')
    .toLowerCase();

/// Devolve a falha com os stack traces do navegador reescritos para `.dart`.
///
/// A traducao acontece so aqui, depois que o teste ja falhou: baixar e parsear
/// um source map de megabytes durante um teste que esta passando seria pagar
/// caro por nada.
///
/// Nunca lanca. Se o source map nao existir ou nao puder ser lido, volta o
/// texto original -- trocar a falha de verdade por uma falha da traducao seria
/// a pior troca possivel.
Future<String> _traduzirErrosDart(
    Object error, List<PageError> errosDaPagina) async {
  try {
    final buffer = StringBuffer(await translateDartStackTracesIn('$error'));
    for (final erro in errosDaPagina) {
      final traduzido = await translateDartStackTrace(erro.stack);
      // O proprio stack ja comeca pela linha `Nome: mensagem` que a engine
      // reportou; repeti-la aqui so duplicaria. Sem stack, ela e tudo o que ha.
      final corpo = traduzido.translated.trim().isEmpty
          ? '${erro.name.isEmpty ? 'Error' : erro.name}: ${erro.message}'
          : traduzido.translated;
      buffer.write('\n\nErro nao capturado na pagina:\n$corpo');
      if (!traduzido.didTranslate && traduzido.note != null) {
        buffer.write('\n(stack nao traduzido: ${traduzido.note})');
      }
    }
    return buffer.toString();
  } catch (_) {
    return '$error';
  }
}

/// Writes a screenshot of the failing page, returning its path.
///
/// Returns null when capture is off or when the page is in no state to be
/// photographed — a crashed or closed page cannot be, and failing here would
/// replace the real failure with a less useful one.
Future<String?> _captureFailure(Page page, String description,
    String browserName, String? artifactsPath) async {
  if (artifactsPath == null) return null;
  try {
    final safe = _safeName(description);
    final file = p.join(artifactsPath, '$safe-$browserName.png');
    await Directory(p.dirname(file)).create(recursive: true);
    await page.screenshot(path: file, fullPage: true);
    // O mesmo nome que o upstream usa, `screenshot`, porque e por ele que o
    // relatorio decide mostrar a imagem em vez de um link de download.
    reportAttachment('screenshot',
        path: p.normalize(file), contentType: 'image/png');
    return file;
  } catch (_) {
    return null;
  }
}
