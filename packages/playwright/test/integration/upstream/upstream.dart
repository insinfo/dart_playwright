/// Harness for the specs ported one-to-one from upstream's `tests/page`.
///
/// Every ported file calls [upstreamSpec] once. It runs the spec's tests in
/// each engine, giving every test a fresh context and page, which is what
/// upstream's `page` fixture does. Test titles are upstream's, so a failure
/// here can be traced back to the `.spec.ts` it came from.
library;

import 'dart:async';
import 'dart:convert';

import 'package:playwright/playwright.dart';
import 'package:test/test.dart';

import 'upstream_server.dart';

export 'upstream_server.dart';

const kEngines = ['chromium', 'firefox', 'webkit'];

/// What a test body reaches through, in place of upstream's fixtures.
class PageFixture {
  final String browserName;
  late Playwright playwright;
  late UpstreamServer server;
  late Browser browser;
  late BrowserContext context;
  late Page page;

  PageFixture(this.browserName);

  bool get isChromium => browserName == 'chromium';
  bool get isFirefox => browserName == 'firefox';
  bool get isWebKit => browserName == 'webkit';

  /// Upstream's `page.$eval`: the first match, without waiting.
  Future<dynamic> evalOnSelector(String selector, String fn, [Object? arg]) =>
      frameEvalOnSelector(page.mainFrame(), selector, fn, arg);

  /// Upstream's `page.$$eval`: every match, without waiting.
  Future<dynamic> evalOnSelectorAll(String selector, String fn,
          [Object? arg]) =>
      frameEvalOnSelectorAll(page.mainFrame(), selector, fn, arg);

  /// The names upstream's specs use: `page.$eval` and friends.
  Future<dynamic> $eval(String selector, String fn, [Object? arg]) =>
      evalOnSelector(selector, fn, arg);
  Future<dynamic> $$eval(String selector, String fn, [Object? arg]) =>
      evalOnSelectorAll(selector, fn, arg);
  Future<ElementHandle?> $(String selector) =>
      page.mainFrame().querySelector(selector);
  Future<List<ElementHandle>> $$(String selector) =>
      page.mainFrame().querySelectorAll(selector);

  /// Upstream's `page.evaluate(fn, arg)`.
  Future<dynamic> evaluate(String fn, [Object? arg]) =>
      page.evaluate(withArg(fn, arg));
}

/// Upstream's `frame.$eval(selector, fn, arg)`: the first match, without
/// waiting, failing when there is none.
///
/// Built on [Locator.evaluateAll] rather than [Frame.evalOnSelector], which
/// in this port waits for the element the way a locator does.
Future<dynamic> frameEvalOnSelector(Frame frame, String selector, String fn,
    [Object? arg]) {
  final message = jsonEncode(
      'page.\$eval: Failed to find element matching selector "$selector"');
  return frame.locator(selector).evaluateAll(
      '(els, arg) => { if (!els.length) throw new Error($message); '
      'return ($fn)(els[0], arg); }',
      arg: arg);
}

/// Stand-in for upstream's `elementHandle.$$eval(selector, fn)`, which this
/// port does not have (API ausente: ElementHandle.$/$$/$eval/$$eval).
///
/// It runs the port's own selector engine scoped to the handle, which is what
/// the missing API would do, so the specs about selector scoping still test
/// the engine. [root] maps the handle to the query root, for upstream's
/// handles to shadow roots.
Future<dynamic> handleEvalAll(ElementHandle handle, String selector, String fn,
    {String root = 'h => h'}) {
  final parts = jsonEncode(Selectors.parse(selector).parts);
  return handle.evaluate('(h) => { const r = ($root)(h); '
      'return ($fn)(window.__pwDart.queryAll($parts, r)); }');
}

/// Stand-in for `elementHandle.$eval(selector, fn)`; null when nothing
/// matches (upstream throws, and `elementHandle.$` returns null).
Future<dynamic> handleEval(ElementHandle handle, String selector, String fn,
        {String root = 'h => h'}) =>
    handleEvalAll(
        handle, selector, '(els) => els.length ? ($fn)(els[0]) : null',
        root: root);

