// This generator has no upstream counterpart: Playwright ships no Dart
// binding, so nothing here is a translation. It follows the structure of the
// ported generators — same LanguageGenerator contract, same formatter, same
// action switch — and targets this port's own API: `package:playwright` for
// the library flavour and `package:playwright_test` for the test flavour.
//
// The output is meant to compile, not merely to read well: the test
// `dart_codegen_compiles_test.dart` writes a generated file into a temporary
// package and runs `dart analyze` over it.

import 'dart:convert';

import '../locator_generators.dart';
import 'actions.dart';
import 'javascript.dart' show JavaScriptFormatter;
import 'language.dart';
import 'types.dart';

/// Which flavour of Dart source to emit.
enum DartLanguageMode {
  /// A `package:test` file driven by `package:playwright_test` fixtures.
  test,

  /// A standalone `main()` that launches a browser itself.
  library,
}

/// Generates sources for this port's Dart API.
class DartLanguageGenerator implements LanguageGenerator {
  @override
  final String id;
  @override
  final String groupName = 'Dart';
  @override
  final String name;
  @override
  final Language highlighter = Languages.dart;

  final DartLanguageMode _mode;
  final Map<String, String> _pageAliases = <String, String>{};

  DartLanguageGenerator(DartLanguageMode mode)
      : id = mode == DartLanguageMode.test ? 'dart-test' : 'dart',
        name = mode == DartLanguageMode.test ? 'Test Runner' : 'Library',
        _mode = mode;

  bool get _isTest => _mode == DartLanguageMode.test;

  @override
  void reset() => _pageAliases.clear();

  String _pageAlias(String pageGuid) => _pageAliases.putIfAbsent(
      pageGuid, () => 'page${_pageAliases.isEmpty ? '' : _pageAliases.length}');

  @override
  String generateAction(
      ActionInContext actionInContext, LanguageGeneratorOptions options) {
    final action = actionInContext.action;
    // Resolve before the early return, so that pages are named in the order
    // they are opened.
    final pageAlias = _pageAlias(actionInContext.pageGuid);
    // In test mode the page comes from the fixture, so opening and closing it
    // is not the test's business.
    if (_isTest && (action is OpenPageAction || action is ClosesPageAction)) {
      return '';
    }

    final formatter = JavaScriptFormatter(_isTest ? 4 : 2);

    if (action is OpenPageAction) {
      formatter.add('final $pageAlias = await context.newPage();');
      if (action.url.isNotEmpty &&
          action.url != 'about:blank' &&
          action.url != 'chrome://newtab/') {
        formatter.add('await $pageAlias.goto(${_quote(action.url)});');
      }
      return formatter.format();
    }

    final subject = pageAlias;
    final signals = toSignalMap(actionInContext);

    if (signals.dialog != null) {
      // Dialogs are auto-dismissed unless something listens, so the listener
      // is what keeps the recorded run reproducible.
      formatter.add('$pageAlias.onDialog.listen((dialog) {\n'
          '  print(\'Dialog message: \${dialog.message}\');\n'
          '  dialog.dismiss().ignore();\n'
          '});');
    }

    if (signals.popup != null) {
      final popupAlias = _pageAlias(signals.popup!.popupPageGuid);
      formatter.add('final ${popupAlias}Future = $pageAlias.onPopup.first;');
    }
    if (signals.download != null) {
      final alias = signals.download!.downloadAlias;
      formatter
          .add('final download${alias}Future = $pageAlias.onDownload.first;');
    }

    formatter.add(_generateActionCall(subject, actionInContext));

    if (signals.popup != null) {
      final popupAlias = _pageAlias(signals.popup!.popupPageGuid);
      formatter.add('final $popupAlias = await ${popupAlias}Future;');
    }
    if (signals.download != null) {
      final alias = signals.download!.downloadAlias;
      formatter.add('final download$alias = await download${alias}Future;');
    }
    if (options.generateExpectSignal && signals.expect != null) {
      formatter.add(generateAction(
          expectSignalAction(actionInContext, signals.expect!), options));
    }

    return formatter.format();
  }

