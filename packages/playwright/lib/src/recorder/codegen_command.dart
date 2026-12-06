// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/cli/program.ts, the `codegen`
// command and `commandWithOpenOptions`, and
// packages/playwright-core/src/cli/browserActions.ts, `launchContext`,
// `openPage` and `codegen`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/args.dart';
import 'package:playwright_isomorphic/command_runner.dart';
import 'package:playwright_isomorphic/path.dart' as p;
import 'package:playwright_isomorphic/playwright_isomorphic.dart';

import '../../playwright.dart';
import 'device_descriptors.dart';
import 'recorder.dart';
import 'recorder_app.dart';
import 'recorder_types.dart';
import 'throttled_file.dart';

/// `playwright codegen [url]`: opens a browser, records what the user does and
/// prints the code.
///
/// The default generator is the Dart one, because Dart is the only binding
/// this repository has; `--target` selects any of the others.
///
/// Difference from upstream: upstream opens a second browser window with the
/// recorder user interface, where the code appears and the language can be
/// switched. This port has no web application base yet, so the code goes to
/// the terminal instead — one line per action as it is recorded, and the whole
/// file when the browser closes. `--output` mirrors the file to disk while
/// recording, which is what an editor can watch.
class CodegenCommand extends Command<void> {
  @override
  String get name => 'codegen';

  @override
  String get description => 'open page and generate code for user actions';

  @override
  String get invocation => 'playwright codegen [url]';

  CodegenCommand() {
    argParser
      ..addOption('output',
          abbr: 'o', help: 'saves the generated script to a file')
      ..addOption('target',
          help: 'language to generate',
          allowed: generatorIds(),
          defaultsTo: 'dart-test')
      ..addOption('test-id-attribute',
          help: 'use the specified attribute to generate data test ID '
              'selectors',
          defaultsTo: 'data-testid');
    addOpenOptions(argParser);
    argParser
      ..addFlag('headless',
          help: 'Run the browser headless; only useful for tests',
          negatable: false)
      ..addFlag('quiet',
          help: 'Do not print each action as it is recorded', negatable: false);
  }

  @override
  Future<void> run() async {
    final args = argResults!;
    final headless = args['headless'] as bool ||
        (Platform.environment['PWTEST_CLI_HEADLESS'] ?? '').isNotEmpty;
    final options = OpenOptions.fromArgResults(args);
    // A malformed option is a usage error, reported before any browser
    // starts.
    try {
      resolveLaunchConfiguration(options, headless: headless);
    } on FormatException catch (error) {
      usageException(error.message);
    }
    // Upstream's test hook: the recording ends by itself after this many
    // milliseconds, which is how a test drives the command end to end.
    final exitAfter = int.tryParse(
        Platform.environment['PWTEST_CLI_EXIT_AFTER_TIMEOUT'] ?? '');

    final code = await runCodegen(
      options: options,
      target: args['target'] as String,
      url: args.rest.isEmpty ? null : args.rest.first,
      outputPath: args['output'] as String?,
      testIdAttributeName: args['test-id-attribute'] as String,
      headless: headless,
      quiet: args['quiet'] as bool,
      exitAfter: exitAfter == null ? null : Duration(milliseconds: exitAfter),
    );

    stdout
      ..writeln()
      ..writeln(code);
  }
}

