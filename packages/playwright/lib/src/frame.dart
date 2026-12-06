import 'dart:async' as async;
import 'dart:convert';
import 'dart:io';

import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show evaluateSerialized, isSyntaxError, kEvaluationSerializerSource;
import 'package:playwright_core/src/server/core_element_handle.dart';
import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/core_page.dart';
import 'package:playwright_core/src/server/selectors.dart';
import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show constructURLBasedOnBaseURL;
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException, PlaywrightTimeoutException;

import 'element_handle.dart';
import 'instrumented.dart' show withApiName;
import 'js_handle.dart';
import 'locator.dart';
import 'navigation.dart';
import 'network.dart';
import 'page.dart';
import 'timeout_settings.dart';

/// A frame within a page.
///
/// Every frame has its own JavaScript execution context, so `evaluate` and the
/// locators created here run against that frame's document, not the page's.
abstract class Frame with LocatorFactory {
  /// The frame's name (the `name`/`id` of the owning `iframe`).
  String name();

  /// The frame's URL.
  String url();

  /// Parent frame, or null for the main frame.
  Frame? parentFrame();

  /// Child frames.
  List<Frame> childFrames();

  /// Whether the frame has been removed from the page.
  bool isDetached();

  /// The page containing this frame.
  Page page();

  // ------------------------------------------------------------ navigation

  /// Navigate this frame to [url]; see [Page.goto] for the result and the
  /// failures.
  Future<Response?> goto(String url,
      {WaitUntilState? waitUntil, Duration? timeout, String? referer});

  /// The frame's full HTML.
  Future<String> content();

  /// Replace this frame's document with [html].
  Future<void> setContent(String html,
      {WaitUntilState? waitUntil, Duration? timeout});

  /// The frame document's title.
  Future<String> title();

  /// The `iframe`/`frame` element that owns this frame, in its parent.
  ///
  /// Null for the main frame, and for a frame whose owner lives in a
  /// cross-origin document, which the page cannot reach.
  Future<ElementHandle?> frameElement();

  /// Add a `<script>` to the document and return its element.
  ///
  /// Exactly one of [url], [path] and [content] is used, in that order of
  /// preference. With [url] the call waits for the script to load and throws
  /// when it fails to; [path] is read here and inlined, with a `sourceURL`
  /// comment so devtools names it after the file. [type] is the script's
  /// `type`, `module` for an ES module.
  Future<ElementHandle> addScriptTag(
      {String? url, String? path, String? content, String? type});

  /// Add a stylesheet to the document — a `<link rel=stylesheet>` for [url],
  /// a `<style>` for [path] or [content] — and return its element once it
  /// has loaded.
  Future<ElementHandle> addStyleTag(
      {String? url, String? path, String? content});

  // ------------------------------------------------------------ evaluation