  String _generateActionCall(String subject, ActionInContext actionInContext) {
    final action = actionInContext.action;
    switch (action) {
      case OpenPageAction():
        throw StateError('Not reached');
      case ClosesPageAction():
        return 'await $subject.close();';
      case ClickAction():
        final method = action.clickCount == 2 ? 'dblclick' : 'click';
        final options = toClickOptionsForSourceCode(action);
        final args = <String>[];
        if (options.button != null)
          args.add('button: ${_quote(options.button!)}');
        if (options.clickCount != null && method == 'click') {
          args.add('clickCount: ${options.clickCount}');
        }
        if (options.position != null) {
          args.add('position: ${_position(options.position!)}');
        }
        // This port's click takes no modifiers, so they are recorded as a
        // comment rather than dropped silently.
        final modifiers = options.modifiers != null
            ? ' // modifiers: ${options.modifiers!.join('+')}'
            : '';
        return 'await $subject.${_asLocator(action.selector)}'
            '.$method(${args.join(', ')});$modifiers';
      case HoverAction():
        final args = action.position != null
            ? 'position: ${_position(action.position!)}'
            : '';
        return 'await $subject.${_asLocator(action.selector)}.hover($args);';
      case CheckAction():
        return 'await $subject.${_asLocator(action.selector)}.check();';
      case UncheckAction():
        return 'await $subject.${_asLocator(action.selector)}.uncheck();';
      case FillAction():
        return 'await $subject.${_asLocator(action.selector)}'
            '.fill(${_quote(action.text)});';
      case SetInputFilesAction():
        return 'await $subject.${_asLocator(action.selector)}.setInputFiles('
            '${_stringList(action.files)});';
      case PressAction():
        final modifiers = toKeyboardModifiers(action.modifiers);
        final shortcut = [...modifiers, action.key].join('+');
        return 'await $subject.${_asLocator(action.selector)}'
            '.press(${_quote(shortcut)});';
      case NavigateAction():
        return 'await $subject.goto(${_quote(action.url)});';
      case SelectAction():
        final value = action.options.length == 1
            ? _quote(action.options[0])
            : _stringList(action.options);
        return 'await $subject.${_asLocator(action.selector)}'
            '.selectOption($value);';
      case AssertTextAction():
        return '${_assertPrefix}await expectLocator($subject'
            '.${_asLocator(action.selector)})'
            '.${action.substring ? 'toContainText' : 'toHaveText'}'
            '(${_quote(action.text)});';
      case AssertCheckedAction():
        return '${_assertPrefix}await expectLocator($subject'
            '.${_asLocator(action.selector)})'
            '${action.checked ? '' : '.not'}.toBeChecked();';
      case AssertVisibleAction():
        return '${_assertPrefix}await expectLocator($subject'
            '.${_asLocator(action.selector)}).toBeVisible();';
      case AssertValueAction():
        final assertion = action.value.isNotEmpty
            ? 'toHaveValue(${_quote(action.value)})'
            : 'toBeEmpty()';
        return '${_assertPrefix}await expectLocator($subject'
            '.${_asLocator(action.selector)}).$assertion;';
      case AssertSnapshotAction():
        return '${_assertPrefix}await expectLocator($subject'
            '.${_asLocator(action.selector)}).toMatchAriaSnapshot('
            '${_quote(action.ariaSnapshot)});';
    }
  }

  /// Assertions live in `package:playwright_test`, so the library flavour
  /// comments them out the way upstream's JavaScript library flavour does.
  ///
  /// This is also why an aria snapshot is emitted as one escaped line rather
  /// than a triple quoted block: a block would spill past the `//` and stop
  /// compiling, and the formatter would re-indent its lines and change the
  /// snapshot itself.
  String get _assertPrefix => _isTest ? '' : '// ';

  String _asLocator(String selector) => asLocator(Languages.dart, selector);

  /// How the test flavour gets its page, decided by [generateHeader] and read
  /// back by [generateFooter] — the generator contract hands the footer only
  /// the storage path.
  var _ownTestContext = false;

  /// The `options:` argument of `playwrightTest`, empty when the defaults do.
  var _testOptionsArgument = '';

  @override
  String generateHeader(LanguageGeneratorOptions options) =>
      _isTest ? _generateTestHeader(options) : _generateLibraryHeader(options);

  String _imports(LanguageGeneratorOptions options, String package) {
    final storageImports = options.saveStorage != null
        ? "import 'dart:convert';\nimport 'dart:io';\n\n"
        : '';
    return "${storageImports}import 'package:$package/$package.dart';";
  }