/// Adds the options upstream's `commandWithOpenOptions` gives `open`,
/// `codegen`, `screenshot` and `pdf`.
void addOpenOptions(ArgParser parser) {
  parser
    ..addOption('browser',
        abbr: 'b',
        help: 'browser to use, one of cr, chromium, ff, firefox, wk, webkit',
        allowed: _browserAliases.keys,
        defaultsTo: 'chromium')
    ..addFlag('block-service-workers',
        help: 'block service workers', negatable: false)
    ..addOption('channel',
        help: 'Chromium distribution channel, "chrome", "chrome-beta", '
            '"msedge-dev", etc')
    ..addOption('color-scheme',
        help: 'emulate preferred color scheme, "light" or "dark"')
    ..addOption('device', help: 'emulate device, for example  "iPhone 13"')
    ..addOption('geolocation',
        help: 'specify geolocation coordinates, for example '
            '"37.819722,-122.478611"')
    ..addOption('http-credentials',
        help: 'specify HTTP authentication credentials as '
            '"username:password", for example --http-credentials="admin:secret"')
    ..addFlag('ignore-https-errors',
        help: 'ignore https errors', negatable: false)
    ..addOption('load-storage',
        help: 'load context storage state from the file, previously saved '
            'with --save-storage')
    ..addOption('lang', help: 'specify language / locale, for example "en-GB"')
    ..addOption('proxy-server',
        help: 'specify proxy server, for example "http://myproxy:3128" or '
            '"socks5://myproxy:8080"')
    ..addOption('proxy-bypass',
        help: 'comma-separated domains to bypass proxy, for example '
            '".com,chromium.org,.domain.com"')
    ..addOption('save-har',
        help: 'save HAR file with all network activity at the end')
    ..addOption('save-har-glob',
        help: 'filter entries in the HAR by matching url against this glob '
            'pattern')
    ..addOption('save-storage',
        help: 'save context storage state at the end, for later use with '
            '--load-storage')
    ..addOption('save-trace',
        help: 'record a trace for the session and save it to a file')
    ..addOption('timezone',
        help: 'time zone to emulate, for example "Europe/Rome"')
    ..addOption('timeout',
        help: 'timeout for Playwright actions in milliseconds, no timeout by '
            'default')
    ..addOption('user-agent', help: 'specify user agent string')
    ..addOption('user-data-dir',
        help: 'use the specified user data directory instead of a new '
            'context')
    ..addOption('viewport-size',
        help: 'specify browser viewport size in pixels, for example '
            '"1280, 720"');
}

const Map<String, String> _browserAliases = {
  'cr': 'chromium',
  'chromium': 'chromium',
  'ff': 'firefox',
  'firefox': 'firefox',
  'wk': 'webkit',
  'webkit': 'webkit',
};

/// Upstream's `Options` of `browserActions.ts`: the raw text of every open
/// option, before any of it is interpreted.
class OpenOptions {
  final String browser;
  final String? channel;
  final String? colorScheme;
  final String? device;
  final String? geolocation;
  final String? httpCredentials;
  final bool ignoreHttpsErrors;
  final String? lang;
  final String? loadStorage;
  final String? proxyServer;
  final String? proxyBypass;
  final bool blockServiceWorkers;
  final String? saveHar;
  final String? saveHarGlob;
  final String? saveStorage;

  /// Not in today's upstream, which dropped it when the recorder started
  /// tracing itself; kept from the earlier `program.ts`, where it started
  /// tracing with screenshots and snapshots and saved the archive at the end.
  final String? saveTrace;
  final String? timeout;
  final String? timezone;
  final String? viewportSize;
  final String? userAgent;
  final String? userDataDir;

  const OpenOptions({
    this.browser = 'chromium',
    this.channel,
    this.colorScheme,
    this.device,
    this.geolocation,
    this.httpCredentials,
    this.ignoreHttpsErrors = false,
    this.lang,
    this.loadStorage,
    this.proxyServer,
    this.proxyBypass,
    this.blockServiceWorkers = false,
    this.saveHar,
    this.saveHarGlob,
    this.saveStorage,
    this.saveTrace,
    this.timeout,
    this.timezone,
    this.viewportSize,
    this.userAgent,
    this.userDataDir,
  });

