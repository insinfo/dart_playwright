// As opcoes de linha de comando do `codegen`, sem navegador.
//
// Os cabecalhos esperados sao transcritos de
// referencias/playwright-typescript/tests/library/inspector/cli-codegen-*.spec.ts.
// La o CLI inteiro roda e o teste espera o texto aparecer; aqui a mesma
// cadeia e exercitada sem o navegador: flags -> `resolveLaunchConfiguration`
// (o `launchContext` do upstream) -> opcoes do gerador -> cabecalho. Os
// dispositivos do upstream (`Pixel 2`, `iPhone 11`) nao estao no subconjunto
// de `devices` deste porte; `Pixel 5` e `iPhone 13` fazem o mesmo papel.

import 'package:playwright_isomorphic/args.dart';
import 'package:playwright/playwright.dart';
import 'package:playwright/recorder.dart';
import 'package:playwright/src/recorder/codegen_command.dart';
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show
        CSharpLanguageGenerator,
        DartLanguageGenerator,
        DartLanguageMode,
        JavaLanguageGenerator,
        JavaScriptLanguageGenerator,
        OpenPageAction,
        PythonLanguageGenerator,
        deviceDescriptors;
import 'package:playwright_isomorphic/path.dart' as p;
import 'package:test/test.dart';

const _url = 'http://localhost:8907/empty.html';

/// Where `--save-har=/tmp/har.har` ends up: the CLI resolves it, as upstream's
/// `path.resolve`, so on Windows it gains the drive and backslashes (upstream's
/// specs use `testInfo.outputPath('har.har')` for the same reason).
final _har = p.normalize(p.absolute('/tmp/har.har'));