  /// Upstream's test flavour puts the context options in `test.use()`. The
  /// Dart equivalent is `PlaywrightTestOptions`, which only carries a few of
  /// them; when the recording used anything else — a device, a user agent,
  /// geolocation — the test creates its own context from `t.browser` with the
  /// same arguments the library flavour passes, and closes it at the end.
  String _generateTestHeader(LanguageGeneratorOptions options) {
    final setup = _DartContextSetup.from(options);
    final fixtureArguments = setup.testOptionsArguments();
    _ownTestContext = fixtureArguments == null;
    final testOptions = [
      // There is no project configuration to pick the engine from, so a
      // recording made in another browser says which one.
      if (options.browserName != 'chromium')
        'browsers: [${_quote(options.browserName)}]',
      ...?fixtureArguments,
    ];
    _testOptionsArgument = testOptions.isEmpty
        ? ''
        : ', options: const PlaywrightTestOptions(${testOptions.join(', ')})';

    final formatter = JavaScriptFormatter();
    formatter.add('''
      ${_imports(options, 'playwright_test')}

      void main() {
        playwrightTest('test', (t) async {''');
    if (setup.unsupportedComment != null) {
      formatter.add(setup.unsupportedComment!);
    }
    if (_ownTestContext) {
      if (setup.deviceLine != null) formatter.add(setup.deviceLine!);
      formatter
        ..add('final context = await t.browser.newContext(${setup.arguments});')
        ..add('final page = await context.newPage();');
    } else {
      formatter.add('final page = t.page;');
    }
    if (setup.harLine != null) formatter.add(setup.harLine!('page'));
    return formatter.format();
  }

  String _generateLibraryHeader(LanguageGeneratorOptions options) {
    final setup = _DartContextSetup.from(options);
    final formatter = JavaScriptFormatter();
    formatter.add('''
      ${_imports(options, 'playwright')}

      Future<void> main() async {
        final playwright = await Playwright.create();
        final browser = await playwright.${options.browserName}.launch(${formatDartLaunchOptions(options.launchOptions)});''');
    if (setup.unsupportedComment != null) {
      formatter.add(setup.unsupportedComment!);
    }
    if (setup.deviceLine != null) formatter.add(setup.deviceLine!);
    formatter
        .add('final context = await browser.newContext(${setup.arguments});');
    if (setup.harLine != null) formatter.add(setup.harLine!('context'));
    return formatter.format();
  }

  @override
  String generateFooter(String? saveStorage) {
    if (_isTest) {
      final contextName = _ownTestContext ? 'context' : 't.context';
      final storageStateLine = saveStorage != null
          ? '\n    await File(${_quote(saveStorage)}).writeAsString('
              'jsonEncode(await $contextName.storageState()));'
          : '';
      final closeLine = _ownTestContext ? '\n    await context.close();' : '';
      return '$storageStateLine$closeLine\n  }$_testOptionsArgument);\n}';
    }
    final storageStateLine = saveStorage != null
        ? '\n  await File(${_quote(saveStorage)}).writeAsString('
            'jsonEncode(await context.storageState()));'
        : '';
    return '\n  // ---------------------$storageStateLine\n'
        '  await context.close();\n'
        '  await browser.close();\n'
        '}';
  }
}

/// The device fields `devices[name]` carries, in the order they are passed.
const List<String> _deviceFields = [
  'viewport',
  'userAgent',
  'deviceScaleFactor',
  'isMobile',
  'hasTouch',
];

/// The keys `PlaywrightTestOptions` of `package:playwright_test` takes.
const Set<String> _testOptionKeys = {
  'viewport',
  'locale',
  'timezoneId',
  'colorScheme',
  'hasTouch',
  'baseURL',
};

/// What the header needs to recreate the context the recording ran in.
///
/// Upstream spreads the device into the options object
/// (`...devices['iPhone 13']`). Dart has no spread for named arguments, so
/// the device is bound to a local and its fields are passed one by one; an
/// option the user set on top of the device replaces the field, exactly as a
/// later key wins in the JavaScript spread.
class _DartContextSetup {
  /// A comment naming the options that have no Dart spelling, if any.
  final String? unsupportedComment;

  /// The local the device descriptor is bound to, if there is a device.
  final String? deviceLine;