  factory OpenOptions.fromArgResults(ArgResults args) => OpenOptions(
        browser: args['browser'] as String,
        channel: args['channel'] as String?,
        colorScheme: args['color-scheme'] as String?,
        device: args['device'] as String?,
        geolocation: args['geolocation'] as String?,
        httpCredentials: args['http-credentials'] as String?,
        ignoreHttpsErrors: args['ignore-https-errors'] as bool,
        lang: args['lang'] as String?,
        loadStorage: args['load-storage'] as String?,
        proxyServer: args['proxy-server'] as String?,
        proxyBypass: args['proxy-bypass'] as String?,
        blockServiceWorkers: args['block-service-workers'] as bool,
        saveHar: args['save-har'] as String?,
        saveHarGlob: args['save-har-glob'] as String?,
        saveStorage: args['save-storage'] as String?,
        saveTrace: args['save-trace'] as String?,
        timeout: args['timeout'] as String?,
        timezone: args['timezone'] as String?,
        viewportSize: args['viewport-size'] as String?,
        userAgent: args['user-agent'] as String?,
        userDataDir: args['user-data-dir'] as String?,
      );
}

/// What `launchContext` works out from [OpenOptions] before touching a
/// browser: which engine, the launch options and the context options, in the
/// JSON shape upstream's generators print.
///
/// Split from the launch itself so that the header a set of flags produces can
/// be checked without a browser.
class LaunchConfiguration {
  /// `chromium`, `firefox` or `webkit`.
  final String browserName;

  final String? channel;
  final ProxySettings? proxy;

  /// The context options the session runs with, upstream's
  /// `BrowserContextOptions` as a map.
  final Map<String, Object?> contextOptions;

  /// The default action and navigation timeout of the session's context,
  /// null for upstream's "no timeout", which is what codegen runs with when
  /// `--timeout` is absent or 0.
  final Duration? timeout;

  final String? deviceName;
  final String? saveStorage;
  final String? saveTrace;
  final String? userDataDir;

  const LaunchConfiguration({
    required this.browserName,
    this.channel,
    this.proxy,
    required this.contextOptions,
    this.timeout,
    this.deviceName,
    this.saveStorage,
    this.saveTrace,
    this.userDataDir,
  });

  /// The launch options as the generated header shows them.
  ///
  /// Upstream drops `headless`, `executablePath` and `handleSIGINT` here and
  /// the recorder puts `headless: false` back in front.
  Map<String, Object?> get presentedLaunchOptions => {
        'headless': false,
        if (channel != null) 'channel': channel,
        if (proxy != null)
          'proxy': {
            'server': proxy!.server,
            if (proxy!.bypass != null) 'bypass': proxy!.bypass,
          },
      };

  /// The context options as the generated header shows them: everything but
  /// the scale factor, which upstream sets for the headed window to look
  /// right and then omits "for presentation purpose".
  Map<String, Object?> get presentedContextOptions =>
      {...contextOptions}..remove('deviceScaleFactor');

  /// The options the generators are run with.
  LanguageGeneratorOptions get generatorOptions => LanguageGeneratorOptions(
        browserName: browserName,
        launchOptions: presentedLaunchOptions,
        contextOptions: presentedContextOptions,
        deviceName: deviceName,
        saveStorage: saveStorage,
      );
}