  /// Evaluate a JavaScript expression in this frame's context.
  ///
  /// When [expression] is a function, [arg] is passed to it, encoded as
  /// JSON.
  ///
  /// [world] runs it in the frame's utility world instead of the page's own,
  /// see [EvaluationWorld].
  Future<dynamic> evaluate(String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate a JavaScript expression in this frame, returning a handle.
  ///
  /// A primitive result comes back as a handle that carries its value.
  Future<JSHandle> evaluateHandle(String expression, {Object? arg});

  /// The first element matching [selector], or null.
  Future<ElementHandle?> querySelector(String selector);

  /// Every element matching [selector].
  Future<List<ElementHandle>> querySelectorAll(String selector);

  /// Evaluate [expression] with the first element matching [selector].
  ///
  /// Upstream's `$eval`; [arg] is the function's second argument.
  Future<dynamic> evalOnSelector(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Evaluate [expression] with the array of elements matching [selector].
  ///
  /// Upstream's `$$eval`; [arg] is the function's second argument.
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
      {Object? arg, EvaluationWorld? world});

  /// Dispatch a DOM event on the element matching [selector].
  Future<void> dispatchEvent(String selector, String type,
      {Map<String, dynamic>? eventInit,
      Duration? timeout,
      bool strict = false});

  // --------------------------------------------------------------- waiting

  /// Wait until [expression] is truthy in this frame and return a handle to
  /// that value.
  ///
  /// When [expression] is a function it is called with [arg] (serialized as
  /// for [evaluate], so it may hold handles). It runs in the page, on every
  /// animation frame when [polling] is null, and every [polling] otherwise. A
  /// predicate that throws fails the wait; a navigation only restarts it in
  /// the new document. A [timeout] of zero waits forever.
  Future<JSHandle> waitForFunction(String expression,
      {Object? arg, Duration? timeout, Duration? polling});

  /// Wait for this frame to reach a load state.
  Future<void> waitForLoadState(
      {WaitUntilState state = WaitUntilState.load, Duration? timeout});

  /// Wait for this frame to navigate; see [Page.waitForNavigation].
  Future<Response?> waitForNavigation(
      {Object? url, WaitUntilState? waitUntil, Duration? timeout});

  /// Wait until this frame URL matches [url], and the frame reaches
  /// [waitUntil] (`load` by default).
  ///
  /// [url] is a glob [String], a [RegExp] or a `bool Function(Uri)`; see
  /// [Page.route] for the glob dialect.
  Future<void> waitForURL(Object url,
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Wait until [selector] reaches [state] in this frame.
  ///
  /// Returns a handle to the element for the attached/visible states, and
  /// null for detached/hidden.
  Future<ElementHandle?> waitForSelector(String selector,
      {WaitForSelectorState state = WaitForSelectorState.visible,
      Duration? timeout,
      bool strict = false});

  /// Wait for [timeout] to elapse. See [Page.waitForTimeout].
  Future<void> waitForTimeout(Duration timeout);

  // --------------------------------------------------------------- actions

  /// Click an element in this frame.
  ///
  /// [modifiers] are the only modifier keys held during the click (the ones
  /// held before are restored afterwards); with [trial] only the
  /// actionability checks run. See [Locator.click].
  Future<void> click(String selector,
      {String button = 'left',
      int clickCount = 1,
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false,
      bool noWaitAfter = false});

  /// Double-click an element in this frame.
  Future<void> dblclick(String selector,
      {String button = 'left',
      Duration? delay,
      ({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Hover over an element in this frame.
  Future<void> hover(String selector,
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Tap an element in this frame. Needs `hasTouch: true` on the context.
  Future<void> tap(String selector,
      {({double x, double y})? position,
      List<String>? modifiers,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Fill an input in this frame.
  Future<void> fill(String selector, String text,
      {Duration? timeout, bool strict = false, bool force = false});

  /// Focus an element then press [key].
  Future<void> press(String selector, String key,
      {Duration? timeout, bool strict = false, bool noWaitAfter = false});

  /// Focus an element then type [text] character by character.
  Future<void> type(String selector, String text,
      {Duration? timeout, bool strict = false});

  /// Focus an element in this frame.
  Future<void> focus(String selector, {Duration? timeout, bool strict = false});

  /// Check a checkbox/radio in this frame. See [Locator.check].
  Future<void> check(String selector,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Uncheck a checkbox in this frame.
  Future<void> uncheck(String selector,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Check or uncheck a checkbox/radio in this frame.
  Future<void> setChecked(String selector, bool checked,
      {({double x, double y})? position,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  /// Select option(s) of a `<select>` in this frame.
  Future<List<String>> selectOption(String selector, dynamic value,
      {Duration? timeout, bool strict = false, bool force = false});

  /// Set the files of the `<input type=file>` matched by [selector]; see
  /// [Locator.setInputFiles] for what [files] may be.
  Future<void> setInputFiles(String selector, Object files,
      {Duration? timeout, bool strict = false});

  /// Drag the element matched by [source] onto the one matched by [target].
  /// See [Locator.dragTo].
  Future<void> dragAndDrop(String source, String target,
      {({double x, double y})? sourcePosition,
      ({double x, double y})? targetPosition,
      int? steps,
      bool trial = false,
      Duration? timeout,
      bool strict = false,
      bool force = false});

  // ----------------------------------------------------------------- state

  Future<String> textContent(String selector,
      {Duration? timeout, bool strict = false});
  Future<String> innerText(String selector,
      {Duration? timeout, bool strict = false});
  Future<String> innerHTML(String selector,
      {Duration? timeout, bool strict = false});
  Future<String> inputValue(String selector,
      {Duration? timeout, bool strict = false});
  Future<String?> getAttribute(String selector, String name,
      {Duration? timeout, bool strict = false});
  Future<bool> isVisible(String selector);
  Future<bool> isHidden(String selector);
  Future<bool> isEnabled(String selector, {Duration? timeout});
  Future<bool> isDisabled(String selector, {Duration? timeout});
  Future<bool> isEditable(String selector, {Duration? timeout});
  Future<bool> isChecked(String selector, {Duration? timeout});
}

class FrameImpl extends Frame implements HandleScope {
  final CoreFrame _coreFrame;
  final Page _page;

  FrameImpl(this._coreFrame, this._page);

  /// The engine-level frame this wraps.
  CoreFrame get coreFrame => _coreFrame;

  TimeoutSettings get _timeouts => timeoutSettingsForPage(_coreFrame.page);

  @override
  Locator byParts(List<Map<String, dynamic>> parts) =>
      LocatorImpl(this, ParsedSelector(parts));

  /// At the frame root an inner locator simply is itself; upstream's
  /// `frame.locator` takes only strings, so this is a superset.
  @override
  List<Map<String, dynamic>> partsForInnerLocator(Locator inner) {
    if (inner.frame != this) {
      throw PlaywrightException('Locators must belong to the same frame.');
    }
    return inner.selector.parts;
  }

  @override
  bool operator ==(Object other) =>
      other is FrameImpl && other._coreFrame == _coreFrame;

  @override
  int get hashCode => _coreFrame.hashCode;

  @override
  String toString() => "Frame(name: '${name()}', url: '${url()}')";

  @override
  String name() => _coreFrame.name;

  @override
  String url() => _coreFrame.url;

  @override
  Frame? parentFrame() {
    final parent = _coreFrame.parentFrame;
    return parent == null ? null : FrameImpl(parent, _page);
  }

  @override
  List<Frame> childFrames() =>
      _coreFrame.childFrames.map((frame) => FrameImpl(frame, _page)).toList();

  @override
  bool isDetached() => _coreFrame.isDetached;

  @override
  Page page() => _page;

  // ------------------------------------------------------------ navigation

  @override
  Future<Response?> goto(String url,
          {WaitUntilState? waitUntil, Duration? timeout, String? referer}) =>
      withApiName(() => clientNavigation(
          () => _coreFrame.goto(
              constructURLBasedOnBaseURL(
                  _coreFrame.page.browserContext?.options.baseURL, url),
              waitUntil: waitUntil,
              timeout: _timeouts.navigationTimeout(timeout),
              referer: referer),
          url: url,
          what: 'navigating to "$url", waiting until '
              '"${(waitUntil ?? WaitUntilState.load).name}"'));

  @override
  Future<String> content() => withApiName(() => _coreFrame.content());

  @override
  Future<void> setContent(String html,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      withApiName(() => withNavigationErrors(() => _coreFrame.setContent(html,
          waitUntil: waitUntil,
          timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<String> title() => withApiName(() => _coreFrame.title());

  @override
  Future<ElementHandle?> frameElement() => withApiName(() async {
        // Upstream asks the protocol for the frame's owner in the parent
        // (`getFrameElement`); the handle belongs to the parent's context.
        if (_coreFrame.isDetached) {
          throw PlaywrightException('Frame has been detached.');
        }
        final parentCore = _coreFrame.parentFrame;
        if (parentCore == null) return null;
        final parent = FrameImpl(parentCore, _page);
        // Same origin: the child sees its owner (inside closed shadow roots
        // too) and parks it on the parent's global, where the parent's context
        // takes it as a handle of its own.
        final key = newSlotKey();
        final parked = await _coreFrame.evaluateInjected('''
      () => {
        let owner = null;
        try { owner = window.frameElement; } catch (e) {}
        if (!owner)
          return false;
        const parent = window.parent;
        (parent.__pwDartSlots ||= new parent.Map()).set(${jsonEncode(key)}, owner);
        return true;
      }
    ''').catchError((Object _) => false);
        if (parked == true) {
          final handle = await parent.takeSlotHandle(key);
          if (handle is ElementHandle) return handle;
        }
        // Across origins the child cannot see its owner: look for the frame
        // element in the parent whose content frame this is.
        for (final candidate
            in await parent.locator('iframe, frame').elementHandles()) {
          if (await candidate.contentFrame() == this) return candidate;
          await candidate.dispose();
        }
        if (_coreFrame.isDetached) {
          throw PlaywrightException('Frame has been detached.');
        }
        return null;
      });

  /// Runs [asyncBody] (a JS function body that may `await` and must
  /// `return` an element) and hands the element back as a handle.
  ///
  /// The engines only settle promises when asked for a value, so the element
  /// is parked in a slot by the first evaluation and taken as a handle by a
  /// second one, like [JSHandle.evaluateHandle].
  ///
  /// [cspRoundTrip] makes one more trip to the page before returning: Firefox
  /// logs the Content Security Policy error of an inline tag in a later task
  /// (upstream's `cspErrorsAsynchronousForInlineScripts`).
  Future<ElementHandle> _elementFromAsync(String asyncBody,
      {bool cspRoundTrip = false}) async {
    final key = newSlotKey();
    await _coreFrame.evaluateInjected('''
      async () => {
        const element = await (async () => { $asyncBody })();
        (globalThis.__pwDartSlots ||= new Map()).set(${jsonEncode(key)}, element);
      }
    ''');
    final handle = await takeSlotHandle(key);
    if (handle is! ElementHandle) {
      throw PlaywrightException('Expected an element');
    }
    if (cspRoundTrip) await _coreFrame.evaluateInjected('() => true');
    return handle;
  }

  @override
  Future<ElementHandle> addScriptTag(
          {String? url, String? path, String? content, String? type}) =>
      withApiName(() async {
        if (url == null && path != null) {
          final source = await File(path).readAsString();
          content = '$source\n//# sourceURL=${path.replaceAll('\n', '')}';
        }
        if (url == null && content == null) {
          throw ArgumentError(
              'Provide an object with a `url`, `path` or `content` property');
        }
        final typeJs = jsonEncode(type ?? '');
        if (url != null) {
          // frames.ts `addScriptUrl`.
          return _raceWithCSPError(() => _elementFromAsync('''
        const script = document.createElement('script');
        script.src = ${jsonEncode(url)};
        if ($typeJs) script.type = $typeJs;
        const loaded = new Promise((resolve, reject) => {
          script.onload = resolve;
          script.onerror = () =>
              reject(new Error('Failed to load script at ' + script.src));
        });
        document.head.appendChild(script);
        await loaded;
        return script;
      '''));
        }
        // frames.ts `addScriptContent`.
        return _raceWithCSPError(() => _elementFromAsync('''
      const script = document.createElement('script');
      script.type = $typeJs || 'text/javascript';
      script.text = ${jsonEncode(content)};
      let error = null;
      script.onerror = e => error = e;
      document.head.appendChild(script);
      if (error) throw error;
      return script;
    ''', cspRoundTrip: true));
      });

  @override
  Future<ElementHandle> addStyleTag(
          {String? url, String? path, String? content}) =>
      withApiName(() async {
        if (url == null && path != null) {
          final source = await File(path).readAsString();
          content = '$source\n/*# sourceURL=${path.replaceAll('\n', '')}*/';
        }
        if (url == null && content == null) {
          throw ArgumentError(
              'Provide an object with a `url`, `path` or `content` property');
        }
        if (url != null) {
          // frames.ts `addStyleUrl`.
          return _raceWithCSPError(() => _elementFromAsync('''
        const link = document.createElement('link');
        link.rel = 'stylesheet';
        link.href = ${jsonEncode(url)};
        const loaded = new Promise((resolve, reject) => {
          link.onload = resolve;
          link.onerror = () =>
              reject(new Error('Failed to load stylesheet at ' + link.href));
        });
        document.head.appendChild(link);
        await loaded;
        return link;
      '''));
        }
        // frames.ts `addStyleContent`.
        return _raceWithCSPError(() => _elementFromAsync('''
      const style = document.createElement('style');
      style.type = 'text/css';
      style.appendChild(document.createTextNode(${jsonEncode(content)}));
      const loaded = new Promise((resolve, reject) => {
        style.onload = resolve;
        style.onerror = reject;
      });
      document.head.appendChild(style);
      await loaded;
      return style;
    ''', cspRoundTrip: true));
      });

  /// frames.ts `_raceWithCSPError`: a tag the page's Content Security Policy
  /// blocks may never load nor fail; the browser only logs an error to the
  /// console, which then becomes the error the call throws.
  Future<ElementHandle> _raceWithCSPError(
      Future<ElementHandle> Function() action) async {
    final cspError = async.Completer<String>();
    final subscription = _page.onConsole.listen((message) {
      if (message.type() != 'error' || cspError.isCompleted) return;
      final text = message.text();
      if (text.contains('Content-Security-Policy') ||
          text.contains('Content Security Policy')) {
        cspError.complete(text);
      }
    });
    try {
      final result = action().then<Object>((handle) => handle,
          onError: (Object error, StackTrace stack) => (error, stack));
      final winner = await Future.any<Object>([result, cspError.future]);
      if (cspError.isCompleted) {
        async.unawaited(result);
        throw PlaywrightException(await cspError.future);
      }
      if (winner is (Object, StackTrace)) {
        Error.throwWithStackTrace(winner.$1, winner.$2);
      }
      return winner as ElementHandle;
    } finally {
      await subscription.cancel();
    }
  }

  // ------------------------------------------------------------ evaluation

  @override
  Future<dynamic> evaluate(String expression,
          {Object? arg, EvaluationWorld? world}) =>
      withApiName(() async {
        final core = world?.core ?? CoreWorld.main;
        Future<dynamic> run(String js) => _coreFrame.evaluate(js, world: core);
        // A string that is not a function ignores the argument, as upstream's.
        if (arg == null || !isFunctionExpression(expression)) {
          return evaluateSerialized(run, expression);
        }
        return withArgument(arg,
            (argJs) => evaluateSerialized(run, '() => ($expression)($argJs)'),
            world: core);
      });

  @override
  Future<ElementHandle?> querySelector(String selector) =>
      withApiName(() async {
        final target = locator(selector);
        if (await target.count() == 0) return null;
        return target.first.elementHandle();
      });

  @override
  Future<List<ElementHandle>> querySelectorAll(String selector) =>
      withApiName(() => locator(selector).elementHandles());

  @override
  Future<dynamic> evalOnSelector(String selector, String expression,
          {Object? arg, EvaluationWorld? world}) =>
      withApiName(() async {
        // Upstream's `$eval` does not wait: no match is an error at once, like
        // `ElementHandle.evalOnSelector`.
        final target = locator(selector);
        if (await target.count() == 0) {
          throw PlaywrightException(
              'Failed to find element matching selector "$selector"');
        }
        return target.evaluate(expression,
            arg: arg, strict: false, world: world);
      });

  @override
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
          {Object? arg, EvaluationWorld? world}) =>
      withApiName(() =>
          locator(selector).evaluateAll(expression, arg: arg, world: world));

  @override
  Future<void> dispatchEvent(String selector, String type,
          {Map<String, dynamic>? eventInit,
          Duration? timeout,
          bool strict = false}) =>
      locator(selector).dispatchEvent(type,
          eventInit: eventInit, timeout: timeout, strict: strict);

  static int _slotSequence = 0;

  /// A fresh key for the page-side slot [takeSlotHandle] reads.
  static String newSlotKey() => 'pw${++_slotSequence}';

  /// Takes the value parked under [key] in `globalThis.__pwDartSlots` and
  /// returns it as a handle: a remote-object handle for an object, a
  /// [PrimitiveJSHandle] for anything else, which no engine can point at.
  Future<JSHandle> takeSlotHandle(String key) async {
    final literal = jsonEncode(key);
    final probe = await _coreFrame.evaluateInjected('''
      () => {
        const slots = globalThis.__pwDartSlots;
        const value = slots ? slots.get($literal) : undefined;
        // A symbol has no value to carry: upstream's handle points at it.
        const isObject = (typeof value === 'object' && value !== null) ||
            typeof value === 'function' || typeof value === 'symbol';
        if (!isObject && slots)
          slots.delete($literal);
        return isObject ? { object: true } :
            { object: false, value: ($kEvaluationSerializerSource)(value) };
      }
    ''');
    if (probe is Map && probe['object'] != true) {
      return PrimitiveJSHandle(probe['value'], this);
    }
    final handle = await _coreFrame.evaluateHandleInjected('''
      () => {
        const slots = globalThis.__pwDartSlots;
        const value = slots.get($literal);
        slots.delete($literal);
        return value;
      }
    ''');
    return wrapHandle(handle);
  }

  @override
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) =>
      withApiName(() async {
        // Goes through the injected context so that handles always come back
        // from a context where window.__pwDart exists: ElementHandle's state
        // getters are implemented on top of it. The value is parked first, so a
        // primitive result still produces a handle.
        final key = newSlotKey();
        Future<void> park(String value) =>
            _coreFrame.evaluateInjected('async () => { '
                '(globalThis.__pwDartSlots ||= new Map())'
                '.set(${jsonEncode(key)}, await $value); }');
        if (isFunctionExpression(expression)) {
          await withArgument(arg,
              (argJs) => park('($expression)(${arg == null ? '' : argJs})'));
        } else {
          try {
            await park('($expression)');
          } catch (error) {
            // A statement list (`const a = {}; a`) is no expression: upstream's
            // utility script evaluates it as a script, which is what eval does.
            if (!isSyntaxError('$error')) rethrow;
            await park('globalThis.eval(${jsonEncode(expression)})');
          }
        }
        return takeSlotHandle(key);
      });

  /// Wraps an engine handle in the public API type.
  JSHandle wrapHandle(CoreJSHandle handle) {
    if (handle is CoreElementHandle) {
      return ElementHandleImpl(handle, frame: this);
    }
    return JSHandleImpl(handle, frame: this);
  }

  // --------------------------------------------------------------- waiting

  /// Port of frames.ts#waitForFunctionExpression: the predicate is polled in
  /// the page (by `requestAnimationFrame`, or `setTimeout` with [polling]),
  /// parked under a key with its result promise and an abort switch, and the
  /// promise is then awaited by a second evaluation that hands the value
  /// back as a handle. A navigation that takes the document away fails that
  /// evaluation, and the wait starts over in the new one.
  @override
  Future<JSHandle> waitForFunction(String expression,
          {Object? arg, Duration? timeout, Duration? polling}) =>
      withApiName(() async {
        if (polling != null && polling <= Duration.zero) {
          throw ArgumentError('Cannot poll with non-positive interval: '
              '${polling.inMilliseconds}');
        }
        final effective = _timeouts.timeout(timeout);
        final deadline =
            effective == Duration.zero ? null : DateTime.now().add(effective);
        final predicate = isFunctionExpression(expression)
            ? '($expression)'
            : '(() => ($expression))';
        return withArgument(arg, (argJs) async {
          while (true) {
            final key = newSlotKey();
            final attempt = _pollFunction(predicate, argJs, polling, key);
            try {
              if (deadline == null) return await attempt;
              return await attempt.timeout(deadline.difference(DateTime.now()));
            } on PlaywrightTimeoutException {
              // The poll's own error, not the deadline above: a Playwright
              // timeout is a dart:async one too.
              rethrow;
            } on async.TimeoutException {
              attempt.ignore();
              // Stop the poller before reporting, so that it has no side effects
              // after the wait failed.
              await _coreFrame
                  .evaluateInjected('() => globalThis.__pwDartSlots'
                      '?.get(${jsonEncode(key)})?.abort()')
                  .timeout(const Duration(seconds: 5))
                  .catchError((Object _) => null);
              throw PlaywrightTimeoutException(
                  'Timeout ${effective.inMilliseconds}ms exceeded while waiting '
                  'for function',
                  timeout: effective);
            } catch (error) {
              if (!isExecutionContextGone(error)) rethrow;
            }
          }
        });
      });

  /// One attempt of [waitForFunction], in the current document.
  Future<JSHandle> _pollFunction(
      String predicate, String argJs, Duration? polling, String key) async {
    final keyJs = jsonEncode(key);
    await _coreFrame.evaluateInjected('''() => {
      const predicate = $predicate;
      const arg = $argJs;
      const polling = ${polling?.inMilliseconds ?? 'undefined'};
      let fulfill, reject, aborted = false;
      const result = new Promise((f, r) => { fulfill = f; reject = r; });
      result.catch(() => {});
      const next = () => {
        if (aborted)
          return;
        try {
          const success = predicate(arg);
          if (success) {
            fulfill(success);
            return;
          }
          if (polling === undefined)
            requestAnimationFrame(next);
          else
            setTimeout(next, polling);
        } catch (e) {
          reject(e);
        }
      };
      next();
      (globalThis.__pwDartSlots ||= new Map())
          .set($keyJs, { result, abort: () => aborted = true });
    }''');
    final resultKey = newSlotKey();
    await _coreFrame.evaluateInjected('''async () => {
      const slots = globalThis.__pwDartSlots;
      const poll = slots && slots.get($keyJs);
      // The document the poll ran in went away between the two steps.
      if (!poll)
        throw new Error('Execution context was destroyed');
      try {
        slots.set(${jsonEncode(resultKey)}, await poll.result);
      } finally {
        slots.delete($keyJs);
      }
    }''');
    return takeSlotHandle(resultKey);
  }

  @override
  Future<void> waitForLoadState(
          {WaitUntilState state = WaitUntilState.load, Duration? timeout}) =>
      withApiName(() => withNavigationErrors(() => _coreFrame.waitForLoadState(
          state,
          timeout: _timeouts.navigationTimeout(timeout))));

  @override
  Future<Response?> waitForNavigation(
          {Object? url, WaitUntilState? waitUntil, Duration? timeout}) =>
      withApiName(() {
        final log = <String>[];
        return clientNavigation(
            () => _coreFrame.waitForNavigation(
                url: url,
                waitUntil: waitUntil,
                timeout: _timeouts.navigationTimeout(timeout),
                log: log.add),
            what: navigationWaitLog(url, waitUntil),
            log: log);
      });

  @override
  Future<void> waitForURL(Object url,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      withApiName(() {
        final log = <String>[];
        return withNavigationErrors(
            () => _coreFrame.waitForURL(url,
                waitUntil: waitUntil,
                timeout: _timeouts.navigationTimeout(timeout),
                log: log.add),
            what: navigationWaitLog(url, waitUntil),
            log: log);
      });

  @override
  Future<ElementHandle?> waitForSelector(String selector,
          {WaitForSelectorState state = WaitForSelectorState.visible,
          Duration? timeout,
          bool strict = false}) =>
      withApiName(() => (locator(selector) as LocatorImpl)
          .waitForSelector(state: state, timeout: timeout, strict: strict));

  @override
  Future<void> waitForTimeout(Duration timeout) =>
      withApiName(() => Future<void>.delayed(timeout));

  // --------------------------------------------------------------- actions

  @override
  Future<void> click(String selector,
          {String button = 'left',
          int clickCount = 1,
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false,
          bool noWaitAfter = false}) =>
      locator(selector).click(
          button: button,
          clickCount: clickCount,
          delay: delay,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force,
          noWaitAfter: noWaitAfter);

  @override
  Future<void> dblclick(String selector,
          {String button = 'left',
          Duration? delay,
          ({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).dblclick(
          button: button,
          delay: delay,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> hover(String selector,
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).hover(
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> tap(String selector,
          {({double x, double y})? position,
          List<String>? modifiers,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).tap(
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> fill(String selector, String text,
          {Duration? timeout, bool strict = false, bool force = false}) =>
      locator(selector)
          .fill(text, timeout: timeout, strict: strict, force: force);

  @override
  Future<void> press(String selector, String key,
          {Duration? timeout, bool strict = false, bool noWaitAfter = false}) =>
      locator(selector).press(key,
          timeout: timeout, strict: strict, noWaitAfter: noWaitAfter);

  @override
  Future<void> type(String selector, String text,
          {Duration? timeout, bool strict = false}) =>
      locator(selector)
          .pressSequentially(text, timeout: timeout, strict: strict);

  @override
  Future<void> focus(String selector,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).focus(timeout: timeout, strict: strict);

  @override
  Future<void> check(String selector,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).check(
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> uncheck(String selector,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).uncheck(
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<void> setChecked(String selector, bool checked,
          {({double x, double y})? position,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(selector).setChecked(checked,
          position: position,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  @override
  Future<List<String>> selectOption(String selector, dynamic value,
          {Duration? timeout, bool strict = false, bool force = false}) =>
      locator(selector)
          .selectOption(value, timeout: timeout, strict: strict, force: force);

  @override
  Future<void> setInputFiles(String selector, Object files,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).setInputFiles(files, timeout: timeout, strict: strict);

  @override
  Future<void> dragAndDrop(String source, String target,
          {({double x, double y})? sourcePosition,
          ({double x, double y})? targetPosition,
          int? steps,
          bool trial = false,
          Duration? timeout,
          bool strict = false,
          bool force = false}) =>
      locator(source).dragTo(locator(target),
          sourcePosition: sourcePosition,
          targetPosition: targetPosition,
          steps: steps,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

  // ----------------------------------------------------------------- state

  @override
  Future<String> textContent(String selector,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).textContent(timeout: timeout, strict: strict);

  @override
  Future<String> innerText(String selector,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).innerText(timeout: timeout, strict: strict);

  @override
  Future<String> innerHTML(String selector,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).innerHTML(timeout: timeout, strict: strict);

  @override
  Future<String> inputValue(String selector,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).inputValue(timeout: timeout, strict: strict);

  @override
  Future<String?> getAttribute(String selector, String name,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).getAttribute(name, timeout: timeout, strict: strict);

  @override
  Future<bool> isVisible(String selector) =>
      locator(selector).isVisible(strict: false);

  @override
  Future<bool> isHidden(String selector) =>
      locator(selector).isHidden(strict: false);

  @override
  Future<bool> isEnabled(String selector, {Duration? timeout}) =>
      locator(selector).isEnabled(timeout: timeout, strict: false);

  @override
  Future<bool> isDisabled(String selector, {Duration? timeout}) =>
      locator(selector).isDisabled(timeout: timeout, strict: false);

  @override
  Future<bool> isEditable(String selector, {Duration? timeout}) =>
      locator(selector).isEditable(timeout: timeout, strict: false);

  @override
  Future<bool> isChecked(String selector, {Duration? timeout}) =>
      locator(selector).isChecked(timeout: timeout, strict: false);
}