  /// The `newContext` arguments.
  final String arguments;

  /// Upstream replaces `recordHar` with `routeFromHAR` in the generated code:
  /// the recording wrote the HAR, and the generated code replays it. Given
  /// the receiver — `page` in the test flavour, `context` in the library one,
  /// as upstream's JavaScript generator does — it returns the line.
  final String Function(String receiver)? harLine;

  final Map<String, Object?> _rest;

  _DartContextSetup._(this.unsupportedComment, this.deviceLine, this.arguments,
      this.harLine, this._rest);

  factory _DartContextSetup.from(LanguageGeneratorOptions options) {
    final contextOptions = <String, Object?>{...options.contextOptions};
    final recordHar = contextOptions.remove('recordHar') as Map?;
    final deviceName = options.deviceName;
    final device = deviceName != null ? deviceDescriptors[deviceName] : null;
    final rest = device == null
        ? contextOptions
        : sanitizeDeviceOptions(device, contextOptions);
    rest.remove('defaultBrowserType');

    final unsupported = unsupportedDartContextOptions(rest);
    final unsupportedComment = unsupported.isEmpty
        ? null
        : "// Not supported by this port's newContext: "
            '${unsupported.join(', ')}';
    final args = <String>[];
    String? deviceLine;
    if (device != null) {
      deviceLine = 'final device = devices[${_quote(deviceName!)}]!;';
      for (final field in _deviceFields) {
        if (!rest.containsKey(field)) args.add('$field: device.$field');
      }
    }
    final formatted = formatDartContextOptions(rest);
    if (formatted.isNotEmpty) args.add(formatted);

    String Function(String receiver)? harLine;
    if (recordHar != null) {
      final url = recordHar['urlFilter'];
      final path = _quote('${recordHar['path']}');
      // The url filter is kept in both flavours, as the Java generator does;
      // upstream's JavaScript library flavour drops it, which replays more
      // than was recorded.
      final urlArgument = url is String ? ', url: ${_quote(url)}' : '';
      harLine =
          (receiver) => 'await $receiver.routeFromHAR($path$urlArgument);';
    }
    return _DartContextSetup._(
        unsupportedComment, deviceLine, args.join(', '), harLine, rest);
  }

  /// The `PlaywrightTestOptions` arguments that reproduce this context, or
  /// null when the test has to create the context itself.
  ///
  /// An option with no Dart spelling at all does not force a context of the
  /// test's own: `newContext` would leave it out too, and the comment names
  /// it either way.
  List<String>? testOptionsArguments() {
    if (deviceLine != null) return null;
    final supported = {
      for (final entry in _rest.entries)
        if (_formatDartContextOption(entry.key, entry.value) != null)
          entry.key: entry.value,
    };
    if (supported.keys.any((key) => !_testOptionKeys.contains(key))) {
      return null;
    }
    final formatted = formatDartContextOptions(supported);
    return formatted.isEmpty ? const [] : [formatted];
  }
}

String _quote(String text) => dartStringLiteral(text);

String _position(Point point) =>
    '(x: ${_double(point.x)}, y: ${_double(point.y)})';

/// This port's `position` is a record of doubles, so an integer coordinate
/// still has to be written as one.
String _double(num value) => value is int ? '$value.0' : '$value';

String _stringList(List<String> values) => '[${values.map(_quote).join(', ')}]';

/// This port's `ProxySettings` is a record, so every field is spelled out,
/// the absent ones as `null`.
String? _proxy(Object? value) {
  if (value is! Map || value['server'] is! String) return null;
  final args = ['server: ${_quote(value['server'] as String)}'];
  for (final key in const ['bypass', 'username', 'password']) {
    final field = value[key];
    args.add('$key: ${field is String ? _quote(field) : 'null'}');
  }
  return '(${args.join(', ')})';
}

/// The launch options this port's `BrowserType.launch` understands.
///
/// The recorder sends a JSON-ish map; only the keys the Dart API has are
/// printed, because an unknown named argument would not compile.
String formatDartLaunchOptions(Map<String, Object?> options) {
  final args = <String>[];
  if (options['headless'] is bool) args.add('headless: ${options['headless']}');
  if (options['channel'] is String) {
    args.add('channel: ${_quote(options['channel'] as String)}');
  }
  if (options['executablePath'] is String) {
    args.add('executablePath: ${_quote(options['executablePath'] as String)}');
  }
  final proxy = _proxy(options['proxy']);
  if (proxy != null) args.add('proxy: $proxy');
  return args.join(', ');
}