/// Upstream's `validateOptions`, `lookupBrowserType` and the option half of
/// `launchContext`.
///
/// [headless] decides whether the scale factor is forced to the host's, as
/// upstream does for a headed window; [operatingSystem] is
/// `Platform.operatingSystem` unless a test pins it. Throws [FormatException]
/// with upstream's message for a malformed option.
LaunchConfiguration resolveLaunchConfiguration(
  OpenOptions options, {
  bool headless = false,
  String? operatingSystem,
}) {
  final os = operatingSystem ?? Platform.operatingSystem;
  _validateOptions(options);

  var browserName = _browserAliases[options.browser];
  if (browserName == null) {
    throw FormatException('Unknown browser "${options.browser}", expected one '
        'of ${_browserAliases.keys.join(', ')}');
  }

  // Copy the device descriptor since we have to compare and modify the
  // options.
  final contextOptions = <String, Object?>{};
  if (options.device != null) {
    final device = devices[options.device]!;
    browserName = device.defaultBrowserType;
    contextOptions.addAll(deviceDescriptorToJson(device));
  }

  // In headful mode, use host device scale factor for things to look nice.
  // In headless, keep things the way it works in Playwright by default.
  // Assume high-dpi on MacOS. TODO: this is not perfect.
  if (!headless) contextOptions['deviceScaleFactor'] = os == 'macos' ? 2 : 1;

  // Work around the WebKit GTK scrolling issue.
  if (browserName == 'webkit' && os == 'linux') {
    contextOptions
      ..remove('hasTouch')
      ..remove('isMobile');
  }

  if (options.blockServiceWorkers) contextOptions['serviceWorkers'] = 'block';

  ProxySettings? proxy;
  if (options.proxyServer != null) {
    proxy = (
      server: options.proxyServer!,
      bypass: options.proxyBypass,
      username: null,
      password: null,
    );
  }

  if (options.viewportSize != null) {
    final parts = options.viewportSize!.split(',').map(_jsNumber).toList();
    if (parts.length < 2 || parts[0] == null || parts[1] == null) {
      throw const FormatException('Invalid viewport size format: use '
          '"width,height", for example --viewport-size="800,600"');
    }
    contextOptions['viewport'] = {
      'width': parts[0]!.toInt(),
      'height': parts[1]!.toInt(),
    };
  }

  if (options.geolocation != null) {
    final parts = options.geolocation!
        .split(',')
        .map((n) => double.tryParse(n.trim()))
        .toList();
    if (parts.length < 2 || parts[0] == null || parts[1] == null) {
      throw const FormatException('Invalid geolocation format, should be '
          '"lat,long". For example --geolocation="37.819722,-122.478611"');
    }
    contextOptions['geolocation'] = {
      'latitude': parts[0],
      'longitude': parts[1],
    };
    contextOptions['permissions'] = ['geolocation'];
  }

  if (options.httpCredentials != null) {
    final credentials = options.httpCredentials!;
    final separator = credentials.indexOf(':');
    if (separator == -1) {
      throw const FormatException('Invalid http credentials format: use '
          '"username:password", for example --http-credentials="admin:secret"');
    }
    contextOptions['httpCredentials'] = {
      'username': credentials.substring(0, separator),
      'password': credentials.substring(separator + 1),
    };
  }

  if (options.userAgent != null)
    contextOptions['userAgent'] = options.userAgent;
  if (options.lang != null) contextOptions['locale'] = options.lang;
  if (options.colorScheme != null) {
    contextOptions['colorScheme'] = options.colorScheme;
  }
  if (options.timezone != null) contextOptions['timezoneId'] = options.timezone;

  // Storage. Kept as the path, as upstream does: `newContext` reads the file
  // itself, and the generated code names the same file.
  if (options.loadStorage != null) {
    contextOptions['storageState'] = options.loadStorage;
  }

  if (options.ignoreHttpsErrors) contextOptions['ignoreHTTPSErrors'] = true;

  if (options.saveHar != null) {
    contextOptions['recordHar'] = {
      // path.resolve, as upstream: absolute and with the platform's separators.
      'path': p.normalize(p.absolute(options.saveHar!)),
      'mode': 'minimal',
      if (options.saveHarGlob != null) 'urlFilter': options.saveHarGlob,
    };
    // Upstream blocks service workers so their requests land in the HAR
    // rather than being answered by a worker the HAR never sees.
    contextOptions['serviceWorkers'] = 'block';
  }

  final timeout = options.timeout == null ? 0 : int.tryParse(options.timeout!);
  if (timeout == null) {
    throw FormatException('Invalid timeout "${options.timeout}": expected a '
        'number of milliseconds');
  }

  return LaunchConfiguration(
    browserName: browserName,
    channel: options.channel,
    proxy: proxy,
    contextOptions: contextOptions,
    timeout: timeout > 0 ? Duration(milliseconds: timeout) : null,
    deviceName: options.device,
    saveStorage: options.saveStorage,
    saveTrace: options.saveTrace,
    userDataDir: options.userDataDir,
  );
}

/// JavaScript's unary `+` on a string, which is what upstream parses the
/// viewport with: surrounding blanks are ignored and an empty string is 0.
num? _jsNumber(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return num.tryParse(trimmed);
}