/// Upstream's `frame.$$eval(selector, fn, arg)`.
Future<dynamic> frameEvalOnSelectorAll(Frame frame, String selector, String fn,
        [Object? arg]) =>
    frame.locator(selector).evaluateAll(fn, arg: arg);

/// Upstream's `frame.$(selector)`: null when nothing matches.
Future<ElementHandle?> frameQuerySelector(Frame frame, String selector) =>
    frame.querySelector(selector);

/// `fn` called with [arg] inlined, for evaluate calls that take no argument.
String withArg(String fn, Object? arg) =>
    arg == null ? fn : '() => ($fn)(${jsonEncode(arg)})';

/// Declares an upstream spec, once per engine.
void upstreamSpec(String specName, void Function(PageFixture t) body,
    {Timeout timeout = const Timeout(Duration(seconds: 45))}) {
  group(specName, () {
    late Playwright playwright;
    late UpstreamServer server;

    setUpAll(() async {
      server = await UpstreamServer.start();
      playwright = await Playwright.create();
    });

    tearDownAll(() async {
      await server.stop();
    });

    for (final browserName in kEngines) {
      group('[$browserName]', () {
        final t = PageFixture(browserName);
        var launched = false;
        var contextOpen = false;

        setUpAll(() async {
          t.playwright = playwright;
          t.server = server;
          t.browser = switch (browserName) {
            'chromium' => await playwright.chromium.launch(headless: true),
            'firefox' => await playwright.firefox.launch(headless: true),
            _ => await playwright.webkit.launch(headless: true),
          };
          launched = true;
        });

        setUp(() async {
          // Upstream's fixtures default to a 1280x720 viewport; the port does not
          // emulate one unless asked.
          t.context =
              await t.browser.newContext(viewport: (width: 1280, height: 720));
          contextOpen = true;
          t.page = await t.context.newPage();
        });

        tearDown(() async {
          server.reset();
          if (contextOpen) {
            contextOpen = false;
            await t.context
                .close()
                .timeout(const Duration(seconds: 10), onTimeout: () {});
          }
        });

        tearDownAll(() async {
          if (launched) await t.browser.close();
        });

        body(t);
      }, timeout: timeout);
    }
  });
}

/// Runs [body] and returns what it threw, or fails when it did not throw.
/// Upstream's `.catch(e => e)`.
Future<Object> catchError(Future<void> Function() body) async {
  try {
    await body();
  } catch (error) {
    return error;
  }
  fail('Expected an error, but the call succeeded');
}

/// The message of an error caught by [catchError], as upstream's
/// `error.message` reads it.
String messageOf(Object error) => '$error';

// --------------------------------------------------------------- assertions

const _kAssertionTimeout = Duration(seconds: 5);

/// Upstream's web-first `expect(locator)`.
LocatorExpect expectLocator(Locator locator,
        {Duration timeout = _kAssertionTimeout}) =>
    LocatorExpect(locator, timeout, false);

String _normalizeWhiteSpace(String s) =>
    s.replaceAll(RegExp(r'[​­]'), '').trim().replaceAll(RegExp(r'\s+'), ' ');

class LocatorExpect {
  final Locator _locator;
  final Duration _timeout;
  final bool _isNot;

  LocatorExpect(this._locator, this._timeout, this._isNot);

  LocatorExpect get not => LocatorExpect(_locator, _timeout, !_isNot);