/// Formats one context option as a `Browser.newContext` argument, or returns
/// null when this port's `newContext` has no way to say it.
String? _formatDartContextOption(String key, Object? value) {
  switch (key) {
    case 'viewport':
      if (value is! Map) return null;
      return 'viewport: (width: ${value['width']}, height: ${value['height']})';
    case 'userAgent':
    case 'locale':
    case 'timezoneId':
    case 'colorScheme':
    case 'reducedMotion':
    case 'forcedColors':
    case 'downloadsPath':
    case 'baseURL':
      return value is String ? '$key: ${_quote(value)}' : null;
    case 'acceptDownloads':
    case 'isMobile':
    case 'hasTouch':
    case 'offline':
    case 'ignoreHTTPSErrors':
      return value is bool ? '$key: $value' : null;
    case 'serviceWorkers':
      return value is String ? 'serviceWorkers: ${_quote(value)}' : null;
    case 'storageState':
      // `newContext` takes the path of a saved state as well as the map, so
      // `--load-storage` stays a path in the generated code, as upstream's.
      return value is String ? 'storageState: ${_quote(value)}' : null;
    case 'deviceScaleFactor':
      return value is num ? 'deviceScaleFactor: ${_double(value)}' : null;
    case 'geolocation':
      if (value is! Map) return null;
      return 'geolocation: (latitude: '
          '${_double(value['latitude'] as num)}, longitude: '
          '${_double(value['longitude'] as num)}, accuracy: '
          '${_double((value['accuracy'] as num?) ?? 0)})';
    case 'permissions':
      return value is List
          ? 'permissions: ${_stringList(value.cast<String>())}'
          : null;
    case 'httpCredentials':
      if (value is! Map) return null;
      final origin = value['origin'];
      return 'httpCredentials: (username: '
          '${_quote('${value['username']}')}, password: '
          '${_quote('${value['password']}')}, origin: '
          '${origin is String ? _quote(origin) : 'null'})';
    case 'extraHTTPHeaders':
      if (value is! Map) return null;
      final entries = value.entries
          .map((e) => '${_quote('${e.key}')}: ${_quote('${e.value}')}')
          .join(', ');
      return 'extraHTTPHeaders: {$entries}';
    case 'proxy':
      final proxy = _proxy(value);
      return proxy == null ? null : 'proxy: $proxy';
  }
  return null;
}

/// The order the arguments are printed in.
const List<String> _contextOptionOrder = [
  'viewport',
  'userAgent',
  'locale',
  'timezoneId',
  'colorScheme',
  'reducedMotion',
  'forcedColors',
  'acceptDownloads',
  'downloadsPath',
  'isMobile',
  'hasTouch',
  'offline',
  'deviceScaleFactor',
  'geolocation',
  'permissions',
  'httpCredentials',
  'extraHTTPHeaders',
  'proxy',
  'baseURL',
  'ignoreHTTPSErrors',
  'storageState',
  'serviceWorkers',
];

/// The context options this port's `Browser.newContext` understands.
///
/// Options it does not are left out, because an unknown named argument would
/// not compile; [unsupportedDartContextOptions] names them.
String formatDartContextOptions(Map<String, Object?> options) {
  final args = <String>[];
  for (final key in _contextOptionOrder) {
    if (!options.containsKey(key)) continue;
    final formatted = _formatDartContextOption(key, options[key]);
    if (formatted != null) args.add(formatted);
  }
  return args.join(', ');
}

/// The options [formatDartContextOptions] leaves out, as `key: value`, so the
/// header can say what the recording ran with instead of dropping it
/// silently. Every option upstream's CLI produces has a spelling now; this
/// is for a map that carries something else, or a value of the wrong shape.
List<String> unsupportedDartContextOptions(Map<String, Object?> options) => [
      for (final entry in options.entries)
        if (_formatDartContextOption(entry.key, entry.value) == null)
          '${entry.key}: ${_formatUnsupported(entry.value)}',
    ];

String _formatUnsupported(Object? value) =>
    value is String ? _quote(value) : jsonEncode(value);