void _validateOptions(OpenOptions options) {
  if (options.device != null && !devices.containsKey(options.device)) {
    final lines = [
      "Device descriptor not found: '${options.device}', available devices "
          'are:',
      for (final name in devices.keys) '  "$name"',
    ];
    throw FormatException(lines.join('\n'));
  }
  if (options.colorScheme != null &&
      !const ['light', 'dark'].contains(options.colorScheme)) {
    throw const FormatException(
        'Invalid color scheme, should be one of "light", "dark"');
  }
}

/// A context launched from a [LaunchConfiguration], and how to tear it down.
class _LaunchedContext {
  final Browser? browser;
  final BrowserContext context;
  final LaunchConfiguration configuration;
  var _closing = false;

  /// Every http(s) origin a page of the session navigated to.
  final Set<String> visitedOrigins = {};

  _LaunchedContext(this.browser, this.context, this.configuration);

  /// `context.storageState()`, completed with the localStorage of origins
  /// no page shows any more.
  ///
  /// Upstream's server reads those through temporary pages of its own. This
  /// port's `storageState()` only reads the pages that are open, and the
  /// session is saved after the user closed the last one, so the same
  /// temporary page is opened here: every request is answered with an empty
  /// document, so nothing reaches the network, and the context's storage for
  /// the origin is read from it.
  Future<Map<String, dynamic>> _storageState() async {
    final state = await context.storageState();
    final origins = [...?(state['origins'] as List?)];
    final known = {for (final o in origins) (o as Map)['origin']};
    final missing = visitedOrigins.where((o) => !known.contains(o)).toList();
    if (missing.isEmpty) return state;
    final page = await context.newPage();
    try {
      await page.route('**/*', (route) {
        route.fulfill(body: '<html></html>', contentType: 'text/html');
      });
      for (final origin in missing) {
        await page.goto(origin);
        final items = await page.evaluate('''() => {
          const items = [];
          for (let i = 0; i < localStorage.length; i++) {
            const name = localStorage.key(i);
            items.push({ name, value: localStorage.getItem(name) });
          }
          return items;
        }''') as List;
        if (items.isNotEmpty) {
          origins.add({'origin': origin, 'localStorage': items});
        }
      }
    } finally {
      await page.close();
    }
    return {...state, 'origins': origins};
  }

  /// Upstream's `closeBrowser`: we can come here more than once — the last
  /// page closing and the session deadline can both ask — so only the first
  /// call does anything. Storage and trace are saved while the context is
  /// still open; a HAR is written when its context closes, so the context is
  /// closed before the browser.
  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    if (!context.isClosed()) {
      final saveStorage = configuration.saveStorage;
      if (saveStorage != null) {
        try {
          final state = await _storageState();
          await File(saveStorage)
              .writeAsString(const JsonEncoder.withIndent('  ').convert(state));
        } catch (_) {
          // Upstream swallows this too: the browser may already be gone.
        }
      }
      final saveTrace = configuration.saveTrace;
      if (saveTrace != null) {
        try {
          await context.tracing.stop(path: saveTrace);
        } catch (_) {}
      }
      try {
        await context.close();
      } catch (_) {}
    }
    try {
      await browser?.close();
    } catch (_) {
      // Already gone because the user closed it.
    }
  }
}