/// [_har] inside a generated string literal, where a backslash is escaped.
final _harLiteral = _har.replaceAll(r'\', r'\\');

/// As flags como o comando as recebe.
OpenOptions _parse(List<String> args) {
  final parser = ArgParser();
  addOpenOptions(parser);
  return OpenOptions.fromArgResults(parser.parse(args));
}

/// O cabecalho que [args] produz com [generator], como o CLI do upstream o
/// imprime: em modo headed (o `deviceScaleFactor` do host entra e e omitido)
/// e num Mac. No sabor de test runner o `openPage` some (a pagina vem da
/// fixture), entao o corpo fica vazio.
String _header(List<String> args, LanguageGenerator generator,
    {String os = 'macos'}) {
  final configuration = resolveLaunchConfiguration(_parse(args),
      headless: false, operatingSystem: os);
  return generateCode([
    ActionInContext(
        pageGuid: 'page@1', action: OpenPageAction(url: _url), signals: []),
  ], generator, configuration.generatorOptions)
      .text;
}

Matcher _throwsFormat(String message) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', message));

void main() {
  setUpAll(installDeviceDescriptors);

  group('deviceDescriptors', () {
    test('o catalogo de devices vira a tabela do codegen', () {
      expect(deviceDescriptors.keys, containsAll(devices.keys));
      expect(deviceDescriptors['iPhone 13'], {
        'userAgent': devices['iPhone 13']!.userAgent,
        'screen': {'width': 390, 'height': 844},
        'viewport': {'width': 390, 'height': 664},
        'deviceScaleFactor': 3,
        'isMobile': true,
        'hasTouch': true,
        'defaultBrowserType': 'webkit',
      });
      // Fracionario continua fracionario.
      expect(deviceDescriptors['Pixel 7']!['deviceScaleFactor'], 2.625);
    });
  });

  group('javascript', () {
    test('should print the correct context options for custom settings', () {
      expect(
          _header(['--color-scheme=light'], JavaScriptLanguageGenerator(false)),
          contains('''const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({
    headless: false
  });
  const context = await browser.newContext({
    colorScheme: 'light'
  });'''));
    });

    test('should work with --http-credentials', () {
      expect(
          _header(['--http-credentials=user:pass'],
              JavaScriptLanguageGenerator(false)),
          contains('''  const context = await browser.newContext({
    httpCredentials: {
      password: 'pass',
      username: 'user'
    }
  });
  const page = await context.newPage();
  await page.goto('$_url');'''));
    });

    test('should print the correct context options when using a device', () {
      expect(_header(['--device=Pixel 5'], JavaScriptLanguageGenerator(false)),
          contains('''const { chromium, devices } = require('playwright');

(async () => {
  const browser = await chromium.launch({
    headless: false
  });
  const context = await browser.newContext({
    ...devices['Pixel 5'],
  });'''));
    });

    test(
        'should print the correct context options when using a device and '
        'additional options', () {
      // O dispositivo escolhe o motor: iPhone e WebKit, mesmo sem `-b`.
      expect(
          _header(['--color-scheme=light', '--device=iPhone 13'],
              JavaScriptLanguageGenerator(false)),
          contains('''const { webkit, devices } = require('playwright');

(async () => {
  const browser = await webkit.launch({
    headless: false
  });
  const context = await browser.newContext({
    ...devices['iPhone 13'],
    colorScheme: 'light'
  });'''));
    });

    test('should print save storageState', () {
      expect(
          _header(['--save-storage=/tmp/save.json'],
              JavaScriptLanguageGenerator(false)),
          endsWith('''
  // ---------------------
  await context.storageState({ path: '/tmp/save.json' });
  await context.close();
  await browser.close();
})();'''));
    });

    test('should print load/save storageState', () {
      expect(
          _header(['--load-storage=/tmp/load.json'],
              JavaScriptLanguageGenerator(false)),
          contains('''  const context = await browser.newContext({
    storageState: '/tmp/load.json'
  });'''));
    });

    test('should print load storageState (test runner)', () {
      expect(
          _header(['--load-storage=/tmp/load.json'],
              JavaScriptLanguageGenerator(true)),
          startsWith('''import { test, expect } from '@playwright/test';

test.use({
  storageState: '/tmp/load.json'
});

test('test', async ({ page }) => {'''));
    });

    test('test runner: device and additional options', () {
      expect(
          _header(['--color-scheme=light', '--device=iPhone 13'],
              JavaScriptLanguageGenerator(true)),
          startsWith(
              '''import { test, expect, devices } from '@playwright/test';

test.use({
  ...devices['iPhone 13'],
  colorScheme: 'light'
});

test('test', async ({ page }) => {'''));
    });

    test('should generate routeFromHAR with --save-har and --save-har-glob',
        () {
      expect(
          _header(['--save-har=/tmp/har.har', '--save-har-glob=**/*.js'],
              JavaScriptLanguageGenerator(true)),
          contains('''test('test', async ({ page }) => {
  await page.routeFromHAR('$_harLiteral', {
    url: '**/*.js'
  });'''));
    });
  });

  group('python', () {
    test('should print the correct context options for custom settings', () {
      expect(
          _header(
              ['--color-scheme=light'], PythonLanguageGenerator(false, false)),
          contains('''def run(playwright: Playwright) -> None:
    browser = playwright.chromium.launch(headless=False)
    context = browser.new_context(color_scheme="light")'''));
    });

    test('should print the correct context options when using a device', () {
      expect(
          _header(['--device=Pixel 5'], PythonLanguageGenerator(false, false)),
          contains(
              '    context = browser.new_context(**playwright.devices["Pixel 5"])'));
    });

    test(
        'should print the correct context options when using a device and '
        'additional options', () {
      expect(
          _header(['--color-scheme=light', '--device=iPhone 13'],
              PythonLanguageGenerator(false, false)),
          contains('''    browser = playwright.webkit.launch(headless=False)
    context = browser.new_context(**playwright.devices["iPhone 13"], color_scheme="light")'''));
    });

    test('should print load/save storage_state', () {
      expect(
          _header(['--load-storage=/tmp/load.json'],
              PythonLanguageGenerator(false, false)),
          contains('    context = browser.new_context('
              'storage_state="/tmp/load.json")'));
    });

    test('pytest: device and lang', () {
      expect(
          _header(['--device=iPhone 13', '--lang=en-US'],
              PythonLanguageGenerator(false, true)),
          contains('''@pytest.fixture(scope="session")
def browser_context_args(browser_context_args, playwright):
    return {**playwright.devices["iPhone 13"], "locale": "en-US"}'''));
    });

    test('should work with --save-har and --save-har-glob', () {
      expect(
          _header(['--save-har=/tmp/har.har', '--save-har-glob=**/*.js'],
              PythonLanguageGenerator(true, false)),
          contains('context.route_from_har("$_harLiteral", url="**/*.js")'));
    });
  });

  group('java', () {
    test('should print the correct context options for custom settings', () {
      expect(
          _header(['--color-scheme=light'], JavaLanguageGenerator('library')),
          contains(
              '''BrowserContext context = browser.newContext(new Browser.NewContextOptions()
        .setColorScheme(ColorScheme.LIGHT));'''));
    });

    test(
        'should print the correct context options when using a device and '
        'additional options', () {
      final ua = devices['iPhone 13']!.userAgent;
      expect(
          _header(['--color-scheme=light', '--device=iPhone 13'],
              JavaLanguageGenerator('library')),
          contains(
              '''BrowserContext context = browser.newContext(new Browser.NewContextOptions()
        .setColorScheme(ColorScheme.LIGHT)
        .setDeviceScaleFactor(3)
        .setHasTouch(true)
        .setIsMobile(true)
        .setUserAgent("$ua")
        .setViewportSize(390, 664));'''));
    });
  });

  group('csharp', () {
    test('should print the correct context options for custom settings', () {
      expect(
          _header([
            '--color-scheme=dark',
            '--geolocation=37.819722,-122.478611',
            '--lang=es',
            '--proxy-server=http://127.0.0.1:3128',
            '--timezone=Europe/Rome',
            '--user-agent=hardkodemium',
            '--viewport-size=1280,720',
          ], CSharpLanguageGenerator('library')),
          contains('''
using var playwright = await Playwright.CreateAsync();
await using var browser = await playwright.Chromium.LaunchAsync(new()
{
    Headless = false,
    Proxy = new()
    {
        Server = "http://127.0.0.1:3128",
    },
});
var context = await browser.NewContextAsync(new()
{
    ColorScheme = ColorScheme.Dark,
    Geolocation = new()
    {
        Latitude = 37.819722m,
        Longitude = -122.478611m,
    },
    Locale = "es",
    Permissions = new[] { "geolocation" },
    TimezoneId = "Europe/Rome",
    UserAgent = "hardkodemium",
    ViewportSize = new()
    {
        Height = 720,
        Width = 1280,
    },
});'''));
    });

    test('should print the correct context options when using a device', () {
      expect(_header(['--device=Pixel 5'], CSharpLanguageGenerator('library')),
          contains('''
var context = await browser.NewContextAsync(playwright.Devices["Pixel 5"]);'''));
    });
  });

  group('dart', () {
    test('library: device and additional options', () {
      expect(
          _header(['--color-scheme=light', '--device=iPhone 13'],
              DartLanguageGenerator(DartLanguageMode.library)),
          '''import 'package:playwright/playwright.dart';

Future<void> main() async {
  final playwright = await Playwright.create();
  final browser = await playwright.webkit.launch(headless: false);
  final device = devices['iPhone 13']!;
  final context = await browser.newContext(viewport: device.viewport, userAgent: device.userAgent, deviceScaleFactor: device.deviceScaleFactor, isMobile: device.isMobile, hasTouch: device.hasTouch, colorScheme: 'light');
  final page = await context.newPage();
  await page.goto('$_url');

  // ---------------------
  await context.close();
  await browser.close();
}''');
    });

    test('library: an option on top of the device replaces its field', () {
      expect(
          _header(['--device=Pixel 5', '--viewport-size=800, 600'],
              DartLanguageGenerator(DartLanguageMode.library)),
          contains("  final device = devices['Pixel 5']!;\n"
              '  final context = await browser.newContext(userAgent: '
              'device.userAgent, deviceScaleFactor: device.deviceScaleFactor, '
              'isMobile: device.isMobile, hasTouch: device.hasTouch, '
              'viewport: (width: 800, height: 600));'));
    });

    test('library: custom settings, proxy and channel', () {
      expect(
          _header([
            '--channel=chrome',
            '--color-scheme=dark',
            '--geolocation=37.819722,-122.478611',
            '--lang=es',
            '--proxy-server=http://127.0.0.1:3128',
            '--proxy-bypass=.com,chromium.org',
            '--timezone=Europe/Rome',
            '--user-agent=hardkodemium',
            '--viewport-size=1280,720',
            '--http-credentials=admin:s3:cret',
          ], DartLanguageGenerator(DartLanguageMode.library)),
          contains("  final browser = await playwright.chromium.launch("
              "headless: false, channel: 'chrome', proxy: (server: "
              "'http://127.0.0.1:3128', bypass: '.com,chromium.org', "
              'username: null, password: null));\n'
              '  final context = await browser.newContext(viewport: '
              "(width: 1280, height: 720), userAgent: 'hardkodemium', "
              "locale: 'es', timezoneId: 'Europe/Rome', colorScheme: 'dark', "
              'geolocation: (latitude: 37.819722, longitude: -122.478611, '
              "accuracy: 0.0), permissions: ['geolocation'], httpCredentials: "
              "(username: 'admin', password: 's3:cret', origin: null));"));
    });

    test('test runner: options that fit go to PlaywrightTestOptions', () {
      expect(
          _header(['-b', 'ff', '--color-scheme=light', '--lang=pt-BR'],
              DartLanguageGenerator(DartLanguageMode.test)),
          '''import 'package:playwright_test/playwright_test.dart';

void main() {
  playwrightTest('test', (t) async {
    final page = t.page;

  }, options: const PlaywrightTestOptions(browsers: ['firefox'], locale: 'pt-BR', colorScheme: 'light'));
}''');
    });

    test('test runner: a device needs a context of its own', () {
      expect(
          _header(['--device=Pixel 5', '--save-storage=state.json'],
              DartLanguageGenerator(DartLanguageMode.test)),
          '''import 'dart:convert';
import 'dart:io';

import 'package:playwright_test/playwright_test.dart';

void main() {
  playwrightTest('test', (t) async {
    final device = devices['Pixel 5']!;
    final context = await t.browser.newContext(viewport: device.viewport, userAgent: device.userAgent, deviceScaleFactor: device.deviceScaleFactor, isMobile: device.isMobile, hasTouch: device.hasTouch);
    final page = await context.newPage();

    await File('state.json').writeAsString(jsonEncode(await context.storageState()));
    await context.close();
  });
}''');
    });

    test('--save-har: routeFromHAR replays it, with service workers blocked',
        () {
      // serviceWorkers is not a PlaywrightTestOptions field, so the test
      // makes the context itself, as it does for a device.
      expect(
          _header(['--save-har=/tmp/har.har', '--save-har-glob=**/*.js'],
              DartLanguageGenerator(DartLanguageMode.test)),
          '''import 'package:playwright_test/playwright_test.dart';

void main() {
  playwrightTest('test', (t) async {
    final context = await t.browser.newContext(serviceWorkers: 'block');
    final page = await context.newPage();
    await page.routeFromHAR('$_harLiteral', url: '**/*.js');

    await context.close();
  });
}''');
      expect(
          _header(['--save-har=/tmp/har.har'],
              DartLanguageGenerator(DartLanguageMode.library)),
          contains("  final context = await browser.newContext("
              "serviceWorkers: 'block');\n"
              "  await context.routeFromHAR('$_harLiteral');\n"));
    });

    test(
        'library: --ignore-https-errors, --load-storage, '
        '--block-service-workers', () {
      expect(
          _header([
            '--ignore-https-errors',
            '--load-storage=auth.json',
            '--block-service-workers',
          ], DartLanguageGenerator(DartLanguageMode.library)),
          contains('  final context = await browser.newContext('
              "ignoreHTTPSErrors: true, storageState: 'auth.json', "
              "serviceWorkers: 'block');"));
    });
  });

  group('resolveLaunchConfiguration', () {
    LaunchConfiguration resolve(List<String> args,
            {bool headless = false, String os = 'macos'}) =>
        resolveLaunchConfiguration(_parse(args),
            headless: headless, operatingSystem: os);

    test('aliases de -b', () {
      expect(resolve(['-b', 'cr']).browserName, 'chromium');
      expect(resolve(['-b', 'ff']).browserName, 'firefox');
      expect(resolve(['--browser=wk']).browserName, 'webkit');
    });

    test('o deviceScaleFactor do host so entra em modo headed', () {
      expect(resolve([]).contextOptions['deviceScaleFactor'], 2);
      expect(resolve([], os: 'linux').contextOptions['deviceScaleFactor'], 1);
      expect(resolve([], headless: true).contextOptions,
          isNot(contains('deviceScaleFactor')));
      // E nunca aparece no cabecalho.
      expect(resolve([]).presentedContextOptions,
          isNot(contains('deviceScaleFactor')));
    });

    test('WebKit no Linux perde hasTouch e isMobile', () {
      final options =
          resolve(['--device=iPhone 13'], os: 'linux').contextOptions;
      expect(options, isNot(contains('hasTouch')));
      expect(options, isNot(contains('isMobile')));
    });

    test('--viewport-size aceita espacos, como o + do JavaScript', () {
      expect(resolve(['--viewport-size=1280, 720']).contextOptions['viewport'],
          {'width': 1280, 'height': 720});
    });

    test('--timeout e o timeout padrao do contexto, em milissegundos', () {
      expect(resolve(['--timeout=1500']).timeout,
          const Duration(milliseconds: 1500));
      expect(resolve(['--timeout=0']).timeout, isNull);
      expect(resolve([]).timeout, isNull);
    });

    test('--save-har grava em modo minimal, com caminho absoluto', () {
      final har = resolve(['--save-har=out.har', '--save-har-glob=**/*.js'])
          .contextOptions['recordHar'] as Map;
      expect(har['mode'], 'minimal');
      expect(har['urlFilter'], '**/*.js');
      // path.resolve(process.cwd(), 'out.har'), with the platform's
      // separators.
      expect(har['path'], p.join(p.current, 'out.har'));
      expect(p.isAbsolute(har['path'] as String), isTrue);
    });

    test('mensagens de erro do upstream', () {
      expect(
          () => resolve(['--viewport-size=800']),
          _throwsFormat('Invalid viewport size format: use "width,height", '
              'for example --viewport-size="800,600"'));
      expect(
          () => resolve(['--geolocation=abc']),
          _throwsFormat('Invalid geolocation format, should be "lat,long". '
              'For example --geolocation="37.819722,-122.478611"'));
      expect(
          () => resolve(['--http-credentials=nopassword']),
          _throwsFormat('Invalid http credentials format: use '
              '"username:password", for example '
              '--http-credentials="admin:secret"'));
      expect(
          () => resolve(['--color-scheme=blue']),
          _throwsFormat(
              'Invalid color scheme, should be one of "light", "dark"'));
      expect(
          () => resolve(['--device=Nokia 3310']),
          throwsA(isA<FormatException>().having(
              (e) => e.message,
              'message',
              startsWith("Device descriptor not found: 'Nokia 3310', "
                  'available devices are:\n  "Desktop Chrome"'))));
    });

    test(
        '--ignore-https-errors, --load-storage e --block-service-workers '
        'viram opcoes do contexto, como no launchContext do upstream', () {
      expect(resolve(['--ignore-https-errors']).contextOptions,
          containsPair('ignoreHTTPSErrors', true));
      // O caminho fica como veio: o newContext le o arquivo, e o codigo
      // gerado aponta para o mesmo arquivo.
      expect(resolve(['--load-storage=state.json']).contextOptions,
          containsPair('storageState', 'state.json'));
      expect(resolve(['--block-service-workers']).contextOptions,
          containsPair('serviceWorkers', 'block'));
      expect(
          resolve([]).contextOptions,
          isNot(anyOf(contains('ignoreHTTPSErrors'), contains('storageState'),
              contains('serviceWorkers'))));
    });

    test('--save-har bloqueia os service workers, como o upstream', () {
      expect(resolve(['--save-har=out.har']).contextOptions,
          containsPair('serviceWorkers', 'block'));
    });
  });

  test('normalizeCodegenUrl segue o openPage do upstream', () {
    expect(normalizeCodegenUrl('example.com'), 'http://example.com');
    expect(normalizeCodegenUrl('https://example.com'), 'https://example.com');
    expect(normalizeCodegenUrl('about:blank'), 'about:blank');
    expect(normalizeCodegenUrl('pubspec.yaml'), startsWith('file:///'));
  });
}
