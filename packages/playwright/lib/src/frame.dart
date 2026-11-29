import 'dart:convert';
import 'dart:io';

import 'package:playwright_core/src/server/evaluation_serializer.dart'
    show evaluateSerialized;
import 'package:playwright_core/src/server/core_element_handle.dart';
import 'package:playwright_core/src/server/core_js_handle.dart';
import 'package:playwright_core/src/server/core_page.dart';
import 'package:playwright_core/src/server/selectors.dart';
import 'package:playwright_protocol/playwright_protocol.dart'
    show PlaywrightException;

import 'element_handle.dart';
import 'js_handle.dart';
import 'locator.dart';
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

  /// Navigate this frame to [url].
  Future<void> goto(String url, {WaitUntilState? waitUntil, Duration? timeout});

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
  Future<dynamic> evaluate(String expression, {Object? arg});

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
      {Object? arg});

  /// Evaluate [expression] with the array of elements matching [selector].
  ///
  /// Upstream's `$$eval`; [arg] is the function's second argument.
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
      {Object? arg});

  /// Dispatch a DOM event on the element matching [selector].
  Future<void> dispatchEvent(String selector, String type,
      {Map<String, dynamic>? eventInit,
      Duration? timeout,
      bool strict = false});

  // --------------------------------------------------------------- waiting

  /// Poll [expression] in this frame until it is truthy, then return it.
  Future<dynamic> waitForFunction(String expression,
      {Duration? timeout, Duration? polling});

  /// Wait for this frame to reach a load state.
  Future<void> waitForLoadState(
      {WaitUntilState state = WaitUntilState.load, Duration? timeout});

  /// Wait for this frame to navigate.
  Future<void> waitForNavigation(
      {WaitUntilState? waitUntil, Duration? timeout});

  /// Wait until this frame URL matches [url].
  ///
  /// [url] is a glob [String], a [RegExp] or a `bool Function(Uri)`; see
  /// [Page.route] for the glob dialect.
  Future<void> waitForURL(Object url, {Duration? timeout});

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
      bool force = false});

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
      {Duration? timeout, bool strict = false});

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

  /// Point the `<input type=file>` matched by [selector] at [paths].
  Future<void> setInputFiles(String selector, List<String> paths,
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

/// The call [Frame.evaluate] sends: a function gets [arg], anything else is
/// evaluated as is.
String _evaluationWithArg(String expression, Object? arg) {
  if (arg == null || !isFunctionExpression(expression)) return expression;
  return '() => ($expression)(${jsonEncode(arg)})';
}

class FrameImpl extends Frame {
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
  Future<void> goto(String url,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _coreFrame.goto(url,
          waitUntil: waitUntil, timeout: _timeouts.navigationTimeout(timeout));

  @override
  Future<String> content() => _coreFrame.content();

  @override
  Future<void> setContent(String html,
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _coreFrame.setContent(html,
          waitUntil: waitUntil, timeout: _timeouts.navigationTimeout(timeout));

  @override
  Future<String> title() => _coreFrame.title();

  @override
  Future<ElementHandle?> frameElement() async {
    final parent = _coreFrame.parentFrame;
    if (parent == null) return null;
    // window.frameElement resolves the owner from inside the child document.
    // It is null across origins, which is exactly when the page cannot reach
    // the owner anyway.
    final hasOwner = await _coreFrame.evaluate('''
      () => {
        try { return !!window.frameElement; } catch (e) { return false; }
      }
    ''');
    if (hasOwner != true) return null;
    final handle =
        await _coreFrame.evaluateHandleInjected('() => window.frameElement');
    final wrapped = FrameImpl(parent, _page).wrapHandle(handle);
    return wrapped is ElementHandle ? wrapped : null;
  }

  /// Runs [asyncBody] (a JS function body that may `await` and must
  /// `return` an element) and hands the element back as a handle.
  ///
  /// The engines only settle promises when asked for a value, so the element
  /// is parked in a slot by the first evaluation and taken as a handle by a
  /// second one, like [JSHandle.evaluateHandle].
  Future<ElementHandle> _elementFromAsync(String asyncBody) async {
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
    return handle;
  }

  @override
  Future<ElementHandle> addScriptTag(
      {String? url, String? path, String? content, String? type}) async {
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
      return _elementFromAsync('''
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
      ''');
    }
    // frames.ts `addScriptContent`.
    return _elementFromAsync('''
      const script = document.createElement('script');
      script.type = $typeJs || 'text/javascript';
      script.text = ${jsonEncode(content)};
      let error = null;
      script.onerror = e => error = e;
      document.head.appendChild(script);
      if (error) throw error;
      return script;
    ''');
  }

  @override
  Future<ElementHandle> addStyleTag(
      {String? url, String? path, String? content}) async {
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
      return _elementFromAsync('''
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
      ''');
    }
    // frames.ts `addStyleContent`.
    return _elementFromAsync('''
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
    ''');
  }

  // ------------------------------------------------------------ evaluation

  @override
  Future<dynamic> evaluate(String expression, {Object? arg}) =>
      evaluateSerialized(
          _coreFrame.evaluate, _evaluationWithArg(expression, arg));

  @override
  Future<ElementHandle?> querySelector(String selector) async {
    final target = locator(selector);
    if (await target.count() == 0) return null;
    return target.first.elementHandle();
  }

  @override
  Future<List<ElementHandle>> querySelectorAll(String selector) =>
      locator(selector).elementHandles();

  @override
  Future<dynamic> evalOnSelector(String selector, String expression,
      {Object? arg}) async {
    // Upstream's `$eval` does not wait: no match is an error at once, like
    // `ElementHandle.evalOnSelector`.
    final target = locator(selector);
    if (await target.count() == 0) {
      throw PlaywrightException(
          'Failed to find element matching selector "$selector"');
    }
    return target.first.evaluate(expression, arg: arg, strict: false);
  }

  @override
  Future<dynamic> evalOnSelectorAll(String selector, String expression,
          {Object? arg}) =>
      locator(selector).evaluateAll(arg == null
          ? expression
          : '(elements) => ($expression)(elements, ${jsonEncode(arg)})');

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
        const isObject = (typeof value === 'object' && value !== null) ||
            typeof value === 'function';
        if (!isObject && slots)
          slots.delete($literal);
        return isObject ? { object: true } : { object: false, value };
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
  Future<JSHandle> evaluateHandle(String expression, {Object? arg}) async {
    // Goes through the injected context so that handles always come back
    // from a context where window.__pwDart exists: ElementHandle's state
    // getters are implemented on top of it. The value is parked first, so a
    // primitive result still produces a handle.
    final key = newSlotKey();
    final value = isFunctionExpression(expression)
        ? '($expression)(${arg == null ? '' : jsonEncode(arg)})'
        : '($expression)';
    await _coreFrame.evaluateInjected('async () => { '
        '(globalThis.__pwDartSlots ||= new Map())'
        '.set(${jsonEncode(key)}, await $value); }');
    return takeSlotHandle(key);
  }

  /// Wraps an engine handle in the public API type.
  JSHandle wrapHandle(CoreJSHandle handle) {
    if (handle is CoreElementHandle) {
      return ElementHandleImpl(handle, frame: this);
    }
    return JSHandleImpl(handle, frame: this);
  }

  // --------------------------------------------------------------- waiting

  @override
  Future<dynamic> waitForFunction(String expression,
          {Duration? timeout, Duration? polling}) =>
      _coreFrame.waitForFunction(expression,
          timeout: _timeouts.timeout(timeout), polling: polling);

  @override
  Future<void> waitForLoadState(
          {WaitUntilState state = WaitUntilState.load, Duration? timeout}) =>
      _coreFrame.waitForLoadState(state,
          timeout: _timeouts.navigationTimeout(timeout));

  @override
  Future<void> waitForNavigation(
          {WaitUntilState? waitUntil, Duration? timeout}) =>
      _coreFrame.waitForNavigation(
          waitUntil: waitUntil, timeout: _timeouts.navigationTimeout(timeout));

  @override
  Future<void> waitForURL(Object url, {Duration? timeout}) =>
      _coreFrame.waitForURL(url, timeout: _timeouts.navigationTimeout(timeout));

  @override
  Future<ElementHandle?> waitForSelector(String selector,
          {WaitForSelectorState state = WaitForSelectorState.visible,
          Duration? timeout,
          bool strict = false}) =>
      (locator(selector) as LocatorImpl)
          .waitForSelector(state: state, timeout: timeout, strict: strict);

  @override
  Future<void> waitForTimeout(Duration timeout) =>
      Future<void>.delayed(timeout);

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
          bool force = false}) =>
      locator(selector).click(
          button: button,
          clickCount: clickCount,
          delay: delay,
          position: position,
          modifiers: modifiers,
          trial: trial,
          timeout: timeout,
          strict: strict,
          force: force);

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
          {Duration? timeout, bool strict = false}) =>
      locator(selector).press(key, timeout: timeout, strict: strict);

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
  Future<void> setInputFiles(String selector, List<String> paths,
          {Duration? timeout, bool strict = false}) =>
      locator(selector).setInputFiles(paths, timeout: timeout, strict: strict);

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