Future<_LaunchedContext> _launchContext(
    Playwright playwright, LaunchConfiguration configuration,
    {required bool headless}) async {
  final browserType = switch (configuration.browserName) {
    'firefox' => playwright.firefox,
    'webkit' => playwright.webkit,
    _ => playwright.chromium,
  };
  final options = configuration.contextOptions;
  final viewport = options['viewport'] as Map?;
  final screen = options['screen'] as Map?;
  final geolocation = options['geolocation'] as Map?;
  final httpCredentials = options['httpCredentials'] as Map?;
  final recordHar = options['recordHar'] as Map?;
  final permissions = options['permissions'] as List?;

  // Without `--viewport-size` or `--device` the context gets the default
  // viewport, as upstream's codegen leaves `viewport` out.
  final contextViewport = viewport == null
      ? defaultViewport
      : (width: viewport['width'] as int, height: viewport['height'] as int);
  final contextScreen = screen == null
      ? null
      : (width: screen['width'] as int, height: screen['height'] as int);
  final contextGeolocation = geolocation == null
      ? null
      : (
          latitude: (geolocation['latitude'] as num).toDouble(),
          longitude: (geolocation['longitude'] as num).toDouble(),
          accuracy: 0.0,
        );
  final contextCredentials = httpCredentials == null
      ? null
      : (
          username: httpCredentials['username'] as String,
          password: httpCredentials['password'] as String,
          origin: null,
        );
  final contextHar = recordHar == null
      ? null
      : RecordHarOptions(
          path: recordHar['path'] as String,
          mode: HarMode.minimal,
          urlFilter: recordHar['urlFilter'],
        );
  final deviceScaleFactor = (options['deviceScaleFactor'] as num?)?.toDouble();

  Browser? browser;
  final BrowserContext context;
  if (configuration.userDataDir != null) {
    context = await browserType.launchPersistentContext(
      configuration.userDataDir!,
      headless: headless,
      channel: configuration.channel,
      proxy: configuration.proxy,
      handleSIGINT: false,
      viewport: contextViewport,
      screen: contextScreen,
      userAgent: options['userAgent'] as String?,
      locale: options['locale'] as String?,
      timezoneId: options['timezoneId'] as String?,
      colorScheme: options['colorScheme'] as String?,
      deviceScaleFactor: deviceScaleFactor,
      isMobile: options['isMobile'] as bool? ?? false,
      hasTouch: options['hasTouch'] as bool? ?? false,
      httpCredentials: contextCredentials,
      geolocation: contextGeolocation,
      permissions: permissions?.cast<String>(),
      recordHar: contextHar,
      ignoreHTTPSErrors: options['ignoreHTTPSErrors'] as bool? ?? false,
      serviceWorkers: options['serviceWorkers'] as String?,
    );
    // `launchPersistentContext` takes no storage state, upstream's included:
    // a persistent profile already is one. Upstream hands `--load-storage`
    // over anyway and the server ignores it; so does this.
  } else {
    browser = await browserType.launch(
      headless: headless,
      channel: configuration.channel,
      proxy: configuration.proxy,
      handleSIGINT: false,
    );
    context = await browser.newContext(
      viewport: contextViewport,
      screen: contextScreen,
      userAgent: options['userAgent'] as String?,
      locale: options['locale'] as String?,
      timezoneId: options['timezoneId'] as String?,
      colorScheme: options['colorScheme'] as String?,
      deviceScaleFactor: deviceScaleFactor,
      isMobile: options['isMobile'] as bool? ?? false,
      hasTouch: options['hasTouch'] as bool? ?? false,
      httpCredentials: contextCredentials,
      geolocation: contextGeolocation,
      permissions: permissions?.cast<String>(),
      recordHar: contextHar,
      storageState: options['storageState'],
      ignoreHTTPSErrors: options['ignoreHTTPSErrors'] as bool? ?? false,
      serviceWorkers: options['serviceWorkers'] as String?,
    );
  }
  // Upstream's `launchContext`: `--timeout` is the context's default for
  // actions and navigations alike, and without it there is no timeout at all
  // — a recording session waits on the person at the keyboard, not on a
  // test budget.
  final timeout = configuration.timeout ?? Duration.zero;
  context
    ..setDefaultTimeout(timeout)
    ..setDefaultNavigationTimeout(timeout);
  if (configuration.saveTrace != null) {
    await context.tracing.start(screenshots: true, snapshots: true);
  }
  return _LaunchedContext(browser, context, configuration);
}

/// Upstream's `openPage` rule for the URL argument: a path that exists is a
/// file, and anything without a scheme is taken as an `http://` address.
String normalizeCodegenUrl(String url) {
  if (File(url).existsSync()) return Uri.file(p.absolute(url)).toString();
  if (!url.startsWith('http') &&
      !url.startsWith('file://') &&
      !url.startsWith('about:') &&
      !url.startsWith('data:')) {
    return 'http://$url';
  }
  return url;
}