  Future<void> _poll(
      String what, Future<(bool, String)> Function() probe) async {
    final deadline = DateTime.now().add(_timeout);
    var last = '(never evaluated)';
    while (true) {
      try {
        final (ok, actual) = await probe();
        last = actual;
        if (ok != _isNot) return;
      } on StrictModeViolation {
        rethrow;
      } on InvalidSelectorError {
        rethrow;
      } on ArgumentError {
        rethrow;
      } catch (error) {
        last = 'error: $error';
      }
      if (!DateTime.now().isBefore(deadline)) {
        fail('expect($_locator)${_isNot ? '.not' : ''}.$what failed.\n'
            'Received: $last');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  bool _textMatches(Object expected, String actual) {
    if (expected is RegExp) return expected.hasMatch(actual);
    return _normalizeWhiteSpace(actual) ==
        _normalizeWhiteSpace(expected.toString());
  }

  Future<List<String>> _texts() async {
    final texts =
        await _locator.evaluateAll('els => els.map(e => e.textContent || "")');
    return (texts as List).map((e) => '$e').toList();
  }

  /// `toHaveText(string | RegExp | Array)`.
  Future<void> toHaveText(Object expected) async {
    if (expected is List) {
      return _poll(
          'toHaveText(${jsonEncode(expected.map((e) => '$e').toList())})',
          () async {
        final texts = await _texts();
        final ok = texts.length == expected.length &&
            [
              for (var i = 0; i < texts.length; i++)
                _textMatches(expected[i] as Object, texts[i])
            ].every((e) => e);
        return (ok, jsonEncode(texts.map(_normalizeWhiteSpace).toList()));
      });
    }
    return _poll('toHaveText($expected)', () async {
      final text = await _locator.textContent(
          timeout: const Duration(milliseconds: 500));
      return (_textMatches(expected, text), '"${_normalizeWhiteSpace(text)}"');
    });
  }

  /// `toContainText(string | RegExp)`.
  Future<void> toContainText(Object expected) =>
      _poll('toContainText($expected)', () async {
        final text = _normalizeWhiteSpace(await _locator.textContent(
            timeout: const Duration(milliseconds: 500)));
        final ok = expected is RegExp
            ? expected.hasMatch(text)
            : text.contains(_normalizeWhiteSpace('$expected'));
        return (ok, '"$text"');
      });

  Future<void> toHaveCount(int count) => _poll('toHaveCount($count)', () async {
        final actual = await _locator.count();
        return (actual == count, '$actual');
      });

  Future<void> toHaveAttribute(String name, [Object? value]) =>
      _poll('toHaveAttribute($name, $value)', () async {
        final actual = await _locator.getAttribute(name,
            timeout: const Duration(milliseconds: 500));
        if (actual == null) return (false, 'absent');
        final ok = value == null ||
            (value is RegExp ? value.hasMatch(actual) : actual == '$value');
        return (ok, '"$actual"');
      });

  Future<void> toHaveId(String id) => _poll('toHaveId($id)', () async {
        final actual = await _locator.evaluate('e => e.id',
            timeout: const Duration(milliseconds: 500));
        return (actual == id, '"$actual"');
      });

  /// `toHaveClass(string | RegExp)`: a string matches the whole attribute.
  Future<void> toHaveClass(Object expected) =>
      _poll('toHaveClass($expected)', () async {
        final actual = await _locator.getAttribute('class',
                timeout: const Duration(milliseconds: 500)) ??
            '';
        final ok = expected is RegExp
            ? expected.hasMatch(actual)
            : _normalizeWhiteSpace(actual) == '$expected';
        return (ok, '"$actual"');
      });

  Future<void> toHaveValue(Object expected) =>
      _poll('toHaveValue($expected)', () async {
        final actual = await _locator.inputValue(
            timeout: const Duration(milliseconds: 500));
        final ok = expected is RegExp
            ? expected.hasMatch(actual)
            : actual == '$expected';
        return (ok, '"$actual"');
      });

  Future<void> toBeVisible() => _poll('toBeVisible()', () async {
        final v = await _locator.isVisible();
        return (v, v ? 'visible' : 'hidden');
      });

  Future<void> toBeHidden() => _poll('toBeHidden()', () async {
        final v = await _locator.isHidden();
        return (v, v ? 'hidden' : 'visible');
      });

  Future<void> toBeChecked() => _poll('toBeChecked()', () async {
        final v = await _locator.isChecked(
            timeout: const Duration(milliseconds: 500));
        return (v, v ? 'checked' : 'unchecked');
      });

  Future<void> toBeAttached() => _poll('toBeAttached()', () async {
        final n = await _locator.count();
        return (n > 0, '$n element(s)');
      });

  Future<void> toBeFocused() => _poll('toBeFocused()', () async {
        final v = await _locator.evaluate(
            'e => e.ownerDocument.activeElement === e',
            timeout: const Duration(milliseconds: 500));
        return (v == true, v == true ? 'focused' : 'not focused');
      });
}