/// Runs one recording session and returns the generated source.
///
/// Split out of [CodegenCommand] so a test can drive it without the argument
/// parser. The session ends when the last page closes, when the browser goes
/// away, or when [exitAfter] passes — upstream's
/// `PWTEST_CLI_EXIT_AFTER_TIMEOUT`.
Future<String> runCodegen({
  OpenOptions options = const OpenOptions(),
  String target = 'dart-test',
  String? url,
  String? outputPath,
  String testIdAttributeName = 'data-testid',
  bool headless = false,
  bool quiet = false,
  bool isUnderTest = false,
  Duration? exitAfter,
  FutureOr<void> Function(Page page)? onReady,
}) async {
  final configuration = resolveLaunchConfiguration(options, headless: headless);
  final playwright = await Playwright.create();
  final launched =
      await _launchContext(playwright, configuration, headless: headless);
  final context = launched.context;

  final recorder = Recorder(
    context,
    language: generatorById(target).highlighter,
    testIdAttributeName: testIdAttributeName,
    isUnderTest: isUnderTest,
  );
  final collection = RecorderCollection(
    recorder: recorder,
    generatorId: target,
    options: configuration.generatorOptions,
    outputFile:
        outputPath == null ? null : ThrottledFile(p.absolute(outputPath)),
  );
  // Recording from the start, as upstream's `_showRecorder({mode:
  // 'recording'})` before `openPage`: the page the session opens — or the one
  // a persistent context already has — is the `newPage()` of the generated
  // library code, and an action reported while the recorder is off is lost.
  await recorder.setMode(RecorderMode.recording);
  await recorder.install();

  StreamSubscription<RecorderEvent>? printer;
  if (!quiet) {
    printer = collection.events.listen((event) {
      if (event.code.trim().isEmpty) return;
      final prefix = switch (event.kind) {
        RecorderEventKind.actionAdded => '',
        RecorderEventKind.actionUpdated => '~ ',
        RecorderEventKind.signalAdded => '~ ',
      };
      for (final line in event.code.trimRight().split('\n')) {
        stdout.writeln('$prefix$line');
      }
    });
  }

  // The session ends when the context goes away, or — as upstream does — when
  // its last page closes, which is what a user closing the window means. The
  // subscriptions are opened before anything can close, so a fast caller
  // cannot miss the event and hang until the deadline.
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final subscriptions = <StreamSubscription<Object?>>[
    context.onClose.listen((_) => finish()),
  ];
  void watchPage(Page page) {
    subscriptions.add(page.onFrameNavigated.listen((frame) {
      final uri = Uri.tryParse(frame.url());
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
        launched.visitedOrigins.add(uri.origin);
      }
    }));
    subscriptions.add(page.onClose.listen((_) {
      if (context.pages().every((page) => page.isClosed())) finish();
    }));
  }

  subscriptions.add(context.onPage.listen(watchPage));
  context.pages().forEach(watchPage);

  // A persistent context opens with a page already; reuse it, as upstream's
  // `openPage` does.
  final page = context.pages().isNotEmpty
      ? context.pages().first
      : await context.newPage();
  if (url != null) {
    await page.goto(normalizeCodegenUrl(url));
  }
  await onReady?.call(page);

  if (exitAfter != null) {
    await done.future.timeout(exitAfter, onTimeout: () {});
  } else {
    await done.future;
  }

  recorder.flushPendingActions();
  // Let the flushed action reach the collection before reading it: the
  // recorder hands actions over through a broadcast stream, which delivers on
  // the next microtask.
  await Future<void>.delayed(Duration.zero);

  final text = collection.generate().text;
  await printer?.cancel();
  for (final subscription in subscriptions) {
    await subscription.cancel();
  }
  await collection.dispose();
  await recorder.dispose();
  await launched.close();
  return text;
}
